/**
 * COMPRAS — un solo API para la app nativa (RevenueCat) y la web (checkout actual).
 *
 *   iapMode()            'native' (RevenueCat listo) | 'web' (Mercado Pago/Stripe) | 'soon' (nativo sin clave)
 *   getStorePrices(ids)  { [productId]: { priceString, price, currency } } — precios LOCALES de la tienda
 *   buyProduct(id)       { ok, cancelled?, error? } — compra en la tienda (sólo nativo)
 *   restorePurchases()   { ok, entitlements } — botón "Restaurar compras" (exigido por Apple)
 *   getEntitlements()    { pro, legend } activos según la tienda
 *   waitForServer(fn)    espera a que el webhook acredite (polling corto)
 *
 * Reglas:
 *  - En nativo NUNCA se manda a pagar afuera (Apple lo prohíbe): no hay checkout web.
 *  - La plata se acredita SOLO en el servidor (webhook de RevenueCat → iap_grant_product /
 *    iap_sync_subscription). El cliente sólo compra y después vuelve a leer saldo/plan.
 *  - Sin VITE_REVENUECAT_IOS_KEY / VITE_REVENUECAT_ANDROID_KEY: modo 'soon' ("Próximamente").
 *  - El plugin se importa con import(): el bundle web no lo carga nunca.
 */
import { isNative, platform } from './native'
import { getAuthUser } from './auth'
import { ENTITLEMENTS, SUBSCRIPTIONS, subscriptionIds, consumableIds } from './iap-catalog'

const KEYS = {
  ios: import.meta.env.VITE_REVENUECAT_IOS_KEY || '',
  android: import.meta.env.VITE_REVENUECAT_ANDROID_KEY || '',
}

function apiKey() {
  const p = platform()
  return p === 'ios' || p === 'android' ? KEYS[p] : ''
}

/** Plataforma de tienda: 'ios' | 'android' | null (web). */
export function storePlatform() {
  if (!isNative()) return null
  const p = platform()
  return p === 'ios' || p === 'android' ? p : null
}

/** Nombre de la tienda para el copy. */
export function storeName() {
  const p = storePlatform()
  return p === 'ios' ? 'App Store' : p === 'android' ? 'Google Play' : 'Mercado Pago'
}

/** 'native' | 'web' | 'soon'. */
export function iapMode() {
  if (!isNative()) return 'web'
  return apiKey() ? 'native' : 'soon'
}

// ── Inicialización perezosa ──
let _mod = null
let _configuredFor = null   // user id con el que se configuró / logueó
let _configuring = null

async function plugin() {
  if (!_mod) _mod = import('@revenuecat/purchases-capacitor')
  return _mod
}

/** Configura RevenueCat (una vez) y lo ata al usuario de Supabase. Devuelve el plugin o null. */
async function ensure() {
  if (iapMode() !== 'native') return null
  const uid = getAuthUser()?.id || null
  if (!uid) return null   // sin cuenta no se compra: el webhook necesita saber a quién acreditar
  try {
    const { Purchases, LOG_LEVEL } = await plugin()
    if (!_configuredFor) {
      if (!_configuring) {
        _configuring = (async () => {
          if (import.meta.env.DEV) { try { await Purchases.setLogLevel({ level: LOG_LEVEL.DEBUG }) } catch { /* noop */ } }
          await Purchases.configure({ apiKey: apiKey(), appUserID: uid })
          _configuredFor = uid
        })().finally(() => { _configuring = null })
      }
      await _configuring
    }
    if (_configuredFor !== uid) {
      await Purchases.logIn({ appUserID: uid })
      _configuredFor = uid
    }
    return Purchases
  } catch (e) {
    console.warn('[iap] configure', e?.message || e)
    return null
  }
}

/** Al cerrar sesión: desvincula el usuario de RevenueCat (no tira). */
export async function iapLogout() {
  if (!_configuredFor) return
  try { const { Purchases } = await plugin(); await Purchases.logOut() } catch { /* anónimo: ignora */ }
  _configuredFor = null
}

// ── Productos ──
let _catalog = null   // Map productId → { pkg?, product }
let _catalogAt = 0

