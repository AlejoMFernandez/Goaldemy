// reconcile-subscriptions — conciliación diaria de suscripciones web (S2)
//
// Compara las suscripciones de la base con el proveedor y anota las diferencias
// en payment_reconcile_log. NO corrige nada sola: las diferencias se revisan a
// mano (o se re-sincronizan reenviando el webhook desde el dashboard del proveedor).
//
//  1) Local → remoto: cada fila de subscriptions con provider stripe/mercadopago
//     y status active/past_due (o vencida hace < 3 días) se consulta al proveedor:
//       • remote_not_active: activa acá, cancelada/pausada/impaga allá.
//       • missing_remote:    el proveedor no la encuentra.
//       • plan_mismatch:     el precio/monto no corresponde al plan local.
//       • period_mismatch:   el fin de período difiere en más de 3 días.
//  2) Remoto → local: suscripciones activas en Stripe (status=active) y
//     preapprovals autorizados de MP que acá no están activas → missing_local.
//
// Secrets: CRON_SECRET (obligatorio, header x-goaldemy-cron-secret),
//          STRIPE_SECRET_KEY y/o MERCADOPAGO_ACCESS_TOKEN (sin la de un proveedor, se saltea).
// SQL: supabase/pendientes/2026-12-01-pagos-reembolsos.sql (tabla payment_reconcile_log).
// Deploy: supabase functions deploy reconcile-subscriptions --no-verify-jwt
// Body opcional: { "dry_run": true } → no escribe el log, sólo devuelve el resumen.

import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient, SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { verifySharedSecret, parseRef, checkMercadoPagoPreapproval } from '../_shared/signatures.ts'

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })

const DAY = 86400000
const PERIOD_TOLERANCE_MS = 3 * DAY
const MAX_ROWS = 2000

type Issue = {
  provider: string; provider_subscription_id: string | null; user_id: string | null; issue: string
  local_status?: string | null; remote_status?: string | null
  local_period_end?: string | null; remote_period_end?: string | null; details?: Record<string, unknown>
}

