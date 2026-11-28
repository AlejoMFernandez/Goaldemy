/**
 * MODERACIÓN — bloquear, reportar y filtro de insultos (Apple 1.2 / Google UGC).
 *
 * Servidor: supabase/pendientes/2026-11-28-moderacion-chat.sql
 *  - RPCs: block_user, unblock_user, get_blocked_users, report_content,
 *    admin_list_reports, admin_resolve_report, admin_hide_message.
 *  - El filtro de verdad corre en el servidor (trigger BEFORE INSERT): tapa
 *    insultos con **** y rechaza odio/amenazas. Acá sólo avisamos ANTES de
 *    mandar, con la misma lista (MASK_WORDS / REJECT_WORDS ↔ _mod_filter_text).
 *    Si cambiás una lista, cambiá la otra.
 *
 * Degrada con gracia: si el SQL todavía no está aplicado, isModerationAvailable()
 * da false y la UI muestra "Próximamente" en vez de botones que fallan.
 */
import { supabase } from './supabase'

// ─── Filtro de insultos (cliente: sólo aviso) ────────────────────────
// "boludo" NO está a propósito: en el Río de la Plata se usa entre amigos.
export const REJECT_WORDS = [
  'matate', 'suicidate', 'ahorcate', 'tirate de un puente', 'ojala te mueras', 'ojala te muera',
  'te voy a matar', 'te voy a cagar a tiros', 'te voy a buscar', 'se donde vivis',
  'negro de mierda', 'negros de mierda', 'judio de mierda', 'judios de mierda',
  'bolita de mierda', 'paragua de mierda', 'peruca de mierda', 'sidoso', 'sidosa',
  'heil hitler', 'sieg heil',
]
export const MASK_WORDS = [
  'hijo de puta', 'hija de puta', 'hijos de puta', 'hdp', 'la concha de tu madre', 'la concha de tu hermana',
  'concha de tu madre', 'ctm', 'lcdtm', 'conchudo', 'conchuda', 'pelotudo', 'pelotuda', 'pelotudos', 'pelotudas',
  'forro', 'forra', 'forros', 'forras', 'mogolico', 'mogolica', 'mogolicos', 'trolo', 'trola', 'trolos',
  'maricon', 'maricones', 'puto', 'puta', 'putos', 'putas', 'putita', 'chupala', 'chupame la pija', 'chupame',
  'pija', 'verga', 'garcha', 'culiado', 'culiao', 'culeado', 'cornudo', 'cornuda', 'mierda', 'imbecil',
  'imbeciles', 'tarado', 'tarada', 'retrasado', 'retrasada', 'sorete', 'soretes', 'cagon', 'cagona',
]

const LEET = { '4': 'a', '@': 'a', '3': 'e', '1': 'i', '!': 'i', '0': 'o', '5': 's', '$': 's', 'k': 'c' }

/** minúsculas, sin tildes, leet → letras, letras repetidas colapsadas, separadores → 1 espacio. */
export function normalizeForFilter(text) {
  let s = String(text || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '')
  // "!" y "$" cuentan como letra sólo pegados a otra letra ("h!jo"); al final son puntuación ("matate!!").
  s = s.replace(/[!$](?=[a-z])/g, (c) => LEET[c]).replace(/[4@3105k]/g, (c) => LEET[c] || c)
  s = s.replace(/([a-zñ])\1+/g, '$1')
  s = s.replace(/[^a-z0-9ñ]+/g, ' ').trim()
  return ` ${s} `
}
const norm = (w) => normalizeForFilter(w)
const REJECT_N = REJECT_WORDS.map(norm)
const MASK_N = MASK_WORDS.map(norm)

/**
 * ¿Qué va a hacer el servidor con este texto? (aproximado: 'mask' puede dar
 * algún falso positivo porque colapsa letras dobles; la UI sólo usa 'reject'
 * para frenar antes de mandar, y el aviso de "tapamos palabras" sale de lo que
 * devuelve el servidor).
 * @returns {'ok'|'mask'|'reject'}
 */
export function checkText(text) {
  const n = normalizeForFilter(text)
  if (REJECT_N.some((w) => n.includes(w))) return 'reject'
  if (MASK_N.some((w) => n.includes(w))) return 'mask'
  return 'ok'
}

export const REJECT_MESSAGE = 'Ese mensaje no se puede mandar: rompe las reglas de convivencia de FULVO.'
export const BLOCKED_MESSAGE = 'No podés mandarle mensajes a este usuario.'
export const MASKED_NOTICE = 'Tapamos algunas palabras con ****. Buena onda en el chat.'

/** Traduce los errores del trigger del servidor a texto para el usuario. */
export function friendlyChatError(e) {
  const msg = `${e?.message || ''} ${e?.hint || ''}`
  if (msg.includes('mod_blocked')) return BLOCKED_MESSAGE
  if (msg.includes('mod_rejected')) return REJECT_MESSAGE
  return e?.message || 'No se pudo enviar el mensaje'
}

