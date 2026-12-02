// payment-webhook — Stripe + MercadoPago
//
// Seguridad (S2, 2026-12-01 — ver docs/seguridad/S2-pagos.md):
//  • Firmas OBLIGATORIAS en los dos proveedores. Sin STRIPE_WEBHOOK_SECRET o
//    MERCADOPAGO_WEBHOOK_SECRET → 500 (mal configurado, el proveedor reintenta);
//    sin firma, firma inválida o timestamp fuera de ventana (5 min) → 400/401.
//    Comparación en tiempo constante. Lógica en _shared/signatures.ts (testeada
//    offline por scripts/test-webhook-signatures.mjs).
//  • Idempotencia por id de evento (payment_webhook_events, parche 09).
//  • Nunca se confía en el cuerpo: todo se re-consulta a la API del proveedor y
//    se compara monto, moneda, usuario (external_reference / metadata que puso
//    create-checkout) y plan/producto contra plans / iap_products.
//  • Renovaciones: Stripe invoice.paid / customer.subscription.*; MP
//    subscription_authorized_payment + subscription_preapproval.
//  • Reembolsos y contracargos:
//      Stripe charge.refunded (total) → plan fuera YA + se cancela la renovación.
//      Stripe charge.dispute.created → plan fuera YA + cuenta marcada;
//        .closed won → se re-sincroniza; lost → se cancela la renovación.
//      MP payment refunded / charged_back / cancelled → pagos sueltos:
//        iap_revoke_grant; cobros de suscripción: plan fuera YA (+ cancelación).
//    SQL: supabase/pendientes/2026-12-01-pagos-reembolsos.sql (si no está
//    aplicado, degrada a set_subscription_status / iap_refund_grant).
//
// Requiere 2026-11-24-09-webhook-idempotencia.sql y 2026-11-28-monetizacion.sql.

import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient, SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2'
import {
  verifyStripeSignature, verifyMercadoPagoSignature, mercadoPagoEventId, parseRef,
  checkMercadoPagoPayment, checkMercadoPagoPreapproval, checkMercadoPagoPlanPass, stripeFullyRefunded, mercadoPagoFullyRefunded, isUuid,
} from '../_shared/signatures.ts'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'content-type, stripe-signature, x-signature, x-request-id',
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } })

class HttpError extends Error {
  constructor(public status: number, message: string) { super(message) }
}

const SIG_TOLERANCE_SEC = Number(Deno.env.get('WEBHOOK_SIGNATURE_TOLERANCE_SEC') || 300)

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const provider = new URL(req.url).searchParams.get('provider')
  try {
    if (provider === 'stripe') return await handleStripeWebhook(req)
    if (provider === 'mercadopago') return await handleMercadoPagoWebhook(req)
    return json({ error: 'Unknown provider' }, 400)
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500
    console.error('webhook error:', e)
    // Mensajes propios (HttpError) sí; errores internos, no.
    return json({ error: e instanceof HttpError ? e.message : 'internal' }, status)
  }
})

let _admin: SupabaseClient | null = null
function admin(): SupabaseClient {
  if (!_admin) {
    _admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
      auth: { persistSession: false },
    })
  }
  return _admin
}

/** ¿El error es "la función no existe" (SQL pendiente sin aplicar)? */
function missingFn(error: { code?: string; message?: string } | null): boolean {
  return !!error && (error.code === 'PGRST202' || error.code === '42883' || /could not find the function/i.test(error.message || ''))
}

// ─── Idempotencia ────────────────────────────────────────────────────

async function withIdempotency(provider: string, eventId: string, type: string, fn: () => Promise<void>) {
  const { data: state, error } = await admin().rpc('webhook_event_begin', {
    p_provider: provider, p_event_id: eventId, p_type: type,
  })
  if (error) throw new Error(`webhook_event_begin: ${error.message}`)
  if (state === 'duplicate') return json({ received: true, duplicate: true })
  if (state === 'in_progress') return json({ error: 'in progress' }, 409) // el proveedor reintenta

  try {
    await fn()
  } catch (e) {
    await admin().rpc('webhook_event_finish', {
      p_provider: provider, p_event_id: eventId, p_ok: false, p_error: String((e as Error)?.message || e),
    })
    throw e // 500 → el proveedor reintenta
  }
  await admin().rpc('webhook_event_finish', { p_provider: provider, p_event_id: eventId, p_ok: true, p_error: null })
  return json({ received: true })
}

