/**
 * LOGIN SOCIAL (Google + Apple) — web y app nativa.
 *
 * Web / PWA:
 *   · Google → OAuth de Supabase de siempre (continueWithGoogle en auth.js).
 *   · Apple  → OAuth de Supabase con provider 'apple' (redirige a Apple).
 *
 * App nativa (Capacitor) — el OAuth por redirect no sirve (el origin del
 * webview es https://localhost), así que se usa el login del sistema:
 *   · Plugin @capgo/capacitor-social-login (se importa sólo en nativo).
 *   · Devuelve un ID token (JWT) que se canjea con
 *     supabase.auth.signInWithIdToken({ provider, token, nonce }).
 *   · Nonce: generamos uno crudo, al proveedor le pasamos el SHA-256 en hex y
 *     a Supabase el crudo (Supabase lo hashea y compara con el del token).
 *
 * Qué botón se muestra (socialProviders()):
 *   · Web:     Google siempre; Apple si hay VITE_APPLE_CLIENT_ID.
 *   · Android: Google si hay VITE_GOOGLE_WEB_CLIENT_ID. Apple no (en Android
 *              necesita un servidor de callback; Google no lo exige).
 *   · iOS:     Apple si hay VITE_APPLE_CLIENT_ID. Google sólo si hay
 *              VITE_GOOGLE_IOS_CLIENT_ID **y** Apple está disponible (regla
 *              4.8 de Apple: si ofrecés Google en iOS, tenés que ofrecer Apple).
 * Sin config → el botón no aparece (nada roto, queda email + contraseña).
 */
import { supabase } from './supabase'
import { isNative, platform } from './native'

const env = (k) => String(import.meta.env?.[k] || '').trim()
const GOOGLE_WEB_CLIENT_ID = env('VITE_GOOGLE_WEB_CLIENT_ID')
const GOOGLE_IOS_CLIENT_ID = env('VITE_GOOGLE_IOS_CLIENT_ID')
const APPLE_CLIENT_ID = env('VITE_APPLE_CLIENT_ID')

/** ¿Qué botones de login social mostrar en esta plataforma? */
export function socialProviders() {
  if (!isNative()) return { google: true, apple: !!APPLE_CLIENT_ID }
  const p = platform()
  if (p === 'ios') {
    const apple = !!APPLE_CLIENT_ID
    return { apple, google: apple && !!GOOGLE_IOS_CLIENT_ID && !!GOOGLE_WEB_CLIENT_ID }
  }
  if (p === 'android') return { google: !!GOOGLE_WEB_CLIENT_ID, apple: false }
  return { google: false, apple: false }
}

// ── Nonce ──
function randomNonce(len = 32) {
  const bytes = new Uint8Array(len)
  crypto.getRandomValues(bytes)
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('')
}
async function sha256Hex(text) {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))
  return Array.from(new Uint8Array(buf), (b) => b.toString(16).padStart(2, '0')).join('')
}

// ── Plugin nativo (lazy, una sola inicialización) ──
let _plugin = null
async function nativePlugin() {
  if (_plugin) return _plugin
  const { SocialLogin } = await import('@capgo/capacitor-social-login')
  const cfg = {}
  if (GOOGLE_WEB_CLIENT_ID) {
    cfg.google = { webClientId: GOOGLE_WEB_CLIENT_ID, mode: 'online' }
    if (GOOGLE_IOS_CLIENT_ID) {
      cfg.google.iOSClientId = GOOGLE_IOS_CLIENT_ID
      cfg.google.iOSServerClientId = GOOGLE_WEB_CLIENT_ID
    }
  }
  if (APPLE_CLIENT_ID && platform() === 'ios') cfg.apple = { clientId: APPLE_CLIENT_ID }
  await SocialLogin.initialize(cfg)
  _plugin = SocialLogin
  return _plugin
}

/** El usuario cerró la hoja de Google/Apple: no es un error para mostrar. */
function isCancel(e) {
  const m = String(e?.message || e?.code || e || '').toLowerCase()
  return /cancel|1001|user_cancel|dismiss|aborted/.test(m)
}

/**
 * Login nativo con Google o Apple → sesión de Supabase.
 * @returns {Promise<{ ok: boolean, cancelled?: boolean, error?: string, user?: object }>}
 */
export async function nativeSocialLogin(provider) {
  try {
    const SocialLogin = await nativePlugin()
    const rawNonce = randomNonce()
    const hashed = await sha256Hex(rawNonce)
    const options = provider === 'apple'
      ? { scopes: ['email', 'name'], nonce: hashed }
      : { nonce: hashed }
    const res = await SocialLogin.login({ provider, options })
    const token = res?.result?.idToken
    if (!token) return { ok: false, error: 'No recibimos la credencial. Probá de nuevo.' }

    const { data, error } = await supabase.auth.signInWithIdToken({ provider, token, nonce: rawNonce })
    if (error) throw error

    // Apple: guardar el token en el servidor para poder revocarlo si borra la cuenta.
    // El código viene en authorizationCode (useProperTokenExchange) o, en modo
    // legacy del plugin, en accessToken.token. No bloquea el login.
    if (provider === 'apple') {
      const code = res?.result?.authorizationCode || res?.result?.accessToken?.token || ''
      import('./apple-token').then(({ saveAppleToken, audOf }) =>
        saveAppleToken({ authorizationCode: code, clientId: audOf(token) })).catch(() => {})
    }

    // Apple sólo manda el nombre la PRIMERA vez: lo guardamos en la metadata.
    const given = res?.result?.profile?.givenName
    const family = res?.result?.profile?.familyName
    const fullName = [given, family].filter(Boolean).join(' ').trim()
    if (provider === 'apple' && fullName && !data?.user?.user_metadata?.full_name) {
      try { await supabase.auth.updateUser({ data: { full_name: fullName, name: fullName } }) } catch { /* no es grave */ }
    }
    return { ok: true, user: data?.user || null }
  } catch (e) {
    if (isCancel(e)) return { ok: false, cancelled: true }
    console.warn('[social-auth]', provider, e)
    return { ok: false, error: provider === 'apple' ? 'No se pudo continuar con Apple.' : 'No se pudo continuar con Google.' }
  }
}

/** Apple en web: OAuth de Supabase (redirige a appleid.apple.com). */
export async function continueWithAppleWeb(redirectPath = '/profile') {
  const { data, error } = await supabase.auth.signInWithOAuth({
    provider: 'apple',
    options: { redirectTo: `${window.location.origin}${redirectPath}` },
  })
  if (error) throw new Error('No se pudo continuar con Apple.')
  return data
}
