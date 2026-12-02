#!/usr/bin/env node
// Test offline de la verificación de webhooks de pagos (S2).
//
// Compila supabase/functions/_shared/signatures.ts (el MISMO módulo que usan las
// edge functions en Deno) con esbuild y prueba: firma válida, firma falsa, sin
// firma, sin secreto, timestamp vencido, evento repetido, cuerpo / monto
// alterado, secretos compartidos (cron, RevenueCat) y ventana de RevenueCat.
//
// Uso: node scripts/test-webhook-signatures.mjs  (sin red ni base; exit 1 si algo falla)
import { build } from 'esbuild'
import { createHmac } from 'node:crypto'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const root = join(dirname(fileURLToPath(import.meta.url)), '..')
const dir = mkdtempSync(join(tmpdir(), 'fulvo-sig-'))
const out = join(dir, 'signatures.mjs')
await build({
  entryPoints: [join(root, 'supabase/functions/_shared/signatures.ts')],
  outfile: out, format: 'esm', platform: 'neutral', bundle: true, logLevel: 'error',
})
const S = await import(pathToFileURL(out).href)
rmSync(dir, { recursive: true, force: true })

let passed = 0, failed = 0
async function t(name, fn) {
  try { await fn(); passed++; console.log(`  ✓ ${name}`) }
  catch (e) { failed++; console.error(`  ✗ ${name}\n    ${e.message}`) }
}
function eq(actual, expected, msg = '') {
  const a = JSON.stringify(actual), b = JSON.stringify(expected)
  if (a !== b) throw new Error(`${msg} esperaba ${b}, llegó ${a}`)
}
const hmac = (secret, payload) => createHmac('sha256', secret).update(payload).digest('hex')

// ─── Stripe ──────────────────────────────────────────────────────────
console.log('Stripe')
const WHSEC = 'whsec_test_123'
const now = Date.parse('2026-12-01T12:00:00Z')
const t0 = Math.floor(now / 1000)
const body = JSON.stringify({ id: 'evt_1', type: 'invoice.paid', data: { object: { amount_paid: 499 } } })
const stripeHeader = (b = body, ts = t0, secret = WHSEC) => `t=${ts},v1=${hmac(secret, `${ts}.${b}`)}`

await t('firma válida', async () => eq(await S.verifyStripeSignature(body, stripeHeader(), WHSEC, { nowMs: now }), { ok: true }))
await t('acepta varias v1 (rotación de secreto)', async () => {
  const h = `t=${t0},v1=${'0'.repeat(64)},v1=${hmac(WHSEC, `${t0}.${body}`)}`
  eq((await S.verifyStripeSignature(body, h, WHSEC, { nowMs: now })).ok, true)
})
await t('firma falsa (otro secreto)', async () =>
  eq(await S.verifyStripeSignature(body, stripeHeader(body, t0, 'whsec_otro'), WHSEC, { nowMs: now }), { ok: false, reason: 'bad_signature' }))
await t('sin firma', async () => eq(await S.verifyStripeSignature(body, null, WHSEC, { nowMs: now }), { ok: false, reason: 'missing_signature' }))
await t('sin secreto configurado → rechaza', async () =>
  eq(await S.verifyStripeSignature(body, stripeHeader(), '', { nowMs: now }), { ok: false, reason: 'secret_not_configured' }))
await t('timestamp vencido (6 min)', async () =>
  eq(await S.verifyStripeSignature(body, stripeHeader(body, t0 - 360), WHSEC, { nowMs: now }), { ok: false, reason: 'timestamp_out_of_window' }))
await t('timestamp del futuro (6 min)', async () =>
  eq((await S.verifyStripeSignature(body, stripeHeader(body, t0 + 360), WHSEC, { nowMs: now })).reason, 'timestamp_out_of_window'))
await t('monto alterado en el cuerpo → firma inválida', async () => {
  const tampered = body.replace('"amount_paid":499', '"amount_paid":1')
  eq(await S.verifyStripeSignature(tampered, stripeHeader(), WHSEC, { nowMs: now }), { ok: false, reason: 'bad_signature' })
})
await t('header malformado', async () => eq((await S.verifyStripeSignature(body, 'basura', WHSEC, { nowMs: now })).reason, 'malformed_signature'))

// ─── Mercado Pago ────────────────────────────────────────────────────
console.log('Mercado Pago')
const MPSEC = 'mp_secret_abc'
const reqId = 'bb56a2f1-6aae-46ac-982e-9dcd3581d08e'
const mpSig = (dataId, ts, secret = MPSEC, rid = reqId) => `ts=${ts},v1=${hmac(secret, `id:${dataId.toLowerCase()};request-id:${rid};ts:${ts};`)}`
const mpArgs = (over = {}) => ({ xSignature: mpSig('123456', now), xRequestId: reqId, dataId: '123456', secret: MPSEC, nowMs: now, ...over })

