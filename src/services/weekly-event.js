/**
 * EVENTO SEMANAL — un tema por semana ("Semana de arqueros", "Clásicos"…).
 *
 * Ciertos juegos dan puntos de evento extra; el evento tiene su ranking y premios
 * por hitos (el último trae un cosmético exclusivo). Puntos, ranking y premios se
 * calculan y entregan en el servidor:
 *   supabase/pendientes/2026-11-28-eventos-semanales.sql
 *   get_active_event() → null si no hay evento · claim_event_milestone(id, índice)
 *
 * Se activa con VITE_EVENTS_ENABLED=1. Sin flag, sin SQL o sin evento activo,
 * getActiveEvent() devuelve null y la UI no muestra nada.
 */
import { supabase } from './supabase'
import { getAuthUser } from './auth'

export const EVENTS_ENABLED = import.meta.env.VITE_EVENTS_ENABLED === '1'

/** Colores por tema (weekly_events.theme). */
export const EVENT_THEMES = {
  emerald: { c: '#34d399', light: '#a7f3d0', dark: '#065f46', bg: '#03251c' },
  sky:     { c: '#38bdf8', light: '#bae6fd', dark: '#075985', bg: '#061a2e' },
  rose:    { c: '#fb7185', light: '#fecdd3', dark: '#9f1239', bg: '#2a0711' },
  violet:  { c: '#a78bfa', light: '#ddd6fe', dark: '#5b21b6', bg: '#160b33' },
  amber:   { c: '#fbbf24', light: '#fef3c7', dark: '#92400e', bg: '#281803' },
}
export function eventTheme(key) { return EVENT_THEMES[key] || EVENT_THEMES.emerald }

function isMissing(error) {
  return error?.code === 'PGRST202' || error?.code === '42883' || /could not find the function|does not exist/i.test(error?.message || '')
}

// Caché corto: el banner del inicio y la página lo piden casi a la vez.
let _cache = null
let _cacheAt = 0
let _inflight = null
let _missing = false
const TTL = 60_000

function normalize(e) {
  if (!e || !e.id) return null
  const milestones = (Array.isArray(e.milestones) ? e.milestones : []).map((m, i) => ({
    index: i, points: Number(m.points) || 0, fichas: Number(m.fichas) || 0, cosmetic: m.cosmetic || null,
  }))
  const claimed = new Set((e.claimed || []).map(Number))
  const points = Number(e.my_points) || 0
  return {
    ...e,
    startsAt: new Date(e.starts_at),
    endsAt: new Date(e.ends_at),
    points,
    rank: e.my_rank != null ? Number(e.my_rank) : null,
    participants: Number(e.participants) || 0,
    bonus: Number(e.bonus_weight) || 1,
    base: Number(e.base_weight) || 0,
    games: e.game_slugs || [],
    milestones: milestones.map(m => ({ ...m, claimed: claimed.has(m.index), reached: points >= m.points })),
    board: (e.board || []).map(r => ({ ...r, rank: Number(r.rank), points: Number(r.points) || 0 })),
    theme: eventTheme(e.theme),
    themeKey: e.theme,
  }
}

/** Evento activo ahora (o null). */
export async function getActiveEvent({ force = false } = {}) {
  if (!EVENTS_ENABLED || _missing || !getAuthUser()?.id) return null
  if (!force && _cache !== null && Date.now() - _cacheAt < TTL) return _cache
  if (_inflight) return _inflight
  _inflight = (async () => {
    try {
      const { data, error } = await supabase.rpc('get_active_event')
      if (error) {
        if (isMissing(error)) _missing = true
        else console.warn('[evento] get_active_event:', error.message)
        return null
      }
      _cache = normalize(data)
      _cacheAt = Date.now()
      return _cache
    } finally { _inflight = null }
  })()
  return _inflight
}

export async function claimEventMilestone(eventId, index) {
  const { data, error } = await supabase.rpc('claim_event_milestone', { p_event_id: eventId, p_index: index })
  if (error) return { ok: false, error: isMissing(error) ? 'unavailable' : error.message }
  _cacheAt = 0
  return data || { ok: false }
}

export const EVENT_CLAIM_ERRORS = {
  unavailable: 'Los premios del evento todavía no están activos.',
  already_claimed: 'Ya cobraste este premio.',
  not_enough: 'Todavía no llegaste a este hito.',
  closed: 'El evento ya cerró.',
  not_found: 'Este evento ya no está.',
  bad_milestone: 'Ese premio no existe.',
}
