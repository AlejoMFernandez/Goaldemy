/**
 * SERVICIO — TIENDA + BILLETERA
 *
 * Doble moneda: Fichas (blanda, grindeable) y Balón de Oro (dura, plata real).
 * Envuelve las RPCs de supabase/mejoras11-currency-shop.sql.
 */
import { supabase } from './supabase'
import { getAuthUser } from './auth'

/** Saldo del usuario: { fichas, balones }. */
export async function getWallet() {
  const { id } = getAuthUser() || {}
  if (!id) return { fichas: 0, balones: 0 }
  const { data, error } = await supabase.rpc('get_wallet')
  if (error) {
    console.warn('[shop] get_wallet:', error.message)
    return { fichas: 0, balones: 0 }
  }
  return data || { fichas: 0, balones: 0 }
}

/** Catálogo de la tienda con flag owned. */
export async function getShop() {
  const { id } = getAuthUser() || {}
  if (!id) return []
  const { data, error } = await supabase.rpc('get_shop')
  if (error) {
    console.warn('[shop] get_shop:', error.message)
    return []
  }
  return Array.isArray(data) ? data : []
}

/** Compra un ítem con la moneda elegida. Devuelve { ok, error?, ... }. */
export async function purchaseItem(itemId, currency) {
  const { data, error } = await supabase.rpc('purchase_shop_item', { p_item_id: itemId, p_currency: currency })
  if (error) return { ok: false, error: error.message }
  return data || { ok: false }
}

/** Etiquetas legibles de error de compra. */
export const PURCHASE_ERRORS = {
  auth: 'Iniciá sesión para comprar',
  bad_currency: 'Moneda inválida',
  not_found: 'El ítem ya no está disponible',
  already_owned: 'Ya tenés este cosmético',
  currency_not_accepted: 'Ese ítem no se compra con esa moneda',
  insufficient: 'No te alcanza el saldo',
  unavailable: 'Todavía no está disponible',
}

// ════════════════════════════════════════════════════════════════════
//  MONETIZACIÓN (supabase/pendientes/2026-11-28-monetizacion.sql)
//  Si el SQL todavía no está aplicado, las RPC no existen: devolvemos null
//  y la UI se oculta / muestra "Próximamente". Una RPC que falta se recuerda
//  por sesión para no repetir el pedido.
// ════════════════════════════════════════════════════════════════════
const _missingRpc = new Set()

async function optionalRpc(name, args) {
  if (_missingRpc.has(name)) return null
  const { id } = getAuthUser() || {}
  if (!id) return null
  const { data, error } = await supabase.rpc(name, args)
  if (error) {
    // PGRST202 / 42883 = la función no existe (SQL sin aplicar)
    if (error.code === 'PGRST202' || error.code === '42883' || /could not find|does not exist/i.test(error.message || '')) {
      _missingRpc.add(name)
    } else {
      console.warn(`[shop] ${name}:`, error.message)
    }
    return null
  }
  return data ?? null
}

/** Pieza del día con 35 % off (precio calculado en el servidor) o null. */
export function getDailyOffer() {
  return optionalRpc('get_daily_offer')
}

/** Compra la oferta del día. El servidor recalcula la pieza y el precio. */
export async function purchaseDailyOffer(currency) {
  const res = await optionalRpc('purchase_daily_offer', { p_currency: currency })
  return res || { ok: false, error: 'unavailable' }
}

/** Pack de inicio: { available, purchased, ends_at, product_id } o null. */
export function getStarterPack() {
  return optionalRpc('get_starter_pack')
}

/**
 * Intentos extra del día: { cap, used, left, free_left, plan, kind, price, pending, by_game } o null.
 * Con gameId, además el tipo/precio que corresponde para ese juego (lo decide el servidor).
 */
export function getExtraAttempts(gameId = null) {
  return optionalRpc('get_extra_attempts', { p_game_id: gameId })
}

/** Compra un intento extra / revancha. { ok, kind, source, spent, balones, left } | { ok:false, error }. */
export async function buyExtraAttempt(gameId, kind = null) {
  const res = await optionalRpc('buy_extra_attempt', { p_game_id: gameId, p_kind: kind })
  return res || { ok: false, error: 'unavailable' }
}

export const EXTRA_ATTEMPT_ERRORS = {
  auth: 'Iniciá sesión para jugar de nuevo',
  daily_cap: 'Ya usaste los 3 intentos extra de hoy',
  unused_attempt: 'Ya tenés un intento disponible: jugalo',
  already_won: 'Ya ganaste este desafío hoy',
  insufficient: 'No te alcanzan los Balones',
  price_changed: 'El precio cambió, revisalo',
  not_found: 'Este juego no admite intentos extra',
  unavailable: 'Los intentos extra llegan muy pronto',
}

/** Recordatorio para premium.js: intentos extra de hoy por juego (game_id → n). */
export async function extraAttemptsByGame() {
  const d = await getExtraAttempts(null)
  return d?.by_game || {}
}
