/**
 * LIGA SEMANAL POR DIVISIONES (estilo ligas de Duolingo).
 *
 * 6 divisiones: Potrero → Barrio → Ascenso → Primera → Copa → Gloria.
 * Grupos de hasta 30 de la misma división, armados con la primera partida de la
 * semana (lunes 00:00 hora Argentina). Puntos = XP de la semana.
 * Al cierre (servidor, pg_cron): top 5 suben, últimos 5 bajan, Fichas por puesto
 * y un título exclusivo para el 1.°.
 *
 * SQL: supabase/pendientes/2026-11-28-liga-semanal.sql
 * Todo el armado, los puntos y los premios son del servidor: acá sólo se lee.
 *
 * Se activa con VITE_LEAGUE_ENABLED=1 (así no tiramos un 404 en consola mientras
 * el SQL no esté aplicado). Si la RPC igual no existe, devuelve { available: false }.
 */
import { supabase } from './supabase'
import { getAuthUser } from './auth'
import { appDayStart, appToday } from './app-date'

export const LEAGUE_ENABLED = import.meta.env.VITE_LEAGUE_ENABLED === '1'

/**
 * Divisiones (espejo de league_divisions). Paleta pensada al lado de los rangos V4:
 * metal del aro + fondo oscuro + emblema propio (DivisionCrest.vue).
 */
export const DIVISIONS = [
  { tier: 1, key: 'potrero', name: 'Potrero', c: '#fb923c', light: '#fed7aa', dark: '#9a3412', bg: '#2a1206', blurb: 'Donde empieza todo: tierra, arcos de piedra y ganas.' },
  { tier: 2, key: 'barrio',  name: 'Barrio',  c: '#cbd5e1', light: '#f8fafc', dark: '#475569', bg: '#111827', blurb: 'El picado de la cuadra. Acá ya te conocen.' },
  { tier: 3, key: 'ascenso', name: 'Ascenso', c: '#34d399', light: '#a7f3d0', dark: '#047857', bg: '#052e24', blurb: 'Cancha chica, partido grande. Cada fecha pesa.' },
  { tier: 4, key: 'primera', name: 'Primera', c: '#38bdf8', light: '#bae6fd', dark: '#0369a1', bg: '#071a33', blurb: 'Estadio lleno y la camiseta pesa.' },
  { tier: 5, key: 'copa',    name: 'Copa',    c: '#e879f9', light: '#f5d0fe', dark: '#86198f', bg: '#24072e', blurb: 'Noches de copa: sólo los mejores de cada semana.' },
  { tier: 6, key: 'gloria',  name: 'Gloria',  c: '#fbbf24', light: '#fef3c7', dark: '#b45309', bg: '#2a1a03', blurb: 'La cima. Sostenerse acá es otra liga.' },
]

export function divisionOf(tierOrKey) {
  return DIVISIONS.find(d => d.tier === Number(tierOrKey) || d.key === tierOrKey) || DIVISIONS[0]
}

/** Lunes 00:00 hora Argentina de la semana que viene (cierre de la semana en curso). */
export function nextWeekStart(now = new Date()) {
  const [y, m, d] = appToday().split('-').map(Number)
  const dow = (new Date(Date.UTC(y, m - 1, d)).getUTCDay() + 6) % 7 // lunes = 0
  const today0 = appDayStart(now)
  // Caemos a la 01:00 del lunes y normalizamos al inicio de ese día.
  return appDayStart(new Date(today0.getTime() + (7 - dow) * 86400000 + 3600000))
}

function isMissing(error) {
  return error?.code === 'PGRST202' || error?.code === '42883' || /could not find the function|does not exist/i.test(error?.message || '')
}

/**
 * Zona de cada puesto: 'up' (sube), 'down' (baja) o '' (se queda).
 * Misma regla que close_league_week(): Gloria no sube, Potrero no baja, y en
 * grupos chicos nadie está en las dos zonas a la vez.
 */
export function zoneFor(rank, size, division) {
  const promote = division?.promote ?? 5
  const demote = division?.demote ?? 5
  const tier = Number(division?.tier) || 1
  if (tier < 6 && rank <= promote) return 'up'
  if (tier > 1 && rank > Math.max(size - demote, promote)) return 'down'
  return ''
}

export function prizeForRank(rank, division) {
  const top = division?.prize_top || []
  if (rank >= 1 && rank <= top.length) return Number(top[rank - 1]) || 0
  return Number(division?.prize_rest) || 0
}

/**
 * Mi liga de esta semana.
 * { available, joined, weekStart, endsAt, division, divisions, members[], me, lastResult }
 */
export async function getMyLeague() {
  if (!LEAGUE_ENABLED || !getAuthUser()?.id) return { available: false }
  const { data, error } = await supabase.rpc('get_my_league')
  if (error) {
    if (!isMissing(error)) console.warn('[liga] get_my_league:', error.message)
    return { available: false, error: isMissing(error) ? 'unavailable' : 'error' }
  }
  if (!data?.ok) return { available: false, error: data?.error || 'error' }
  const div = data.division || {}
  const members = (data.members || []).map(m => ({ ...m, rank: Number(m.rank), xp: Number(m.xp) || 0 }))
  return {
    available: true,
    joined: !!data.joined,
    weekStart: data.week_start,
    endsAt: data.ends_at ? new Date(data.ends_at) : nextWeekStart(),
    division: { ...divisionOf(div.tier), ...div },
    divisions: data.divisions || DIVISIONS,
    members,
    me: members.find(m => m.is_me) || null,
    lastResult: data.last_result || null,
  }
}

/** Entrar a mi grupo (el servidor ya lo hace solo con la primera XP de la semana). */
export async function joinWeekLeague() {
  if (!LEAGUE_ENABLED) return { ok: false, error: 'unavailable' }
  const { data, error } = await supabase.rpc('join_week_league')
  if (error) return { ok: false, error: isMissing(error) ? 'unavailable' : error.message }
  return data || { ok: false }
}

export async function markLeagueResultSeen(weekStart) {
  if (!LEAGUE_ENABLED || !weekStart) return
  try { await supabase.rpc('mark_league_result_seen', { p_week: weekStart }) } catch { /* no pasa nada: se vuelve a mostrar */ }
}