// ─── Operaciones sobre suscripciones ─────────────────────────────────

const iso = (unixSeconds?: number | null) => (unixSeconds ? new Date(unixSeconds * 1000).toISOString() : null)

async function activateSubscription(userId: string, planSlug: string, provider: string, providerId: string,
  periodStart: string, periodEnd: string) {
  const { error } = await admin().rpc('activate_subscription', {
    p_user_id: userId, p_plan_slug: planSlug, p_provider: provider, p_provider_id: providerId,
    p_period_start: periodStart, p_period_end: periodEnd,
  })
  if (error) throw new Error(`activate_subscription failed: ${error.message}`)
}

/** Contracargo abierto sobre esta suscripción → no se reactiva hasta que se resuelva. */
async function hasOpenChargeback(provider: string, providerId: string): Promise<boolean> {
  const { data, error } = await admin().rpc('payment_has_open_chargeback', { p_provider: provider, p_ref: providerId })
  if (error) {
    if (!missingFn(error)) console.error('payment_has_open_chargeback', error.message)
    return false
  }
  return data === true
}

/** Extiende el período; si no existe la fila y tenemos user/plan, la crea. */
async function renewOrActivate(provider: string, providerId: string, periodStart: string | null, periodEnd: string,
  userId?: string | null, planSlug?: string | null) {
  if (await hasOpenChargeback(provider, providerId)) {
    console.warn(`${provider} ${providerId}: contracargo abierto, no se reactiva`)
    return
  }
  const { data: touched, error } = await admin().rpc('renew_subscription_period', {
    p_provider: provider, p_provider_id: providerId, p_period_start: periodStart, p_period_end: periodEnd,
  })
  if (error) throw new Error(`renew_subscription_period failed: ${error.message}`)
  if ((touched ?? 0) > 0) return
  if (userId && planSlug && isUuid(userId)) {
    await activateSubscription(userId, planSlug, provider, providerId, periodStart || new Date().toISOString(), periodEnd)
  } else {
    console.warn(`renovación sin suscripción local ni metadata (${provider} ${providerId})`)
  }
}

async function setStatus(providerId: string, status: 'active' | 'cancelled' | 'past_due' | 'expired', honorPaid = true) {
  const { error } = await admin().rpc('set_subscription_status', {
    p_provider_id: providerId, p_status: status, p_honor_paid_period: honorPaid,
  })
  if (error) throw new Error(`set_subscription_status failed: ${error.message}`)
}

/** Reembolso total o contracargo: el plan se va YA (no se respeta lo "pagado"). */
async function revokeSubscription(provider: string, providerId: string, reason: 'refund' | 'chargeback', details: Record<string, unknown>) {
  const { data, error } = await admin().rpc('payment_revoke_subscription', {
    p_provider: provider, p_provider_id: providerId, p_reason: reason, p_details: details,
  })
  if (missingFn(error)) {
    console.warn('payment_revoke_subscription no existe (SQL 2026-12-01-pagos-reembolsos sin aplicar): set_subscription_status')
    await setStatus(providerId, 'expired', false)
    return
  }
  if (error) throw new Error(`payment_revoke_subscription: ${error.message}`)
  console.log(`${provider} ${providerId}: plan revocado por ${reason}`, data)
}

async function resolveFlag(provider: string, ref: string, kind: string, outcome: string) {
  const { error } = await admin().rpc('payment_resolve_flag', { p_provider: provider, p_ref: ref, p_kind: kind, p_outcome: outcome })
  if (error && !missingFn(error)) throw new Error(`payment_resolve_flag: ${error.message}`)
}