await t('firma válida (ts en ms)', async () => eq(await S.verifyMercadoPagoSignature(mpArgs()), { ok: true }))
await t('firma válida (ts en s)', async () => eq(await S.verifyMercadoPagoSignature(mpArgs({ xSignature: mpSig('123456', t0) })), { ok: true }))
await t('data.id alfanumérico se firma en minúsculas', async () =>
  eq(await S.verifyMercadoPagoSignature(mpArgs({ dataId: 'ABC123', xSignature: mpSig('ABC123', now) })), { ok: true }))
await t('manifest según la doc de MP', async () =>
  eq(S.mercadoPagoManifest('123456', reqId, '1704908010'), `id:123456;request-id:${reqId};ts:1704908010;`))
await t('firma falsa', async () =>
  eq(await S.verifyMercadoPagoSignature(mpArgs({ xSignature: mpSig('123456', now, 'otro') })), { ok: false, reason: 'bad_signature' }))
await t('firma de otro pago (data.id cambiado)', async () =>
  eq(await S.verifyMercadoPagoSignature(mpArgs({ dataId: '999999' })), { ok: false, reason: 'bad_signature' }))
await t('firma con otro x-request-id', async () =>
  eq(await S.verifyMercadoPagoSignature(mpArgs({ xRequestId: 'otro-request' })), { ok: false, reason: 'bad_signature' }))
await t('sin firma', async () => eq(await S.verifyMercadoPagoSignature(mpArgs({ xSignature: null })), { ok: false, reason: 'missing_signature' }))
await t('sin secreto configurado → rechaza (antes se salteaba)', async () =>
  eq(await S.verifyMercadoPagoSignature(mpArgs({ secret: undefined })), { ok: false, reason: 'secret_not_configured' }))
await t('ts vencido (10 min)', async () =>
  eq(await S.verifyMercadoPagoSignature(mpArgs({ xSignature: mpSig('123456', now - 600_000) })), { ok: false, reason: 'timestamp_out_of_window' }))
await t('ts dentro de la ventana (4 min)', async () =>
  eq(await S.verifyMercadoPagoSignature(mpArgs({ xSignature: mpSig('123456', now - 240_000) })), { ok: true }))

// ─── Evento repetido (idempotencia) ─────────────────────────────────
console.log('Idempotencia')
// Misma semántica que webhook_event_begin (supabase/pendientes/2026-11-24-09).
function memoryStore() {
  const rows = new Map()
  return {
    begin(provider, id) {
      const k = `${provider}:${id}`
      const r = rows.get(k)
      if (!r) { rows.set(k, { status: 'processing' }); return 'new' }
      if (r.status === 'done') return 'duplicate'
      if (r.status === 'processing') return 'in_progress'
      r.status = 'processing'; return 'new'
    },
    finish(provider, id, ok) { rows.get(`${provider}:${id}`).status = ok ? 'done' : 'failed' },
  }
}
await t('evento de Stripe repetido → duplicate', async () => {
  const st = memoryStore()
  eq(st.begin('stripe', 'evt_1'), 'new'); st.finish('stripe', 'evt_1', true)
  eq(st.begin('stripe', 'evt_1'), 'duplicate')
})
await t('evento fallido se reprocesa, en curso → 409', async () => {
  const st = memoryStore()
  eq(st.begin('stripe', 'evt_2'), 'new'); eq(st.begin('stripe', 'evt_2'), 'in_progress')
  st.finish('stripe', 'evt_2', false); eq(st.begin('stripe', 'evt_2'), 'new')
})
await t('notificación de MP repetida (mismo id) → mismo event id', async () => {
  const b = { id: 12345, type: 'payment', action: 'payment.updated', data: { id: '999' } }
  const a1 = S.mercadoPagoEventId(b, 'payment', '999', 'req-1')
  const a2 = S.mercadoPagoEventId(b, 'payment', '999', 'req-2')   // reintento de MP con otro request-id
  eq(a1, a2)
  const st = memoryStore(); eq(st.begin('mercadopago', a1), 'new'); st.finish('mercadopago', a1, true)
  eq(st.begin('mercadopago', a2), 'duplicate')
})
await t('IPN sin id: el request-id separa cambios de estado del mismo pago', async () => {
  const a = S.mercadoPagoEventId({}, 'payment', '999', 'req-aprobado')
  const b = S.mercadoPagoEventId({}, 'payment', '999', 'req-reembolso')
  if (a === b) throw new Error('el reembolso quedaría deduplicado con la aprobación')
})

// ─── Monto / moneda / usuario / producto ────────────────────────────
console.log('Validación contra la tabla')
const UID = '11111111-2222-4333-8444-555555555555'
const product = { product_id: 'fulvo_balones_500', kind: 'balones', price_ars: 499900 }
const ref = { user_id: UID, product_id: 'fulvo_balones_500' }
const pay = (over = {}) => ({ status: 'approved', currency_id: 'ARS', transaction_amount: 4999, additional_info: { items: [{ id: 'fulvo_balones_500' }] }, ...over })

