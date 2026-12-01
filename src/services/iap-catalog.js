/**
 * CATÁLOGO DE COMPRAS (único lugar con IDs de productos y precios base)
 *
 * Precios en USD = los decididos en el brief de lanzamiento. En la app nativa se
 * muestran los precios LOCALIZADOS que devuelve la tienda (RevenueCat); estos se
 * usan en la web y como respaldo.
 *
 * ¡Mantener en sync con supabase/pendientes/2026-11-28-monetizacion.sql
 * (tabla iap_products), que es lo que el servidor acredita!
 */

/** Entitlements de RevenueCat (identificadores exactos del dashboard). */
export const ENTITLEMENTS = { pro: 'pro', legend: 'legend' }

/** Offering por defecto de RevenueCat (opcional: si no existe, se usan los IDs). */
export const DEFAULT_OFFERING = 'default'

/**
 * Suscripciones. iOS: un producto por período. Google Play: una suscripción con
 * dos planes base (RevenueCat los identifica como "<suscripción>:<plan base>").
 */
export const SUBSCRIPTIONS = [
  { key: 'pro_monthly', plan: 'pro', period: 'monthly', usd: 4.99, ios: 'fulvo_pro_mensual', android: 'fulvo_pro:mensual' },
  { key: 'pro_annual', plan: 'pro', period: 'annual', usd: 39.99, ios: 'fulvo_pro_anual', android: 'fulvo_pro:anual' },
  { key: 'legend_monthly', plan: 'legend', period: 'monthly', usd: 9.99, ios: 'fulvo_legend_mensual', android: 'fulvo_legend:mensual' },
  { key: 'legend_annual', plan: 'legend', period: 'annual', usd: 79.99, ios: 'fulvo_legend_anual', android: 'fulvo_legend:anual' },
]

/** Packs de Balones (consumibles; mismo ID en iOS, Android y web). */
export const BALONES_PACKS = [
  { id: 'fulvo_balones_80', balones: 80, usd: 0.99 },
  { id: 'fulvo_balones_500', balones: 500, usd: 4.99 },
  { id: 'fulvo_balones_1200', balones: 1200, usd: 9.99 },
  { id: 'fulvo_balones_2500', balones: 2500, usd: 19.99 },
  { id: 'fulvo_balones_6500', balones: 6500, usd: 49.99 },
]

/** Pack de inicio: una sola vez, visible 72 h desde el alta. */
export const STARTER_PACK = {
  id: 'fulvo_pack_inicio', usd: 1.99, balones: 300, fichas: 3000,
  cosmetic: 'frame_debut', cosmeticName: 'Debut', hours: 72, valueX: 5,
}

/** Platea suelta: la pista Platea del Abono del mes, sin suscripción. */
export const PLATEA = { id: 'fulvo_platea_mes', usd: 2.99 }

/** Intento extra (Balones) y topes diarios: los valida el servidor. Sin revancha desde el 01/12/2026. */
export const EXTRA_ATTEMPT = { extra: 10, dailyCap: 3, free: { free: 0, pro: 1, legend: 3 } }

// ── Helpers ──

/** Balones por dólar del pack más chico: base para calcular el "+X %". */
const BASE_RATE = BALONES_PACKS[0].balones / BALONES_PACKS[0].usd

/** Packs con bonus (% extra vs. el pack chico) y el de mejor valor marcado. */
export function balonesPacksWithValue() {
  const rated = BALONES_PACKS.map(p => ({ ...p, rate: p.balones / p.usd }))
  const best = rated.reduce((a, b) => (b.rate > a.rate ? b : a))
  return rated.map(p => ({
    ...p,
    bonusPct: Math.max(0, Math.round((p.rate / BASE_RATE - 1) * 100)),
    best: p.id === best.id,
  }))
}

/** ID de tienda de una suscripción para la plataforma ('ios' | 'android'). */
export function subscriptionProductId(plan, period, platform) {
  const s = SUBSCRIPTIONS.find(x => x.plan === plan && x.period === period)
  if (!s) return null
  return platform === 'android' ? s.android : s.ios
}

/** Todos los IDs de suscripciones para una plataforma. */
export function subscriptionIds(platform) {
  return SUBSCRIPTIONS.map(s => (platform === 'android' ? s.android : s.ios))
}

/** IDs de los consumibles (packs + pack de inicio + Platea). */
export function consumableIds() {
  return [...BALONES_PACKS.map(p => p.id), STARTER_PACK.id, PLATEA.id]
}

/** "USD 4,99" con coma decimal. */
export function formatUsd(usd) {
  return 'USD ' + Number(usd).toLocaleString('es-AR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
}

/** Ahorro del anual vs. 12 meses (en %, redondeado). */
export function annualSavingPct(plan) {
  const m = SUBSCRIPTIONS.find(s => s.plan === plan && s.period === 'monthly')
  const a = SUBSCRIPTIONS.find(s => s.plan === plan && s.period === 'annual')
  if (!m || !a) return 0
  return Math.round((1 - a.usd / (m.usd * 12)) * 100)
}
