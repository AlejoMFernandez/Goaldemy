// Verificación de webhooks y validaciones de pagos — lógica pura, sin I/O.
//
// Lo importan las edge functions (Deno) y el test offline
// `scripts/test-webhook-signatures.mjs` (Node 20+, lo compila con esbuild).
// Por eso: sólo Web Crypto (`crypto.subtle`) y `TextEncoder`, nada de `Deno.*`
// ni de imports remotos.

export type Check = { ok: true } | { ok: false; reason: string }
const fail = (reason: string): Check => ({ ok: false, reason })
const OK: Check = { ok: true }

const enc = new TextEncoder()

/** Comparación en tiempo constante (no corta en el primer byte distinto ni por largo). */
export function timingSafeEqual(a: string, b: string): boolean {
  const ab = enc.encode(String(a ?? ''))
  const bb = enc.encode(String(b ?? ''))
  let diff = ab.length ^ bb.length
  const n = Math.max(ab.length, bb.length)
  for (let i = 0; i < n; i++) diff |= (ab[i] ?? 0) ^ (bb[i] ?? 0)
  return diff === 0
}

export async function hmacSha256Hex(secret: string, payload: string): Promise<string> {
  const key = await crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'])
  const sig = await crypto.subtle.sign('HMAC', key, enc.encode(payload))
  return Array.from(new Uint8Array(sig)).map((b) => b.toString(16).padStart(2, '0')).join('')
}

/** Secreto compartido en un header (cron, RevenueCat). Sin secreto configurado → nunca pasa. */
export function verifySharedSecret(received: string | null | undefined, expected: string | null | undefined): Check {
  if (!expected) return fail('secret_not_configured')
  if (!received) return fail('missing_secret')
  return timingSafeEqual(received, expected) ? OK : fail('bad_secret')
}

/** Convierte un timestamp en s o ms a ms. */
export function toMs(ts: number): number {
  return ts > 1e12 ? ts : ts * 1000
}

/** ¿El timestamp está dentro de la ventana? (pasado o futuro, por reloj desfasado) */
export function withinWindow(tsMs: number, nowMs: number, toleranceMs: number): boolean {
  return Number.isFinite(tsMs) && tsMs > 0 && Math.abs(nowMs - tsMs) <= toleranceMs
}

// ─── Stripe ──────────────────────────────────────────────────────────
// Header `Stripe-Signature: t=<unix s>,v1=<hex>[,v1=…][,v0=…]`, firmado HMAC-SHA256
// sobre `${t}.${body}` con el secreto del endpoint (whsec_…).

export async function verifyStripeSignature(
  body: string, header: string | null | undefined, secret: string | null | undefined,
  opts: { toleranceSec?: number; nowMs?: number } = {},
): Promise<Check> {
  if (!secret) return fail('secret_not_configured')
  if (!header) return fail('missing_signature')
  let t = ''
  const v1: string[] = []
  for (const part of header.split(',')) {
    const i = part.indexOf('=')
    if (i < 0) continue
    const k = part.slice(0, i).trim()
    const v = part.slice(i + 1).trim()
    if (k === 't') t = v
    else if (k === 'v1') v1.push(v)
  }
  if (!t || !/^\d+$/.test(t) || !v1.length) return fail('malformed_signature')
  const now = opts.nowMs ?? Date.now()
  if (!withinWindow(Number(t) * 1000, now, (opts.toleranceSec ?? 300) * 1000)) return fail('timestamp_out_of_window')
  const expected = await hmacSha256Hex(secret, `${t}.${body}`)
  return v1.some((s) => timingSafeEqual(s, expected)) ? OK : fail('bad_signature')
}

// ─── Mercado Pago ────────────────────────────────────────────────────
// Header `x-signature: ts=<timestamp>,v1=<hex>` + `x-request-id`. Se firma
// HMAC-SHA256 el manifest `id:<data.id>;request-id:<x-request-id>;ts:<ts>;`
// (las partes que no vienen se omiten; data.id alfanumérico va en minúsculas).