await t('pago correcto', async () => eq(S.checkMercadoPagoPayment(pay(), product, ref), { ok: true }))
await t('monto alterado (menor)', async () => eq(S.checkMercadoPagoPayment(pay({ transaction_amount: 49.99 }), product, ref), { ok: false, reason: 'amount_too_low' }))
await t('moneda distinta', async () => eq(S.checkMercadoPagoPayment(pay({ currency_id: 'BRL' }), product, ref).reason, 'bad_currency'))
await t('no aprobado', async () => eq(S.checkMercadoPagoPayment(pay({ status: 'pending' }), product, ref).reason, 'not_approved'))
await t('usuario inválido en external_reference', async () => eq(S.checkMercadoPagoPayment(pay(), product, { ...ref, user_id: 'admin' }).reason, 'bad_user_ref'))
await t('producto de la referencia ≠ ítem cobrado', async () =>
  eq(S.checkMercadoPagoPayment(pay({ additional_info: { items: [{ id: 'fulvo_balones_80' }] } }), product, ref).reason, 'item_mismatch'))
await t('producto que no se vende en la web', async () =>
  eq(S.checkMercadoPagoPayment(pay(), { ...product, price_ars: null }, ref).reason, 'product_not_sold_on_web'))
await t('external_reference roto', async () => eq(S.parseRef('{no json'), {}))

const plan = { slug: 'pro', price_ars: 299900, price_ars_annual: 2999900 }
const pre = (over = {}) => ({ auto_recurring: { frequency: 1, frequency_type: 'months', transaction_amount: 2999, currency_id: 'ARS' }, ...over })
await t('preapproval correcto', async () => eq(S.checkMercadoPagoPreapproval(pre(), plan, { user_id: UID, plan_slug: 'pro' }), { ok: true }))
await t('preapproval con monto alterado', async () =>
  eq(S.checkMercadoPagoPreapproval(pre({ auto_recurring: { frequency: 1, frequency_type: 'months', transaction_amount: 10, currency_id: 'ARS' } }), plan, { user_id: UID, plan_slug: 'pro' }).reason, 'amount_too_low'))
await t('preapproval anual cobrado como mensual', async () =>
  eq(S.checkMercadoPagoPreapproval(pre({ auto_recurring: { frequency: 12, frequency_type: 'months', transaction_amount: 2999, currency_id: 'ARS' } }), plan, { user_id: UID, plan_slug: 'pro' }).reason, 'amount_too_low'))
await t('preapproval de otro plan', async () => eq(S.checkMercadoPagoPreapproval(pre(), plan, { user_id: UID, plan_slug: 'legend' }).reason, 'unknown_plan'))

await t('reembolso total / parcial de Stripe', async () => {
  eq(S.stripeFullyRefunded({ amount: 499, amount_refunded: 499 }), true)
  eq(S.stripeFullyRefunded({ amount: 499, amount_refunded: 100, refunded: false }), false)
})
await t('reembolso total / parcial de MP', async () => {
  eq(S.mercadoPagoFullyRefunded({ status: 'refunded' }), true)
  eq(S.mercadoPagoFullyRefunded({ status: 'approved', transaction_amount: 100, transaction_amount_refunded: 50 }), false)
})

// ─── Secretos compartidos y ventana de RevenueCat ───────────────────
console.log('Cron / RevenueCat')
await t('CRON_SECRET sin configurar → nunca abierta', async () => eq(S.verifySharedSecret('cualquier', ''), { ok: false, reason: 'secret_not_configured' }))
await t('CRON_SECRET vacío en el header', async () => eq(S.verifySharedSecret(null, 's3cr3t').reason, 'missing_secret'))
await t('CRON_SECRET incorrecto / correcto', async () => {
  eq(S.verifySharedSecret('s3cr3', 's3cr3t').reason, 'bad_secret')
  eq(S.verifySharedSecret('s3cr3t', 's3cr3t'), { ok: true })
})
await t('RevenueCat: evento viejo / del futuro / ok', async () => {
  const H = 3600_000
  eq(S.checkEventAge(now - 80 * H, now, 72 * H).reason, 'event_too_old')
  eq(S.checkEventAge(now + 2 * H, now, 72 * H).reason, 'timestamp_in_future')
  eq(S.checkEventAge(undefined, now, 72 * H).reason, 'missing_timestamp')
  eq(S.checkEventAge(now - 2 * H, now, 72 * H), { ok: true })
})
await t('timingSafeEqual', async () => {
  eq(S.timingSafeEqual('abc', 'abc'), true); eq(S.timingSafeEqual('abc', 'abd'), false); eq(S.timingSafeEqual('abc', 'abcd'), false)
})

console.log(`\n${passed} ok, ${failed} fallidos`)
process.exit(failed ? 1 : 0)
