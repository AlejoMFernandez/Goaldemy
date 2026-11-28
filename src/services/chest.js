/**
 * COFRE CON PROBABILIDADES VISIBLES.
 *
 * Precio: 100 Balones o 2.500 Fichas. Rareza: Común 60 % · Rara 28 % · Épica 10 %
 * · Legendaria 2 %. Garantía: legendaria asegurada a los 30 cofres sin legendaria.
 * Duplicado → Fichas.
 *
 * El sorteo, el cobro y la entrega son 100 % del servidor (RPC open_chest):
 *   supabase/pendientes/2026-11-28-cofre.sql
 * El cliente sólo muestra el resultado que devuelve la RPC.
 *
 * Se activa con VITE_CHEST_ENABLED=1. Sin flag o sin SQL, la tarjeta de la tienda
 * muestra "Próximamente" y no llama a nada.
 */
import { supabase } from './supabase'
import { getAuthUser } from './auth'

export const CHEST_ENABLED = import.meta.env.VITE_CHEST_ENABLED === '1'

/** Valores por defecto (mismos que chest_config); el servidor manda. */
export const CHEST_DEFAULTS = {
  active: true,
  price: { balones: 100, fichas: 2500 },
  odds: { common: 60, rare: 28, epic: 10, legendary: 2 },
  duplicate_fichas: { common: 150, rare: 400, epic: 1000, legendary: 2500 },
  pity_at: 30,
  since_legendary: 0,
  pool: {},
}

function isMissing(error) {
  return error?.code === 'PGRST202' || error?.code === '42883' || /could not find the function|does not exist/i.test(error?.message || '')
}

/** { available, ...config } */
export async function getChestInfo() {
  if (!CHEST_ENABLED || !getAuthUser()?.id) return { available: false, ...CHEST_DEFAULTS }
  const { data, error } = await supabase.rpc('get_chest_info')
  if (error) {
    if (!isMissing(error)) console.warn('[cofre] get_chest_info:', error.message)
    return { available: false, ...CHEST_DEFAULTS }
  }
  if (!data?.active) return { available: false, ...CHEST_DEFAULTS }
  const odds = Object.fromEntries(Object.entries(data.odds || {}).map(([k, v]) => [k, Number(v)]))
  return { available: true, ...CHEST_DEFAULTS, ...data, odds: { ...CHEST_DEFAULTS.odds, ...odds } }
}

/** Abre un cofre. currency: 'fichas' | 'balones'. */
export async function openChest(currency) {
  if (!CHEST_ENABLED) return { ok: false, error: 'unavailable' }
  const { data, error } = await supabase.rpc('open_chest', { p_currency: currency })
  if (error) return { ok: false, error: isMissing(error) ? 'unavailable' : (error.message || 'error') }
  return data || { ok: false, error: 'error' }
}

export const CHEST_ERRORS = {
  auth: 'Iniciá sesión para abrir cofres',
  unavailable: 'Los cofres todavía no están activos. Ya llegan.',
  inactive: 'Los cofres están en pausa por ahora.',
  bad_currency: 'Moneda inválida',
  insufficient: 'No te alcanza el saldo',
}