export function parseMercadoPagoSignature(header: string | null | undefined): { ts: string; v1: string } {
  let ts = '', v1 = ''
  for (const part of String(header || '').split(',')) {
    const i = part.indexOf('=')
    if (i < 0) continue
    const k = part.slice(0, i).trim()
    const v = part.slice(i + 1).trim()
    if (k === 'ts') ts = v
    else if (k === 'v1') v1 = v
  }
  return { ts, v1 }
}

export function mercadoPagoManifest(dataId: string, requestId: string, ts: string): string {
  const id = /^[a-z0-9]+$/i.test(dataId) ? dataId.toLowerCase() : dataId
  let m = ''
  if (id) m += `id:${id};`
  if (requestId) m += `request-id:${requestId};`
  m += `ts:${ts};`
  return m
}

export async function verifyMercadoPagoSignature(args: {
  xSignature: string | null | undefined
  xRequestId: string | null | undefined
  dataId: string
  secret: string | null | undefined
  toleranceSec?: number
  nowMs?: number
}): Promise<Check> {
  if (!args.secret) return fail('secret_not_configured')
  if (!args.xSignature) return fail('missing_signature')
  if (!args.dataId) return fail('missing_data_id')
  const { ts, v1 } = parseMercadoPagoSignature(args.xSignature)
  if (!ts || !/^\d+$/.test(ts) || !v1) return fail('malformed_signature')
  const now = args.nowMs ?? Date.now()
  // MP manda ts en ms (a veces en s, según la integración): aceptamos los dos.
  if (!withinWindow(toMs(Number(ts)), now, (args.toleranceSec ?? 300) * 1000)) return fail('timestamp_out_of_window')
  const expected = await hmacSha256Hex(args.secret, mercadoPagoManifest(args.dataId, String(args.xRequestId || ''), ts))
  return timingSafeEqual(expected, v1.toLowerCase()) ? OK : fail('bad_signature')
}

/**
 * Id de idempotencia de una notificación de MP. Si la notificación trae su
 * propio id (webhooks v2) lo usamos: los reintentos de MP repiten ese id.
 * Si no (IPN por query string), uno compuesto que incluye el x-request-id: un
 * mismo pago cambia de estado (aprobado → reembolsado) con el mismo tópico y
 * acción, así que sin request-id se perdería el segundo aviso. Las operaciones
 * de abajo son idempotentes por transacción, así que un doble aviso no acredita dos veces.
 */
export function mercadoPagoEventId(body: any, type: string, dataId: string, requestId = ''): string {
  if (body?.id != null && body?.data?.id != null) return String(body.id)
  return `${type}:${dataId}:${body?.action || ''}:${requestId}`
}

// ─── Validación de lo que devuelve el proveedor ─────────────────────

export type MpPaymentRef = { user_id?: string; product_id?: string; plan_slug?: string; period?: string; kind?: string }
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
export const isUuid = (s: unknown) => typeof s === 'string' && UUID_RE.test(s)

export function parseRef(ref: unknown): MpPaymentRef {
  try {
    const v = JSON.parse(String(ref || '{}'))
    return v && typeof v === 'object' ? v : {}
  } catch { return {} }
}

/**
 * Pago suelto de MP (packs, pack de inicio, Platea): el pago CONSULTADO a la API
 * tiene que coincidir con lo que vendimos. `product` = fila de iap_products.
 * Montos en centavos de ARS (iap_products.price_ars).
 */
export function checkMercadoPagoPayment(
  pay: any, product: { product_id: string; kind: string; price_ars: number | null } | null, ref: MpPaymentRef,
): Check {
  if (!isUuid(ref.user_id)) return fail('bad_user_ref')
  if (!ref.product_id) return fail('missing_product_ref')
  if (!product || product.product_id !== ref.product_id) return fail('unknown_product')
  if (product.kind === 'subscription' || !product.price_ars) return fail('product_not_sold_on_web')
  if (pay?.status !== 'approved') return fail('not_approved')
  if (pay?.currency_id !== 'ARS') return fail('bad_currency')
  const paid = Math.round(Number(pay?.transaction_amount || 0) * 100)
  if (!(paid >= product.price_ars)) return fail('amount_too_low')
  // Si MP informa los ítems, el primero tiene que ser el producto de la referencia.
  const itemId = pay?.additional_info?.items?.[0]?.id
  if (itemId != null && String(itemId) !== product.product_id) return fail('item_mismatch')
  return OK
}