/** Revierte un consumible (Balones / pack de inicio / Platea). Idempotente. */
async function revokeGrant(transactionId: string, reason: 'refund' | 'chargeback' | 'cancelled') {
  let { data, error } = await admin().rpc('iap_revoke_grant', { p_transaction_id: transactionId, p_reason: reason })
  if (missingFn(error)) {
    ;({ data, error } = await admin().rpc('iap_refund_grant', { p_transaction_id: transactionId }))
  }
  if (error) throw new Error(`iap_revoke_grant: ${error.message}`)
  console.log(`grant ${transactionId}: ${reason}`, data)
}

async function planSlugFromStripePrice(priceId?: string | null): Promise<string | null> {
  if (!priceId || !/^[\w-]+$/.test(priceId)) return null
  const db = admin()
  const { data } = await db.from('plans').select('slug').eq('stripe_price_id', priceId).maybeSingle()
  if (data?.slug) return data.slug
  // Anual (si la columna existe; si no, el error se ignora y cae a la metadata).
  const { data: annual } = await db.from('plans').select('slug').eq('stripe_price_id_annual', priceId).maybeSingle()
  return annual?.slug ?? null
}

// ─── STRIPE ──────────────────────────────────────────────────────────

async function stripeApi(method: 'GET' | 'DELETE', path: string) {
  const secretKey = Deno.env.get('STRIPE_SECRET_KEY')
  if (!secretKey) throw new Error('STRIPE_SECRET_KEY no configurado')
  const res = await fetch(`https://api.stripe.com/v1/${path}`, {
    method, headers: { Authorization: `Basic ${btoa(secretKey + ':')}` },
  })
  const data = await res.json()
  if (!res.ok) throw new Error(`Stripe ${method} ${path.split('?')[0]}: ${data?.error?.message || res.status}`)
  return data
}
const stripeGet = (path: string) => stripeApi('GET', path)

/** Corta la renovación en Stripe (si ya estaba cancelada, no pasa nada). */
async function stripeCancel(subId: string) {
  try {
    await stripeApi('DELETE', `subscriptions/${encodeURIComponent(subId)}`)
  } catch (e) {
    console.warn(`no se pudo cancelar ${subId} en Stripe:`, (e as Error).message)
  }
}

/** current_period_* vive en la suscripción (API vieja) o en el item (API 2025+). */
function stripePeriod(sub: any): { start: string | null; end: string | null } {
  const item = sub?.items?.data?.[0]
  return {
    start: iso(sub?.current_period_start ?? item?.current_period_start),
    end: iso(sub?.current_period_end ?? item?.current_period_end),
  }
}

/** Suscripción de un cargo: charge.invoice (API vieja) o invoice_payments (API 2025+). */
async function stripeSubscriptionIdForCharge(charge: any): Promise<string | null> {
  let invoiceId: string | null = typeof charge?.invoice === 'string' ? charge.invoice : charge?.invoice?.id ?? null
  const pi = typeof charge?.payment_intent === 'string' ? charge.payment_intent : charge?.payment_intent?.id
  if (!invoiceId && pi) {
    try {
      const list = await stripeGet(`invoice_payments?payment[type]=payment_intent&payment[payment_intent]=${encodeURIComponent(pi)}&limit=1`)
      const inv = list?.data?.[0]?.invoice
      invoiceId = typeof inv === 'string' ? inv : inv?.id ?? null
    } catch (e) {
      console.warn('invoice_payments:', (e as Error).message)
    }
  }
  if (!invoiceId) return null
  const inv = await stripeGet(`invoices/${encodeURIComponent(invoiceId)}`)
  const sub = inv?.subscription ?? inv?.parent?.subscription_details?.subscription
  return sub ? String(typeof sub === 'string' ? sub : sub.id) : null
}

