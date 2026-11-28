// apple-token — guarda (cifrado) el refresh token de Sign in with Apple del
// usuario que llama, para poder REVOCARLO cuando borre la cuenta
// (delete-account). Apple exige revocar el token al borrar la cuenta.
//
// La app lo llama justo después de iniciar sesión con Apple:
//   · iOS nativo: { authorization_code, client_id }   (el código vale 5 min y es
//     de un solo uso → se canjea acá por un refresh_token).
//   · Web (OAuth de Supabase): { refresh_token, client_id } con el
//     provider_refresh_token de la sesión; se valida contra Apple antes de guardarlo.
// client_id = `aud` del id token de Apple (bundle ar.com.fulvo.app en iOS,
// Services ID en web). Tiene que estar en APPLE_CLIENT_IDS.
//
// Secrets: ver supabase/functions/_shared/apple.ts. Si faltan → { ok:false,
// skipped:'no_config' } con status 200: el login sigue normal.
// Tabla: supabase/pendientes/2026-11-28-apple-tokens.sql (si no existe → skipped).
//
// Deploy: supabase functions deploy apple-token

import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { corsFor } from '../_shared/cors.ts'
import { appleConfig, appleExchangeCode, appleCheckRefresh, encryptToken, hasAppleIdentity } from '../_shared/apple.ts'

serve(async (req) => {
  const corsHeaders = corsFor(req)
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } })
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const jwt = (req.headers.get('Authorization') || '').replace(/^Bearer\s+/i, '')
  if (!jwt) return json({ error: 'No autenticado' }, 401)

  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
    auth: { persistSession: false },
  })
  const { data: { user }, error: authError } = await admin.auth.getUser(jwt)
  if (authError || !user) return json({ error: 'No autenticado' }, 401)
  if (!hasAppleIdentity(user)) return json({ ok: false, error: 'not_apple' }, 400)

  const cfg = appleConfig()
  if (!cfg) {
    console.warn('apple-token: faltan secrets APPLE_*; no se guarda el token', user.id)
    return json({ ok: false, skipped: 'no_config' })
  }

  let body: any = {}
  try { body = await req.json() } catch { /* vacío */ }
  const clientId = String(body?.client_id || '').trim()
  const code = String(body?.authorization_code || '').trim()
  const refreshIn = String(body?.refresh_token || '').trim()
  if (!cfg.clientIds.includes(clientId)) return json({ ok: false, error: 'client_id' }, 400)
  if (!code && !refreshIn) return json({ ok: false, error: 'missing' }, 400)

  try {
    let refreshToken = ''
    if (code) {
      const r = await appleExchangeCode(cfg, clientId, code)
      if (!r.ok || !r.refreshToken) {
        console.warn('apple-token: canje de código falló', user.id, r.error)
        return json({ ok: false, error: 'exchange_failed' })
      }
      refreshToken = r.refreshToken
    } else {
      const r = await appleCheckRefresh(cfg, clientId, refreshIn)
      if (!r.ok) {
        console.warn('apple-token: refresh token inválido', user.id, r.error)
        return json({ ok: false, error: 'invalid_refresh' })
      }
      refreshToken = refreshIn
    }

    const { error } = await admin.from('apple_auth_tokens').upsert({
      user_id: user.id,
      client_id: clientId,
      refresh_token: await encryptToken(cfg, refreshToken),
      updated_at: new Date().toISOString(),
    }, { onConflict: 'user_id' })
    if (error) {
      console.warn('apple-token: no se pudo guardar (¿falta el SQL pendiente?)', error.message)
      return json({ ok: false, skipped: 'no_table' })
    }
    return json({ ok: true })
  } catch (e) {
    console.error('apple-token error', user.id, e)
    return json({ ok: false, error: 'server' }, 500)
  }
})