/**
 * Suscripción de MP (preapproval): monto y moneda contra el plan.
 * `plan` = fila de plans (price_ars / price_ars_annual en centavos).
 */
export function checkMercadoPagoPreapproval(
  pre: any, plan: { slug: string; price_ars: number | null; price_ars_annual?: number | null } | null, ref: MpPaymentRef,
): Check {
  if (!isUuid(ref.user_id)) return fail('bad_user_ref')
  if (!plan || plan.slug !== ref.plan_slug) return fail('unknown_plan')
  const ar = pre?.auto_recurring || {}
  if (ar.currency_id && ar.currency_id !== 'ARS') return fail('bad_currency')
  const annual = Number(ar.frequency) === 12 && ar.frequency_type === 'months'
  const expected = annual ? plan.price_ars_annual : plan.price_ars
  if (!expected) return fail('plan_without_price')
  const amount = Math.round(Number(ar.transaction_amount || 0) * 100)
  if (!(amount >= expected)) return fail('amount_too_low')
  return OK
}

/**
 * Plan PRO pagado como pago único (Checkout Pro, external_reference.kind = 'plan_pass'):
 * monto, moneda e ítem contra el plan. `plan` = fila de plans (centavos de ARS).
 */
export function checkMercadoPagoPlanPass(
  pay: any, plan: { slug: string; price_ars: number | null; price_ars_annual?: number | null } | null, ref: MpPaymentRef,
): Check {
  if (!isUuid(ref.user_id)) return fail('bad_user_ref')
  if (ref.kind !== 'plan_pass') return fail('not_a_plan_pass')
  if (!plan || plan.slug !== ref.plan_slug) return fail('unknown_plan')
  if (pay?.status !== 'approved') return fail('not_approved')
  if (pay?.currency_id !== 'ARS') return fail('bad_currency')
  const annual = ref.period === 'annual'
  const expected = annual ? plan.price_ars_annual : plan.price_ars
  if (!expected) return fail('plan_without_price')
  const paid = Math.round(Number(pay?.transaction_amount || 0) * 100)
  if (!(paid >= expected)) return fail('amount_too_low')
  const itemId = pay?.additional_info?.items?.[0]?.id
  if (itemId != null && String(itemId) !== `${plan.slug}-${annual ? '12m' : '1m'}`) return fail('item_mismatch')
  return OK
}

/** Reembolso total de un cargo de Stripe (los parciales no quitan el plan). */
export function stripeFullyRefunded(charge: any): boolean {
  const amount = Number(charge?.amount || 0)
  const refunded = Number(charge?.amount_refunded || 0)
  return charge?.refunded === true || (amount > 0 && refunded >= amount)
}

/** Reembolso total de un pago de MP. */
export function mercadoPagoFullyRefunded(pay: any): boolean {
  if (pay?.status === 'refunded') return true
  const amount = Number(pay?.transaction_amount || 0)
  const refunded = Number(pay?.transaction_amount_refunded || 0)
  return amount > 0 && refunded >= amount
}

/** Ventana de eventos de RevenueCat (event_timestamp_ms). */
export function checkEventAge(tsMs: unknown, nowMs: number, maxAgeMs: number, maxFutureMs = 10 * 60_000): Check {
  const t = Number(tsMs)
  if (!Number.isFinite(t) || t <= 0) return fail('missing_timestamp')
  if (t - nowMs > maxFutureMs) return fail('timestamp_in_future')
  if (nowMs - t > maxAgeMs) return fail('event_too_old')
  return OK
}