// ─── Disponibilidad (¿está aplicado el SQL?) ─────────────────────────
function isMissingFn(error) {
  if (!error) return false
  const code = String(error.code || '')
  return code === 'PGRST202' || code === '42883' || code === '404' || /could not find the function/i.test(error.message || '')
}

let _available = null       // Promise<boolean>
let _blocked = new Set()
let _blockedLoadedFor = null

async function myId() {
  try { return (await supabase.auth.getSession())?.data?.session?.user?.id || null } catch { return null }
}

/** true si las RPCs de moderación existen. Cachea el resultado (y la lista de bloqueados). */
export function isModerationAvailable() {
  if (_available) return _available
  _available = (async () => {
    const uid = await myId()
    if (!uid) { _available = null; return false }
    const { data, error } = await supabase.rpc('get_blocked_users')
    if (error) {
      if (!isMissingFn(error)) _available = null // error transitorio: reintentar la próxima
      return false
    }
    _blocked = new Set((data || []).map((r) => r.user_id))
    _blockedLoadedFor = uid
    return true
  })()
  return _available
}

/** Ids que bloqueé (Set). Vacío si no hay moderación. */
export async function getBlockedIds() {
  const ok = await isModerationAvailable()
  if (!ok) return new Set()
  const uid = await myId()
  if (uid && uid !== _blockedLoadedFor) { _available = null; return getBlockedIds() }
  return _blocked
}

export function isBlockedSync(userId) { return !!userId && _blocked.has(userId) }

/** Lista para Ajustes → Usuarios bloqueados. { data, unavailable?, error? } */
export async function listBlockedUsers() {
  const { data, error } = await supabase.rpc('get_blocked_users')
  if (error) return { data: [], unavailable: isMissingFn(error), error }
  _blocked = new Set((data || []).map((r) => r.user_id))
  return { data: data || [] }
}

export async function blockUser(userId) {
  const { data, error } = await supabase.rpc('block_user', { p_user_id: userId })
  if (error || !data?.ok) return { ok: false, unavailable: isMissingFn(error), error: data?.error || error?.message }
  _blocked.add(userId)
  return { ok: true }
}

export async function unblockUser(userId) {
  const { data, error } = await supabase.rpc('unblock_user', { p_user_id: userId })
  if (error || !data?.ok) return { ok: false, unavailable: isMissingFn(error), error: data?.error || error?.message }
  _blocked.delete(userId)
  return { ok: true }
}

// ─── Reportes ────────────────────────────────────────────────────────
export const REPORT_REASONS = [
  { key: 'insultos', label: 'Insultos o falta de respeto' },
  { key: 'acoso', label: 'Acoso o amenazas' },
  { key: 'odio', label: 'Discriminación u odio' },
  { key: 'sexual', label: 'Contenido sexual' },
  { key: 'spam', label: 'Spam o estafa' },
  { key: 'trampas', label: 'Trampas en los juegos' },
  { key: 'suplantacion', label: 'Se hace pasar por otra persona' },
  { key: 'otro', label: 'Otro motivo' },
]

/**
 * Reporta un mensaje (source 'dm' | 'global_chat' + messageId) o un usuario
 * (source 'dm' | 'profile' sin messageId). El texto del mensaje lo copia el servidor.
 */
export async function reportContent({ source = 'dm', userId = null, messageId = null, reason, details = '' }) {
  const { data, error } = await supabase.rpc('report_content', {
    p_source: source,
    p_reported_user_id: userId,
    p_message_id: messageId,
    p_reason: reason,
    p_details: String(details || '').slice(0, 500) || null,
  })
  if (error) return { ok: false, unavailable: isMissingFn(error), error: error.message }
  if (!data?.ok) {
    const map = { rate_limited: 'Mandaste muchos reportes hoy. Probá mañana.', not_found: 'Ese mensaje ya no existe.' }
    return { ok: false, error: map[data?.error] || 'No pudimos mandar el reporte.' }
  }
  return { ok: true, duplicate: !!data.duplicate }
}

// ─── Admin ───────────────────────────────────────────────────────────
export async function adminListReports(status = 'open') {
  const { data, error } = await supabase.rpc('admin_list_reports', { p_status: status, p_limit: 200 })
  if (error) return { data: [], unavailable: isMissingFn(error), error }
  return { data: data || [] }
}

export async function adminResolveReport(id, status, note = '') {
  const { data, error } = await supabase.rpc('admin_resolve_report', { p_report_id: id, p_status: status, p_note: note || null })
  return { ok: !error && !!data?.ok, error: error?.message }
}

export async function adminHideMessage(source, messageId, hidden = true) {
  const { data, error } = await supabase.rpc('admin_hide_message', { p_source: source, p_message_id: messageId, p_hidden: hidden })
  return { ok: !error && !!data?.ok, error: error?.message }
}

/** Para tests/logout: olvida el cache. */
export function resetModerationCache() { _available = null; _blocked = new Set(); _blockedLoadedFor = null }
