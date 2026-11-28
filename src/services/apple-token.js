/**
 * Sign in with Apple → guarda el refresh token en el servidor (cifrado) para
 * poder REVOCARLO cuando el usuario borre la cuenta (Apple lo exige).
 * Edge Function: supabase/functions/apple-token. Nunca bloquea el login: si la
 * función no está deployada o faltan los secrets, no pasa nada.
 *  · iOS nativo: el plugin devuelve el authorization code (vence a los 5 min).
 *  · Web: Supabase deja provider_refresh_token en la sesión del callback OAuth.
 */
import { supabase } from './supabase'

/** `aud` del id token de Apple (= client_id con el que se emitió). */
export function audOf(idToken) {
  try {
    const part = String(idToken || '').split('.')[1] || ''
    const json = JSON.parse(atob(part.replace(/-/g, '+').replace(/_/g, '/')))
    return Array.isArray(json.aud) ? json.aud[0] : (json.aud || '')
  } catch { return '' }
}

export async function saveAppleToken({ authorizationCode = '', refreshToken = '', clientId = '' } = {}) {
  if (!clientId || (!authorizationCode && !refreshToken)) return { ok: false }
  try {
    const body = authorizationCode
      ? { authorization_code: authorizationCode, client_id: clientId }
      : { refresh_token: refreshToken, client_id: clientId }
    const { data, error } = await supabase.functions.invoke('apple-token', { body })
    return { ok: !error && !!data?.ok }
  } catch { return { ok: false } }
}

/** Login web con Apple: guarda una sola vez por usuario y pestaña. */
export function maybeSaveAppleWebToken(session) {
  const u = session?.user
  if (!u || !session?.provider_refresh_token || u.app_metadata?.provider !== 'apple') return
  const key = `fulvo_apple_tok_${u.id}`
  try { if (sessionStorage.getItem(key)) return; sessionStorage.setItem(key, '1') } catch {}
  const clientId = String(import.meta.env?.VITE_APPLE_CLIENT_ID || '').trim()
  saveAppleToken({ refreshToken: session.provider_refresh_token, clientId })
}
