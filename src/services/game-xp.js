/**
 * SERVICIO DE XP PARA JUEGOS
 * 
 * Maneja el otorgamiento de XP por respuestas correctas en los juegos.
 * Este servicio actúa como capa intermedia entre los juegos y el sistema de XP base.
 * 
 * FLUJO:
 * 1. El jugador responde correctamente en un juego
 * 2. El juego llama a awardXpForCorrect()
 * 3. Se otorga XP usando el RPC award_xp (seguro, server-side)
 * 4. Se actualiza la racha de inicio de sesión diario
 *
 * CACHE DE GAME IDs:
 * - Los slugs de juegos (ej: 'guess-player') se convierten a UUIDs
 * - Se cachean en memoria para evitar consultas repetitivas a la BD
 * - Map<slug, uuid> persiste durante la sesión del navegador
 *
 * NOTA: first_correct y ten_correct quedaron `active = false`
 * (supabase/achievements-curation-2.sql) y ya no se evalúan acá.
 */
import { awardXp, detectAndToastLevelUp } from './xp'
import { supabase } from './supabase'
import { updateDailyLoginStreak } from './daily-streak'

// Cache en memoria para evitar consultas repetitivas de game_id por slug
const gameIdCache = new Map()

/**
 * Obtiene el UUID de un juego a partir de su slug (ej: 'guess-player')
 * Usa cache para evitar consultas repetitivas
 */
async function getGameIdBySlug(slug) {
  if (gameIdCache.has(slug)) return gameIdCache.get(slug)
  const { data, error } = await supabase.from('games').select('id').eq('slug', slug).maybeSingle()
  const id = error ? null : data?.id ?? null
  if (id) gameIdCache.set(slug, id)
  return id
}

/**
 * Otorga XP por una respuesta correcta y verifica logros automáticos
 * @param {Object} opts
 * @param {string} opts.gameCode - Código corto del juego (ej: 'guess-player', 'nationality')
 * @param {number} [opts.amount=10] - XP base por respuesta correcta (puede variar según juego)
 * @param {number} [opts.attemptIndex=0] - Índice del intento (base 0, no usado actualmente)
 * @param {number} [opts.corrects=1] - Total de respuestas correctas en esta sesión
 * @param {number} [opts.streak=0] - Racha actual (opcional, para metadata)
 * @param {string} [opts.difficulty='normal'] - Dificultad seleccionada (easy, normal, hard)
 */
export async function awardXpForCorrect({ gameCode, amount = 10, attemptIndex = 0, corrects = 1, streak = 0, difficulty = 'normal' }) {
  try {
    // Convertir slug del juego a UUID y otorgar XP de forma segura via RPC
    const gameId = await getGameIdBySlug(gameCode)
    await awardXp({ amount, reason: 'correct_answer', gameId, sessionId: null, meta: { game: gameCode, corrects, streak, difficulty } })
  } catch {}
  
  try {
    // Actualizar racha de inicio de sesión diario (solo la primera vez del día)
    await updateDailyLoginStreak()
    // first_correct y ten_correct quedaron `active = false` (saturaban la
    // primera partida de cuentas nuevas): ya no se evalúan acá.
  } catch {}
}

/**
 * XP de una partida terminada.
 *
 * Con `sessionId` (cliente nuevo, S1): NO cobra en el momento. Deja la XP
 * pendiente y completeChallengeSession() (game-modes.js) la cobra con
 * claim_session_xp DESPUÉS de cerrar la partida: el servidor sólo acredita
 * contra una partida propia, terminada y que no cobró antes, con el tope del
 * juego (supabase/pendientes/2026-12-01-s1-01-xp-por-partida.sql).
 * Sin `sessionId` (invitado o juego sin fila en la base): ruta vieja.
 */
export async function awardXpBatch({ gameCode, totalXp, corrects = 0, sessionId = null }) {
  if (totalXp <= 0) return
  if (sessionId) {
    _pendingSessionXp.set(sessionId, { gameCode, baseAmount: totalXp, corrects })
    // Red de seguridad: si el juego nunca cierra la partida, se cobra igual.
    clearTimeout(_pendingTimers.get(sessionId))
    _pendingTimers.set(sessionId, setTimeout(() => { flushSessionXp(sessionId).catch(() => {}) }, 20000))
  } else {
    try {
      const gameId = await getGameIdBySlug(gameCode)
      await awardXp({ amount: totalXp, reason: 'correct_answer', gameId, sessionId: null, meta: { game: gameCode, corrects, batch: true } })
    } catch {}
  }
  try { await updateDailyLoginStreak() } catch {}
  // first_correct y ten_correct quedaron `active = false`: ya no se evalúan acá.
}

// XP de partidas esperando el cierre (sessionId → { gameCode, baseAmount, corrects })
const _pendingSessionXp = new Map()
const _pendingTimers = new Map()

function isMissingRpc(error) {
  const msg = `${error?.message || ''} ${error?.details || ''}`
  return error?.code === 'PGRST202' || error?.code === '42883' || /could not find the function|does not exist/i.test(msg)
}

/**
 * Cobra la XP pendiente de una partida (si hay). La llama completeChallengeSession
 * después de cerrar la partida. Degrada con gracia:
 *  · sin el SQL de S1 (no existe claim_session_xp) → ruta vieja (award_xp / award_game_xp);
 *  · si la partida no quedó cerrada (falló el UPDATE) → ruta vieja, que con S1
 *    acepta la partida abierta con las mismas reglas.
 * @returns {Promise<number|null>} XP acreditada (null si no había nada pendiente)
 */
export async function flushSessionXp(sessionId) {
  const pending = sessionId ? _pendingSessionXp.get(sessionId) : null
  if (!pending) return null
  _pendingSessionXp.delete(sessionId)
  clearTimeout(_pendingTimers.get(sessionId))
  _pendingTimers.delete(sessionId)
  const { gameCode, baseAmount, corrects } = pending
  const meta = { game: gameCode, corrects, batch: true }
  try {
    const { data, error } = await supabase.rpc('claim_session_xp', {
      p_session_id: sessionId,
      p_base_amount: Math.max(0, Math.round(Number(baseAmount) || 0)),
      p_meta: meta,
    })
    const legacy = error ? isMissingRpc(error) : data?.error === 'not_ended'
    if (!legacy) {
      try { await detectAndToastLevelUp() } catch {}
      return error ? 0 : Number(data?.xp) || 0
    }
  } catch {}
  try {
    const gameId = await getGameIdBySlug(gameCode)
    const { data } = await awardXp({ amount: baseAmount, reason: 'correct_answer', gameId, sessionId, meta: { ...meta, session_id: sessionId } })
    return Number(data?.amount ?? data?.xp) || 0
  } catch {
    return 0
  }
}
