// revenuecat-webhook — compras de App Store / Google Play vía RevenueCat
//
//  • Autorización: RevenueCat manda el header Authorization con el valor que
//    configures en su dashboard. Tiene que coincidir con REVENUECAT_WEBHOOK_AUTH
//    (comparación en tiempo constante). Sin el secreto → 500 (mal configurado).
//  • Idempotente por event.id (tabla iap_webhook_events) y además por
//    transacción (iap_grants): un reenvío nunca acredita dos veces.
//  • Suscripciones (INITIAL_PURCHASE, RENEWAL, UNCANCELLATION, PRODUCT_CHANGE,
//    SUBSCRIPTION_EXTENDED, TEMPORARY_ENTITLEMENT_GRANT): activa / renueva el plan
//    con la fecha de vencimiento REAL de la tienda.
//    CANCELLATION: se apagó la renovación → sigue activo hasta el vencimiento
//    (salvo reembolso: vence ya). EXPIRATION: vence.
//  • Consumibles (NON_RENEWING_PURCHASE): packs de Balones, pack de inicio,
//    Platea suelta → iap_grant_product (add_balones / award_fichas / cosmético).
//    Reembolso (CANCELLATION de un consumible) → iap_refund_grant.
//  • TRANSFER (restaurar compras en otra cuenta): con REVENUECAT_SECRET_API_KEY
//    se re-sincronizan los entitlements de las dos cuentas; si no, se registra.
//  • app_user_id = id del usuario de Supabase (la app hace Purchases.configure
//    con appUserID = user.id). Ids anónimos de RevenueCat se ignoran.
//
//  Requiere supabase/pendientes/2026-11-28-monetizacion.sql.
//  Deploy: supabase functions deploy revenuecat-webhook --no-verify-jwt
//          supabase secrets set REVENUECAT_WEBHOOK_AUTH="Bearer <secreto-largo>"

import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient, SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2'

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

let _admin: SupabaseClient | null = null
function admin(): SupabaseClient {
  if (!_admin) {
    _admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
      auth: { persistSession: false },
    })
  }
  return _admin
}

function timingSafeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder()
  const ab = enc.encode(a), bb = enc.encode(b)
  let diff = ab.length ^ bb.length
  for (let i = 0; i < Math.max(ab.length, bb.length); i++) diff |= (ab[i] ?? 0) ^ (bb[i] ?? 0)
  return diff === 0
}

const iso = (ms?: number | null) => (ms ? new Date(ms).toISOString() : null)

class Ignore extends Error {}

serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const secret = Deno.env.get('REVENUECAT_WEBHOOK_AUTH')
  if (!secret) { console.error('REVENUECAT_WEBHOOK_AUTH no configurado'); return json({ error: 'misconfigured' }, 500) }
  const auth = req.headers.get('authorization') || ''
  if (!timingSafeEqual(auth, secret)) return json({ error: 'unauthorized' }, 401)

  let body: any
  try { body = await req.json() } catch { return json({ error: 'bad json' }, 400) }
  const ev = body?.event
  if (!ev?.id || !ev?.type) return json({ error: 'bad payload' }, 400)

  if (ev.type === 'TEST') return json({ received: true, test: true })

  const { data: state, error } = await admin().rpc('iap_event_begin', {
    p_event_id: String(ev.id), p_type: String(ev.type), p_app_user_id: String(ev.app_user_id || ''), p_payload: body,
  })
  if (error) { console.error('iap_event_begin', error.message); return json({ error: 'db' }, 500) }
  if (state === 'duplicate') return json({ received: true, duplicate: true })
  if (state === 'in_progress') return json({ error: 'in progress' }, 409)

  try {
    const result = await handle(ev)
    await admin().rpc('iap_event_finish', { p_event_id: String(ev.id), p_status: 'done', p_error: result ? JSON.stringify(result).slice(0, 500) : null })
    return json({ received: true })
  } catch (e) {
    if (e instanceof Ignore) {
      await admin().rpc('iap_event_finish', { p_event_id: String(ev.id), p_status: 'ignored', p_error: e.message })
      return json({ received: true, ignored: e.message })
    }
    console.error('revenuecat-webhook', e)
    await admin().rpc('iap_event_finish', { p_event_id: String(ev.id), p_status: 'failed', p_error: String((e as Error)?.message || e) })
    return json({ error: (e as Error).message }, 500)   // RevenueCat reintenta
  }
})