async function syncStripeSubscription(sub: any) {
  const subId = String(sub.id)
  const { start, end } = stripePeriod(sub)
  const userId = sub.metadata?.user_id ?? null
  const planSlug = (await planSlugFromStripePrice(sub.items?.data?.[0]?.price?.id)) ?? sub.metadata?.plan_slug ?? null

  switch (sub.status) {
    case 'active':
    case 'trialing':
      if (!end) throw new Error(`Stripe sub ${subId} sin current_period_end`)
      if (await hasOpenChargeback('stripe', subId)) {
        console.warn(`Stripe sub ${subId}: contracargo abierto, no se reactiva`)
        return
      }
      await renewOrActivate('stripe', subId, start, end, userId, planSlug)
      if (planSlug) {
        // cambio de plan (upgrade/downgrade)
        await admin().from('subscriptions').update({ plan_slug: planSlug, updated_at: new Date().toISOString() })
          .eq('provider_subscription_id', subId)
      }
      break
    case 'past_due':
    case 'unpaid':
      await setStatus(subId, 'past_due')
      break
    case 'canceled':
      await setStatus(subId, 'cancelled', true)
      break
    case 'incomplete_expired':
      await setStatus(subId, 'expired', false)
      break
    default:
      console.log(`Stripe sub ${subId} status ${sub.status}: sin acción`)
  }
}

