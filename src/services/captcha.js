// CAPTCHA (Cloudflare Turnstile) para registro, login, recuperar contraseña y
// reenviar verificación. Supabase lo valida del lado del servidor cuando está
// activado en Authentication → Attack Protection; mientras no lo esté, el token
// viaja igual y se ignora (no rompe nada).
//
// La site key es PÚBLICA (va en el HTML de cualquier página con el widget).
// La secret key vive sólo en Supabase.
export const TURNSTILE_SITE_KEY =
  import.meta.env.VITE_TURNSTILE_SITE_KEY || '0x4AAAAAAGc7TjA5EwLL8OWh'

const SCRIPT_URL = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit'
let loading = null

/** Carga el script de Turnstile una sola vez. Resuelve con window.turnstile o null. */
export function loadTurnstile() {
  if (typeof window === 'undefined') return Promise.resolve(null)
  if (window.turnstile) return Promise.resolve(window.turnstile)
  if (loading) return loading
  loading = new Promise((resolve) => {
    const s = document.createElement('script')
    s.src = SCRIPT_URL
    s.async = true
    s.defer = true
    s.onload = () => resolve(window.turnstile || null)
    s.onerror = () => { loading = null; resolve(null) }
    document.head.appendChild(s)
  })
  return loading
}

/** Opciones extra para supabase.auth.* con el token (o nada si no hay). */
export function captchaOptions(token) {
  return token ? { captchaToken: token } : {}
}