/** Id de Supabase del evento (app_user_id o alguno de los alias). */
function userIdOf(ev: any): string | null {
  const cands = [ev.app_user_id, ev.original_app_user_id, ...(Array.isArray(ev.aliases) ? ev.aliases : [])]
  for (const c of cands) if (typeof c === 'string' && UUID_RE.test(c)) return c
  return null
}

function providerOf(store?: string): string {
  if (store === 'APP_STORE' || store === 'MAC_APP_STORE') return 'app_store'
  if (store === 'PLAY_STORE') return 'play_store'
  return 'revenuecat'
}

async function productRow(productId?: string | null) {
  if (!productId) return null
  const db = admin()
  let { data } = await db.from('iap_products').select('*').eq('product_id', productId).maybeSingle()
  if (!data && productId.includes(':')) {
    ;({ data } = await db.from('iap_products').select('*').eq('product_id', productId.split(':')[0]).maybeSingle())
  }
  return data as null | { product_id: string; kind: string; plan_slug: string | null }
}

function planFromEntitlements(ids: unknown): string | null {
  const list = Array.isArray(ids) ? ids.map(String) : []
  if (list.includes('legend')) return 'legend'
  if (list.includes('pro')) return 'pro'
  return null
}

async function handle(ev: any): Promise<unknown> {
  const type = String(ev.type)

  if (type === 'TRANSFER') return await handleTransfer(ev)

  const uid = userIdOf(ev)
  if (!uid) throw new Ignore(`sin usuario de Supabase (${ev.app_user_id})`)

  const allowSandbox = (Deno.env.get('REVENUECAT_ALLOW_SANDBOX') ?? 'true') !== 'false'
  if (ev.environment === 'SANDBOX' && !allowSandbox) throw new Ignore('sandbox deshabilitado')

  const product = await productRow(ev.product_id)
  const provider = providerOf(ev.store)
  const providerId = String(ev.original_transaction_id || ev.transaction_id || ev.id)

  // ── Consumibles ──
  if (type === 'NON_RENEWING_PURCHASE') {
    if (!product) throw new Error(`producto desconocido ${ev.product_id}`)   // falla → reintento cuando se cargue el producto
    const tx = 'rc:' + String(ev.transaction_id || ev.id)
    const { data, error } = await admin().rpc('iap_grant_product', {
      p_uid: uid, p_product_id: product.product_id, p_transaction_id: tx, p_source: 'revenuecat',
      p_meta: { store: ev.store, env: ev.environment, price: ev.price, currency: ev.currency, event: ev.id },
    })
    if (error) throw new Error(`iap_grant_product: ${error.message}`)
    if (data && data.ok === false) throw new Error(`iap_grant_product: ${data.error}`)
    return data
  }

  // ── Reembolso / cancelación ──
  if (type === 'CANCELLATION') {
    if (product && product.kind !== 'subscription') {
      const { data, error } = await admin().rpc('iap_refund_grant', { p_transaction_id: 'rc:' + String(ev.transaction_id || ev.id) })
      if (error) throw new Error(`iap_refund_grant: ${error.message}`)
      return data
    }
    const refunded = ev.cancel_reason === 'CUSTOMER_SUPPORT'
    const expired = ev.expiration_at_ms && ev.expiration_at_ms <= Date.now()
    if (refunded || expired) {
      const { error } = await admin().rpc('iap_expire_subscription', { p_uid: uid, p_provider_id: providerId, p_status: 'expired' })
      if (error) throw new Error(`iap_expire_subscription: ${error.message}`)
      return { expired: true, refunded }
    }
    return { auto_renew: false }   // sigue activa hasta expiration_at_ms; EXPIRATION la cierra
  }

  if (type === 'EXPIRATION') {
    const { error } = await admin().rpc('iap_expire_subscription', { p_uid: uid, p_provider_id: providerId, p_status: 'expired' })
    if (error) throw new Error(`iap_expire_subscription: ${error.message}`)
    return { expired: true }
  }

  if (type === 'BILLING_ISSUE' || type === 'SUBSCRIPTION_PAUSED') {
    // La tienda da período de gracia: la fecha de vencimiento ya contempla eso.
    return { noop: type }
  }

  // ── Alta / renovación / cambio ──
  if (['INITIAL_PURCHASE', 'RENEWAL', 'UNCANCELLATION', 'PRODUCT_CHANGE', 'SUBSCRIPTION_EXTENDED',
       'TEMPORARY_ENTITLEMENT_GRANT', 'REFUND_REVERSED'].includes(type)) {
    // PRODUCT_CHANGE avisa el cambio; el plan nuevo se aplica en el RENEWAL siguiente.
    if (type === 'PRODUCT_CHANGE') return { noop: 'product_change' }
    const plan = (product?.kind === 'subscription' ? product.plan_slug : null) || planFromEntitlements(ev.entitlement_ids)
    if (!plan) {
      // Un consumible que llega como INITIAL_PURCHASE (no debería): se acredita igual.
      if (product && product.kind !== 'subscription') {
        const { data, error } = await admin().rpc('iap_grant_product', {
          p_uid: uid, p_product_id: product.product_id, p_transaction_id: 'rc:' + String(ev.transaction_id || ev.id),
          p_source: 'revenuecat', p_meta: { event: ev.id },
        })
        if (error) throw new Error(`iap_grant_product: ${error.message}`)
        return data
      }
      throw new Error(`no se pudo resolver el plan de ${ev.product_id}`)
    }
    const end = iso(ev.expiration_at_ms)
    if (!end) throw new Error('evento sin expiration_at_ms')
    const { data, error } = await admin().rpc('iap_sync_subscription', {
      p_uid: uid, p_plan_slug: plan, p_provider: provider, p_provider_id: providerId,
      p_period_start: iso(ev.purchased_at_ms), p_period_end: end,
    })
    if (error) throw new Error(`iap_sync_subscription: ${error.message}`)
    return { plan, result: data }
  }

  throw new Ignore(`tipo no manejado ${type}`)
}