async function handleStripeWebhook(req: Request) {
  const webhookSecret = Deno.env.get('STRIPE_WEBHOOK_SECRET')
  if (!webhookSecret) {
    console.error('STRIPE_WEBHOOK_SECRET no configurado: se rechaza el webhook')
    throw new HttpError(500, 'misconfigured')
  }
  const body = await req.text()
  const check = await verifyStripeSignature(body, req.headers.get('stripe-signature'), webhookSecret, { toleranceSec: SIG_TOLERANCE_SEC })
  if (!check.ok) {
    console.warn('Stripe firma rechazada:', check.reason)
    throw new HttpError(400, 'Invalid signature')
  }

  const event = JSON.parse(body)
  if (!event?.id || !event?.type) throw new HttpError(400, 'Bad event')

  return await withIdempotency('stripe', String(event.id), String(event.type), async () => {
    const obj = event.data?.object ?? {}
    switch (event.type) {
      case 'checkout.session.completed': {
        if (obj.mode !== 'subscription' || !obj.subscription) return
        // Re-consultamos la sesión y la suscripción: nada sale del cuerpo.
        const session = await stripeGet(`checkout/sessions/${encodeURIComponent(String(obj.id))}`)
        if (session.payment_status && !['paid', 'no_payment_required'].includes(session.payment_status)) {
          console.log(`checkout ${obj.id} payment_status ${session.payment_status}: sin acción (llega invoice.paid)`)
          return
        }
        const userId = session.metadata?.user_id
        if (!isUuid(userId)) throw new Error('checkout sin metadata user_id')
        const sub = await stripeGet(`subscriptions/${encodeURIComponent(String(session.subscription))}`)
        if (sub.metadata?.user_id && sub.metadata.user_id !== userId) throw new Error('checkout: user_id no coincide con la suscripción')
        // El plan sale del precio que cobra Stripe; la metadata es sólo respaldo.
        const planSlug = (await planSlugFromStripePrice(sub.items?.data?.[0]?.price?.id)) ?? session.metadata?.plan_slug
        if (!planSlug) throw new Error('checkout sin plan')
        if (!['active', 'trialing'].includes(sub.status)) {
          console.log(`checkout ${obj.id}: sub ${sub.id} en ${sub.status}, sin acción`)
          return
        }
        const { start, end } = stripePeriod(sub)
        if (!end) throw new Error('subscription sin current_period_end')
        await activateSubscription(userId, planSlug, 'stripe', String(sub.id), start || new Date().toISOString(), end)
        return
      }
      case 'invoice.paid':
      case 'invoice.payment_succeeded': {
        const subId = obj.subscription ?? obj.parent?.subscription_details?.subscription
        if (!subId) return
        await syncStripeSubscription(await stripeGet(`subscriptions/${subId}`))
        return
      }
      case 'customer.subscription.created':
      case 'customer.subscription.updated':
        // Re-consultamos para no depender del orden de llegada de eventos
        await syncStripeSubscription(await stripeGet(`subscriptions/${obj.id}`))
        return
      case 'customer.subscription.deleted':
        await setStatus(String(obj.id), 'cancelled', true)
        return
      case 'invoice.payment_failed': {
        const subId = obj.subscription ?? obj.parent?.subscription_details?.subscription
        if (subId) await setStatus(String(subId), 'past_due')
        return
      }

      // ── Reembolsos ──
      case 'charge.refunded': {
        const charge = await stripeGet(`charges/${encodeURIComponent(String(obj.id))}`)
        if (!stripeFullyRefunded(charge)) {
          console.log(`Stripe charge ${charge.id}: reembolso parcial (${charge.amount_refunded}/${charge.amount}), el plan sigue`)
          return
        }
        const subId = await stripeSubscriptionIdForCharge(charge)
        if (!subId) { console.warn(`Stripe charge ${charge.id} reembolsado sin suscripción asociada`); return }
        await revokeSubscription('stripe', subId, 'refund', { charge: charge.id, amount: charge.amount_refunded, currency: charge.currency })
        await stripeCancel(subId)
        return
      }

      // ── Contracargos ──
      case 'charge.dispute.created':
      case 'charge.dispute.funds_withdrawn': {
        const dispute = await stripeGet(`disputes/${encodeURIComponent(String(obj.id))}`)
        const chargeId = typeof dispute.charge === 'string' ? dispute.charge : dispute.charge?.id
        const charge = await stripeGet(`charges/${encodeURIComponent(String(chargeId))}`)
        const subId = await stripeSubscriptionIdForCharge(charge)
        if (!subId) { console.warn(`Stripe dispute ${dispute.id} sin suscripción asociada`); return }
        await revokeSubscription('stripe', subId, 'chargeback', { dispute: dispute.id, charge: chargeId, reason: dispute.reason, amount: dispute.amount })
        return
      }
      case 'charge.dispute.closed': {
        const dispute = await stripeGet(`disputes/${encodeURIComponent(String(obj.id))}`)
        const chargeId = typeof dispute.charge === 'string' ? dispute.charge : dispute.charge?.id
        const subId = await stripeSubscriptionIdForCharge(await stripeGet(`charges/${encodeURIComponent(String(chargeId))}`))
        if (!subId) return
        if (dispute.status === 'won') {
          await resolveFlag('stripe', subId, 'chargeback', 'won')
          await syncStripeSubscription(await stripeGet(`subscriptions/${encodeURIComponent(subId)}`))
        } else if (dispute.status === 'lost') {
          await resolveFlag('stripe', subId, 'chargeback', 'lost')
          await stripeCancel(subId)
        } else {
          await resolveFlag('stripe', subId, 'chargeback', String(dispute.status || 'manual'))
        }
        return
      }
      default:
        return // evento no usado: se marca como procesado
    }
  })
}

// ─── MERCADO PAGO ────────────────────────────────────────────────────

