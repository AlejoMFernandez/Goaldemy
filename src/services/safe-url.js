/**
 * URLs que vienen de usuarios (perfil, reportes): nunca van crudas a un :href.
 *
 * safeUrl(raw, { hosts })  → la URL normalizada si es https:// (y, si se pasa
 *                            `hosts`, de uno de esos dominios o subdominios), o null.
 * safeSocialUrl(type, raw) → igual, con los dominios esperados de cada red.
 * normalizeSocialInput(type, raw) → para validar al guardar el perfil:
 *                            { ok, value, error }. Acepta "instagram.com/vos"
 *                            (le agrega https://) y '' (borra el link).
 *
 * Vue 3 NO sanea los href: un `javascript:` guardado en el perfil se ejecuta al
 * tocar el ícono. La base también lo filtra (trigger de
 * supabase/pendientes/2026-12-01-perfil-links-seguros.sql).
 */

export const MAX_URL_LENGTH = 300

export const SOCIAL_HOSTS = {
  instagram: ['instagram.com'],
  x: ['x.com', 'twitter.com'],
  linkedin: ['linkedin.com'],
  github: ['github.com'],
}

// Columna del perfil → red
export const SOCIAL_FIELDS = {
  instagram_url: 'instagram',
  x_url: 'x',
  linkedin_url: 'linkedin',
  github_url: 'github',
}

const LABELS = { instagram: 'Instagram', x: 'X', linkedin: 'LinkedIn', github: 'GitHub' }

function hostAllowed(host, hosts) {
  if (!hosts || !hosts.length) return true
  const h = String(host || '').toLowerCase()
  return hosts.some((d) => h === d || h.endsWith('.' + d))
}

export function safeUrl(raw, { hosts, maxLength = MAX_URL_LENGTH } = {}) {
  if (typeof raw !== 'string') return null
  const s = raw.trim()
  if (!s || s.length > maxLength) return null
  // Sólo https:// explícito (descarta javascript:, data:, //host, http:, etc.).
  if (!/^https:\/\//i.test(s)) return null
  // Sin espacios ni caracteres de control.
  if (/[\s\u0000-\u001f\u007f]/.test(s)) return null
  let u
  try { u = new URL(s) } catch { return null }
  if (u.protocol !== 'https:') return null
  if (u.username || u.password) return null
  if (!hostAllowed(u.hostname, hosts)) return null
  return u.href
}

export function safeSocialUrl(type, raw) {
  const hosts = SOCIAL_HOSTS[type]
  if (!hosts) return null
  return safeUrl(raw, { hosts })
}

export function normalizeSocialInput(type, raw) {
  const s = String(raw ?? '').trim()
  if (!s) return { ok: true, value: '' }
  const label = LABELS[type] || 'El link'
  if (s.length > MAX_URL_LENGTH) return { ok: false, value: s, error: `${label}: el link es demasiado largo.` }
  let candidate = s
  // "instagram.com/vos" o "www.github.com/vos" → https://…
  if (!/^[a-z][a-z0-9+.-]*:/i.test(candidate) && !candidate.startsWith('//')) candidate = 'https://' + candidate
  // http:// de la red esperada → https:// (las cuatro redes sirven https).
  candidate = candidate.replace(/^http:\/\//i, 'https://')
  const value = safeSocialUrl(type, candidate)
  if (!value) {
    const ex = SOCIAL_HOSTS[type]?.[0] || 'sitio.com'
    return { ok: false, value: s, error: `${label}: poné un link https://${ex}/… válido.` }
  }
  return { ok: true, value }
}