serve(async (req) => {
  if (req.method !== 'POST') return json(405, { error: 'Método no permitido' })
  const auth = verifySharedSecret(req.headers.get('x-goaldemy-cron-secret'), Deno.env.get('CRON_SECRET'))
  if (!auth.ok) return auth.reason === 'secret_not_configured'
    ? json(500, { error: 'CRON_SECRET no configurado' })
    : json(401, { error: 'No autorizado' })

  let payload: Record<string, unknown> = {}
  try { payload = await req.json() } catch { /* body vacío */ }
  const dryRun = payload.dry_run === true

  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } })
  const runId = crypto.randomUUID()
  const issues: Issue[] = []
  const summary: Record<string, unknown> = { run_id: runId }

  try {
    const since = new Date(Date.now() - 3 * DAY).toISOString()
    const { data: rows, error } = await db.from('subscriptions')
      .select('user_id, plan_slug, status, provider, provider_subscription_id, current_period_end')
      .in('provider', ['stripe', 'mercadopago'])
      .or(`status.in.(active,past_due),current_period_end.gte."${since}"`)
      .limit(MAX_ROWS)
    if (error) throw error
    const { data: plans } = await db.from('plans').select('*')
    const planBySlug = new Map((plans || []).map((p: any) => [p.slug, p]))

    const stripeKey = Deno.env.get('STRIPE_SECRET_KEY')
    const mpToken = Deno.env.get('MERCADOPAGO_ACCESS_TOKEN')
    const localIds = new Set<string>()
    let checked = 0

    for (const row of rows || []) {
      if (!row.provider_subscription_id) continue
      // Pases de pago único (Checkout Pro): no hay preapproval que conciliar.
      if (row.provider_subscription_id.startsWith('pass:')) continue
      localIds.add(`${row.provider}:${row.provider_subscription_id}`)
      const localActive = row.status === 'active' && (!row.current_period_end || Date.parse(row.current_period_end) > Date.now())
      const base = {
        provider: row.provider, provider_subscription_id: row.provider_subscription_id, user_id: row.user_id,
        local_status: row.status, local_period_end: row.current_period_end,
      }
      try {
        if (row.provider === 'stripe' && stripeKey) {
          checked++
          const r = await stripe(stripeKey, `subscriptions/${encodeURIComponent(row.provider_subscription_id)}`)
          if (r.status === 404) { if (localActive) issues.push({ ...base, issue: 'missing_remote' }); continue }
          const sub = r.data
          const item = sub?.items?.data?.[0]
          const end = toIso(sub?.current_period_end ?? item?.current_period_end)
          const remoteActive = ['active', 'trialing'].includes(sub.status)
          const priceId = item?.price?.id
          const plan: any = planBySlug.get(row.plan_slug)
          if (localActive && !remoteActive) issues.push({ ...base, issue: 'remote_not_active', remote_status: sub.status, remote_period_end: end })
          else if (!localActive && remoteActive && row.status !== 'expired') issues.push({ ...base, issue: 'missing_local', remote_status: sub.status, remote_period_end: end })
          if (plan && priceId && ![plan.stripe_price_id, plan.stripe_price_id_annual].includes(priceId)) {
            issues.push({ ...base, issue: 'plan_mismatch', remote_status: sub.status, details: { price_id: priceId, plan: row.plan_slug } })
          }
          if (localActive && remoteActive && end && row.current_period_end &&
              Math.abs(Date.parse(end) - Date.parse(row.current_period_end)) > PERIOD_TOLERANCE_MS) {
            issues.push({ ...base, issue: 'period_mismatch', remote_status: sub.status, remote_period_end: end })
          }
        } else if (row.provider === 'mercadopago' && mpToken) {
          checked++
          const r = await mp(mpToken, `preapproval/${encodeURIComponent(row.provider_subscription_id)}`)
          if (r.status === 404) { if (localActive) issues.push({ ...base, issue: 'missing_remote' }); continue }
          const pre = r.data
          const remoteActive = pre.status === 'authorized'
          const next = pre.next_payment_date ? new Date(pre.next_payment_date).toISOString() : null
          if (localActive && !remoteActive) issues.push({ ...base, issue: 'remote_not_active', remote_status: pre.status, remote_period_end: next })
          else if (!localActive && remoteActive && row.status !== 'expired') issues.push({ ...base, issue: 'missing_local', remote_status: pre.status, remote_period_end: next })
          const ref = parseRef(pre.external_reference)
          const check = checkMercadoPagoPreapproval(pre, planBySlug.get(row.plan_slug) as any, { ...ref, plan_slug: row.plan_slug })
          if (!check.ok || (ref.user_id && ref.user_id !== row.user_id)) {
            issues.push({ ...base, issue: 'plan_mismatch', remote_status: pre.status,
              details: { reason: check.ok ? 'user_mismatch' : check.reason, amount: pre.auto_recurring?.transaction_amount, ref_plan: ref.plan_slug } })
          }
          // MP: el período local = próximo cobro + 2 días de gracia.
          if (localActive && remoteActive && next && row.current_period_end &&
              Math.abs(Date.parse(next) + 2 * DAY - Date.parse(row.current_period_end)) > PERIOD_TOLERANCE_MS) {
            issues.push({ ...base, issue: 'period_mismatch', remote_status: pre.status, remote_period_end: next })
          }
        }
      } catch (e) {
        issues.push({ ...base, issue: 'error', details: { message: String((e as Error).message).slice(0, 300) } })
      }
    }
    summary.local_checked = checked

    // Remoto → local
    if (stripeKey) {
      let after = '', pages = 0, seen = 0
      do {
        const r = await stripe(stripeKey, `subscriptions?status=active&limit=100${after ? `&starting_after=${after}` : ''}`)
        for (const sub of r.data?.data || []) {
          seen++
          if (!localIds.has(`stripe:${sub.id}`)) {
            issues.push({ provider: 'stripe', provider_subscription_id: sub.id, user_id: sub.metadata?.user_id ?? null,
              issue: 'missing_local', remote_status: sub.status, details: { plan: sub.metadata?.plan_slug } })
          }
        }
        after = r.data?.has_more ? r.data.data.at(-1)?.id : ''
      } while (after && ++pages < 20)
      summary.stripe_remote_active = seen
    }
    if (mpToken) {
      let offset = 0, seen = 0, total = 0
      do {
        const r = await mp(mpToken, `preapproval/search?status=authorized&limit=100&offset=${offset}`)
        const results = r.data?.results || []
        total = Number(r.data?.paging?.total || 0)
        for (const pre of results) {
          seen++
          if (!localIds.has(`mercadopago:${pre.id}`)) {
            const ref = parseRef(pre.external_reference)
            issues.push({ provider: 'mercadopago', provider_subscription_id: pre.id, user_id: ref.user_id ?? null,
              issue: 'missing_local', remote_status: pre.status, details: { plan: ref.plan_slug } })
          }
        }
        offset += 100
        if (!results.length) break
      } while (offset < total && offset < 2000)
      summary.mp_remote_authorized = seen
    }

    summary.issues = issues.length
    summary.by_issue = issues.reduce((acc: Record<string, number>, i) => ((acc[i.issue] = (acc[i.issue] || 0) + 1), acc), {})

    if (!dryRun && issues.length) {
      const { error: insErr } = await db.from('payment_reconcile_log').insert(issues.map((i) => ({
        run_id: runId, provider: i.provider, provider_subscription_id: i.provider_subscription_id,
        user_id: isUuidLike(i.user_id) ? i.user_id : null, issue: i.issue,
        local_status: i.local_status ?? null, remote_status: i.remote_status ?? null,
        local_period_end: i.local_period_end ?? null, remote_period_end: i.remote_period_end ?? null,
        details: i.details ?? {},
      })))
      if (insErr) throw insErr
    }
    return json(200, { ok: true, dry_run: dryRun, ...summary, sample: dryRun ? issues.slice(0, 50) : undefined })
  } catch (e) {
    console.error('reconcile-subscriptions', e)
    return json(500, { error: 'Error interno', run_id: runId })
  }
})

const isUuidLike = (s: unknown) => typeof s === 'string' && /^[0-9a-f-]{36}$/i.test(s)
const toIso = (s?: number | null) => (s ? new Date(s * 1000).toISOString() : null)

async function stripe(key: string, path: string): Promise<{ status: number; data: any }> {
  const res = await fetch(`https://api.stripe.com/v1/${path}`, { headers: { Authorization: `Basic ${btoa(key + ':')}` } })
  const data = await res.json().catch(() => null)
  if (!res.ok && res.status !== 404) throw new Error(`Stripe ${res.status}: ${data?.error?.message || ''}`)
  return { status: res.status, data }
}

async function mp(token: string, path: string): Promise<{ status: number; data: any }> {
  const res = await fetch(`https://api.mercadopago.com/${path}`, { headers: { Authorization: `Bearer ${token}` } })
  const data = await res.json().catch(() => null)
  if (!res.ok && res.status !== 404) throw new Error(`MP ${res.status}: ${data?.message || ''}`)
  return { status: res.status, data }
}