async function mpApi(method: 'GET' | 'PUT', path: string, body?: unknown) {
  const token = Deno.env.get('MERCADOPAGO_ACCESS_TOKEN')
  if (!token) throw new Error('MERCADOPAGO_ACCESS_TOKEN no configurado')
  const res = await fetch(`https://api.mercadopago.com/${path}`, {
    method,
    headers: { Authorization: `Bearer ${token}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  })
  const data = await res.json()
  if (!res.ok) throw new Error(`MP ${method} ${path}: ${data?.message || res.status}`)
  return data
}
const mpGet = (path: string) => mpApi('GET', path)

async function mpCancelPreapproval(preapprovalId: string) {
  try {
    await mpApi('PUT', `preapproval/${encodeURIComponent(preapprovalId)}`, { status: 'cancelled' })
  } catch (e) {
    console.warn(`no se pudo cancelar el preapproval ${preapprovalId}:`, (e as Error).message)
  }
}

/** Fin de período real de un preapproval: próximo cobro + 2 días de gracia. */
function mpPeriodEnd(pre: any): string {
  const GRACE_MS = 2 * 86400000
  if (pre?.next_payment_date) return new Date(new Date(pre.next_payment_date).getTime() + GRACE_MS).toISOString()
  // Fallback: último cobro (o alta) + frecuencia
  const base = new Date(pre?.last_modified || pre?.date_created || Date.now())
  const freq = Number(pre?.auto_recurring?.frequency || 1)
  if (pre?.auto_recurring?.frequency_type === 'days') base.setDate(base.getDate() + freq)
  else base.setMonth(base.getMonth() + freq)
  return new Date(base.getTime() + GRACE_MS).toISOString()
}

async function syncPreapproval(preapprovalId: string) {
  const pre = await mpGet(`preapproval/${encodeURIComponent(preapprovalId)}`)
  const ref = parseRef(pre.external_reference)
  switch (pre.status) {
    case 'authorized': {
      // Monto, moneda, usuario y plan contra la tabla plans.
      const { data: plan } = await admin().from('plans').select('*').eq('slug', String(ref.plan_slug || '')).maybeSingle()
      const check = checkMercadoPagoPreapproval(pre, plan, ref)
      if (!check.ok) {
        console.error(`MP preapproval ${preapprovalId} no coincide con el plan (${check.reason}): no se activa`)
        return
      }
      await renewOrActivate('mercadopago', preapprovalId, new Date().toISOString(), mpPeriodEnd(pre), ref.user_id, ref.plan_slug)
      break
    }
    case 'paused':
      await setStatus(preapprovalId, 'past_due')
      break
    case 'cancelled':
      await setStatus(preapprovalId, 'cancelled', true)
      break
    default:
      console.log(`MP preapproval ${preapprovalId} status ${pre.status}: sin acción`)
  }
}

async function handleMercadoPagoWebhook(req: Request) {
  const secret = Deno.env.get('MERCADOPAGO_WEBHOOK_SECRET')
  if (!secret) {
    console.error('MERCADOPAGO_WEBHOOK_SECRET no configurado: se rechaza el webhook')
    throw new HttpError(500, 'misconfigured')
  }
  const url = new URL(req.url)
  let body: any = {}
  try { body = await req.json() } catch { /* MP a veces manda solo query params */ }

  const type = String(body.type || body.topic || url.searchParams.get('type') || url.searchParams.get('topic') || '')
  // MP firma el data.id de la query string; si no viene, el del cuerpo.
  const dataId = String(url.searchParams.get('data.id') ?? body.data?.id ?? body.id ?? url.searchParams.get('id') ?? '')
  if (!dataId || !/^[\w-]{1,64}$/.test(dataId)) throw new HttpError(400, 'No data id')

  const requestId = req.headers.get('x-request-id') || ''
  const check = await verifyMercadoPagoSignature({
    xSignature: req.headers.get('x-signature'), xRequestId: requestId, dataId, secret, toleranceSec: SIG_TOLERANCE_SEC,
  })
  if (!check.ok) {
    console.warn('MP firma rechazada:', check.reason)
    throw new HttpError(401, 'Invalid signature')
  }

  const eventId = mercadoPagoEventId(body, type, dataId, requestId)

  return await withIdempotency('mercadopago', eventId, type, async () => {
    if (type === 'subscription_preapproval' || type === 'preapproval') {
      await syncPreapproval(dataId)
    } else if (type === 'subscription_authorized_payment' || type === 'authorized_payment') {
      // Cada cobro recurrente: si salió aprobado, extendemos según el preapproval.
      const ap = await mpGet(`authorized_payments/${encodeURIComponent(dataId)}`)
      const preapprovalId = ap.preapproval_id ? String(ap.preapproval_id) : ''
      const payStatus = ap.payment?.status || ap.status
      if (!preapprovalId) throw new Error(`authorized_payment ${dataId} sin preapproval_id`)
      if (payStatus === 'approved' || payStatus === 'processed') {
        await syncPreapproval(preapprovalId)
      } else if (['refunded', 'charged_back'].includes(String(ap.payment?.status))) {
        await handleSubscriptionPaymentReversal(preapprovalId, ap.payment, String(ap.payment?.id || dataId))
      } else {
        console.log(`MP authorized_payment ${dataId} status ${payStatus}: sin acción (MP reintenta el cobro)`)
      }
    } else if (type === 'payment') {
      await handleMercadoPagoPayment(dataId)
    }
    // otros tópicos: no se usan
  })
}

/** Id del preapproval de un cobro de suscripción (o null si es un pago suelto). */
async function preapprovalIdOfPayment(pay: any, ref: { user_id?: string; plan_slug?: string }): Promise<string | null> {
  const direct = pay?.metadata?.preapproval_id ?? pay?.point_of_interaction?.transaction_data?.subscription_id
  if (direct) return String(direct)
  if (ref.plan_slug && isUuid(ref.user_id)) {
    const { data } = await admin().from('subscriptions').select('provider_subscription_id')
      .eq('user_id', ref.user_id!).eq('provider', 'mercadopago').maybeSingle()
    return data?.provider_subscription_id ?? null
  }
  return null
}

/** Reembolso total o contracargo de un cobro de suscripción de MP. */
async function handleSubscriptionPaymentReversal(preapprovalId: string, pay: any, paymentId: string) {
  if (pay?.status === 'refunded' || mercadoPagoFullyRefunded(pay)) {
    await revokeSubscription('mercadopago', preapprovalId, 'refund', { payment: paymentId, amount: pay?.transaction_amount_refunded })
    await mpCancelPreapproval(preapprovalId)
    return
  }
  if (pay?.status === 'charged_back') {
    if (pay.status_detail === 'reimbursed') {           // el vendedor ganó la disputa
      await resolveFlag('mercadopago', preapprovalId, 'chargeback', 'won')
      await syncPreapproval(preapprovalId)
      return
    }
    await revokeSubscription('mercadopago', preapprovalId, 'chargeback', { payment: paymentId, detail: pay.status_detail })
    if (pay.status_detail === 'settled') {               // perdida: no se vuelve a cobrar
      await resolveFlag('mercadopago', preapprovalId, 'chargeback', 'lost')
      await mpCancelPreapproval(preapprovalId)
    }
    return
  }
  console.log(`MP payment ${paymentId}: reembolso parcial, el plan sigue`)
}

/**
 * Pagos de MP (tópico 'payment'): se re-consulta el pago en la API.
 *  • Pago suelto (external_reference con product_id): aprobado → iap_grant_product
 *    (idempotente por `mp:<id>`) si monto, moneda, usuario y producto coinciden;
 *    refunded / charged_back / cancelled → iap_revoke_grant.
 *  • Cobro de suscripción (preapproval): refunded / charged_back → plan fuera.
 */
async function handleMercadoPagoPayment(paymentId: string) {
  const pay = await mpGet(`v1/payments/${encodeURIComponent(paymentId)}`)
  const ref = parseRef(pay.external_reference)
  const tx = `mp:${paymentId}`

  if (ref.kind === 'plan_pass') { await handlePlanPassPayment(paymentId, pay, ref); return }

  if (!ref.product_id) {
    if (!['refunded', 'charged_back'].includes(pay.status) && !mercadoPagoFullyRefunded(pay)) return
    const preId = await preapprovalIdOfPayment(pay, ref)
    if (!preId) { console.log(`MP payment ${paymentId} ${pay.status} sin producto ni suscripción: sin acción`); return }
    await handleSubscriptionPaymentReversal(preId, pay, paymentId)
    return
  }

  if (pay.status === 'charged_back') {
    if (pay.status_detail === 'reimbursed') { await resolveFlag('mercadopago', tx, 'chargeback', 'won'); return }
    await revokeGrant(tx, 'chargeback')
    return
  }
  if (pay.status === 'refunded') { await revokeGrant(tx, 'refund'); return }
  if (pay.status === 'cancelled') { await revokeGrant(tx, 'cancelled'); return }   // not_found si nunca se acreditó
  if (pay.status !== 'approved') {
    console.log(`MP payment ${paymentId} status ${pay.status}: sin acción`)
    return
  }
  if (Number(pay.transaction_amount_refunded || 0) > 0) {
    console.warn(`MP payment ${paymentId}: aprobado con reembolso parcial (${pay.transaction_amount_refunded}); se acredita igual`)
  }

  const { data: prod } = await admin().from('iap_products').select('product_id, kind, price_ars')
    .eq('product_id', String(ref.product_id)).maybeSingle()
  const check = checkMercadoPagoPayment(pay, prod, ref)
  if (!check.ok) {
    // No se acredita; queda en el log para revisar a mano (no se reintenta).
    console.error(`MP payment ${paymentId} rechazado (${check.reason}): ${pay.transaction_amount} ${pay.currency_id} ${ref.product_id}`)
    return
  }
  const { data, error } = await admin().rpc('iap_grant_product', {
    p_uid: ref.user_id, p_product_id: prod!.product_id, p_transaction_id: tx, p_source: 'mercadopago',
    p_meta: { amount: pay.transaction_amount, currency: pay.currency_id },
  })
  if (error) throw new Error(`iap_grant_product: ${error.message}`)
  if (data && data.ok === false) throw new Error(`iap_grant_product: ${data.error}`)
}

/**
 * Plan PRO pagado como pago único de 1 o 12 meses (Checkout Pro, kind 'plan_pass').
 *  • aprobado → plan activo SIN renovación automática; si ya tenía días pagos, se suman
 *    al final. Idempotente: el mismo pago (`pass:<id>`) nunca extiende dos veces.
 *  • reembolso total / contracargo → plan fuera (payment_revoke_subscription).
 */
async function handlePlanPassPayment(paymentId: string, pay: any, ref: { user_id?: string; plan_slug?: string; period?: string; kind?: string }) {
  const providerId = `pass:${paymentId}`
  if (pay.status === 'refunded' || mercadoPagoFullyRefunded(pay) || (pay.status === 'charged_back' && pay.status_detail !== 'reimbursed')) {
    await revokeSubscription('mercadopago', providerId, pay.status === 'charged_back' ? 'chargeback' : 'refund',
      { payment: paymentId, detail: pay.status_detail })
    return
  }
  if (pay.status !== 'approved') { console.log(`MP pase ${paymentId} status ${pay.status}: sin acción`); return }

  const { data: plan } = await admin().from('plans').select('slug, price_ars, price_ars_annual').eq('slug', String(ref.plan_slug || '')).maybeSingle()
  const check = checkMercadoPagoPlanPass(pay, plan, ref)
  if (!check.ok) {
    console.error(`MP pase ${paymentId} rechazado (${check.reason}): ${pay.transaction_amount} ${pay.currency_id} ${ref.plan_slug}`)
    return
  }

  const { data: cur } = await admin().from('subscriptions')
    .select('provider_subscription_id, status, current_period_end').eq('user_id', ref.user_id!).maybeSingle()
  if (cur?.provider_subscription_id === providerId) { console.log(`MP pase ${paymentId}: ya acreditado`); return }

  const now = new Date()
  const curEnd = cur?.current_period_end ? new Date(cur.current_period_end) : null
  const start = cur?.status === 'active' && curEnd && curEnd > now ? curEnd : now
  const end = new Date(start)
  end.setMonth(end.getMonth() + (ref.period === 'annual' ? 12 : 1))

  const { error } = await admin().rpc('activate_subscription', {
    p_user_id: ref.user_id, p_plan_slug: ref.plan_slug, p_provider: 'mercadopago', p_provider_id: providerId,
    p_period_start: start.toISOString(), p_period_end: end.toISOString(), p_auto_renew: false,
  })
  if (error) throw new Error(`activate_subscription (pase): ${error.message}`)
  console.log(`MP pase ${paymentId}: ${ref.plan_slug} hasta ${end.toISOString()}`)
}