/** TRANSFER: re-sincroniza las cuentas involucradas con la API de RevenueCat. */
async function handleTransfer(ev: any) {
  const key = Deno.env.get('REVENUECAT_SECRET_API_KEY')
  const ids = [...(ev.transferred_from || []), ...(ev.transferred_to || [])].filter((x: unknown) => typeof x === 'string' && UUID_RE.test(x as string))
  if (!key) throw new Ignore(`TRANSFER sin REVENUECAT_SECRET_API_KEY (${ids.join(', ')})`)
  const out: Record<string, unknown> = {}
  for (const uid of ids) {
    const res = await fetch(`https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(uid)}`, {
      headers: { Authorization: `Bearer ${key}` },
    })
    if (!res.ok) throw new Error(`RevenueCat API ${res.status}`)
    const sub = (await res.json())?.subscriber
    const ents = sub?.entitlements || {}
    const now = Date.now()
    const active = (k: string) => ents[k] && (!ents[k].expires_date || Date.parse(ents[k].expires_date) > now)
    const plan = active('legend') ? 'legend' : active('pro') ? 'pro' : null
    if (plan) {
      const e = ents[plan]
      const prod = e.product_identifier
      const s = sub?.subscriptions?.[prod] || {}
      const { error } = await admin().rpc('iap_sync_subscription', {
        p_uid: uid, p_plan_slug: plan, p_provider: providerOf(s.store === 'app_store' ? 'APP_STORE' : s.store === 'play_store' ? 'PLAY_STORE' : ''),
        // Sin el original_transaction_id: el próximo RENEWAL lo corrige; si no llega, vence solo
        // por current_period_end (get_user_plan).
        p_provider_id: `rc-transfer:${prod}`,
        p_period_start: e.purchase_date || null, p_period_end: e.expires_date || new Date(now + 30 * 864e5).toISOString(),
      })
      if (error) throw new Error(`iap_sync_subscription: ${error.message}`)
      out[uid] = plan
    } else {
      // Se quedó sin entitlements: vence la suscripción de tienda que tuviera.
      const { data: row } = await admin().from('subscriptions').select('provider_subscription_id, provider').eq('user_id', uid).maybeSingle()
      if (row && ['app_store', 'play_store', 'revenuecat'].includes(row.provider)) {
        await admin().rpc('iap_expire_subscription', { p_uid: uid, p_provider_id: row.provider_subscription_id, p_status: 'expired' })
      }
      out[uid] = 'free'
    }
  }
  return out
}