async function loadCatalog(force = false) {
  if (!force && _catalog && Date.now() - _catalogAt < 5 * 60_000) return _catalog
  const P = await ensure()
  if (!P) return null
  const map = new Map()
  // 1) Offerings (lo recomendado por RevenueCat): paquetes con su producto.
  try {
    const offerings = await P.getOfferings()
    for (const off of Object.values(offerings?.all || {})) {
      for (const pkg of off.availablePackages || []) {
        const id = pkg?.product?.identifier
        if (id && !map.has(id)) map.set(id, { pkg, product: pkg.product })
      }
    }
  } catch (e) { console.warn('[iap] offerings', e?.message || e) }
  // 2) Lo que falte, directo por ID.
  const p = storePlatform()
  const wantSubs = subscriptionIds(p).filter(id => !map.has(id))
  const wantCons = consumableIds().filter(id => !map.has(id))
  try {
    if (wantCons.length) {
      const { products } = await P.getProducts({ productIdentifiers: wantCons, type: 'NON_SUBSCRIPTION' })
      for (const pr of products || []) map.set(pr.identifier, { product: pr })
    }
  } catch (e) { console.warn('[iap] products', e?.message || e) }
  try {
    if (wantSubs.length) {
      const { products } = await P.getProducts({ productIdentifiers: wantSubs, type: 'SUBSCRIPTION' })
      for (const pr of products || []) map.set(pr.identifier, { product: pr })
    }
  } catch (e) { console.warn('[iap] subs', e?.message || e) }
  _catalog = map
  _catalogAt = Date.now()
  return map
}

/** Precios locales de la tienda por ID. {} en web o si falla. */
export async function getStorePrices(ids) {
  const map = await loadCatalog()
  const out = {}
  if (!map) return out
  for (const id of ids) {
    const it = map.get(id)
    if (it?.product) out[id] = { priceString: it.product.priceString, price: it.product.price, currency: it.product.currencyCode }
  }
  return out
}

/** Compra un producto de la tienda. { ok, cancelled?, error? }. */
export async function buyProduct(productId) {
  const P = await ensure()
  if (!P) return { ok: false, error: iapMode() === 'web' ? 'web' : 'unavailable' }
  const map = await loadCatalog()
  const it = map?.get(productId)
  if (!it) return { ok: false, error: 'not_found' }
  try {
    if (it.pkg) await P.purchasePackage({ aPackage: it.pkg })
    else await P.purchaseStoreProduct({ product: it.product })
    return { ok: true }
  } catch (e) {
    if (e?.userCancelled) return { ok: false, cancelled: true }
    console.warn('[iap] purchase', e?.code, e?.message)
    return { ok: false, error: e?.message || 'purchase_failed' }
  }
}

function entitlementsOf(customerInfo) {
  const act = customerInfo?.entitlements?.active || {}
  return { pro: !!act[ENTITLEMENTS.pro], legend: !!act[ENTITLEMENTS.legend] }
}

/** Entitlements activos según la tienda (sólo informativo: manda el servidor). */
export async function getEntitlements() {
  const P = await ensure()
  if (!P) return { pro: false, legend: false }
  try { const { customerInfo } = await P.getCustomerInfo(); return entitlementsOf(customerInfo) } catch { return { pro: false, legend: false } }
}

/** "Restaurar compras": re-sincroniza con la tienda; el webhook actualiza el plan. */
export async function restorePurchases() {
  const P = await ensure()
  if (!P) return { ok: false, error: 'unavailable' }
  try {
    const { customerInfo } = await P.restorePurchases()
    return { ok: true, entitlements: entitlementsOf(customerInfo) }
  } catch (e) {
    return { ok: false, error: e?.message || 'restore_failed' }
  }
}

/** Producto de suscripción para un plan/período en la plataforma actual. */
export function subscriptionFor(plan, period) {
  const s = SUBSCRIPTIONS.find(x => x.plan === plan && x.period === period)
  if (!s) return null
  return storePlatform() === 'android' ? s.android : s.ios
}

/**
 * Espera a que el servidor refleje la compra (el webhook tarda unos segundos).
 * `check` devuelve true cuando ya está. Reintenta ~cada 2 s hasta `timeoutMs`.
 */
export async function waitForServer(check, timeoutMs = 25_000) {
  const end = Date.now() + timeoutMs
  while (Date.now() < end) {
    try { if (await check()) return true } catch { /* sigue */ }
    await new Promise(r => setTimeout(r, 2000))
  }
  return false
}
