// FCM HTTP v1 — envío de push a Android (FCM) e iOS (APNs vía FCM).
//
// Secret necesario (Project Settings > Edge Functions > Secrets):
//   FCM_SERVICE_ACCOUNT  - el JSON ENTERO de la cuenta de servicio de Firebase
//                          (Firebase > Configuración del proyecto > Cuentas de servicio >
//                          Generar nueva clave privada). Nunca va al repo.
//
// Uso:
//   const fcm = await fcmFromEnv()          // null si falta el secret (push apagado)
//   const r = await fcm.send(token, { title, body, data: { route: '/racha' } })
//   r.ok / r.invalidToken (token muerto → borrarlo de device_tokens)

type ServiceAccount = { project_id: string; client_email: string; private_key: string }
export type PushMessage = { title: string; body: string; data?: Record<string, string> }
export type SendResult = { ok: boolean; invalidToken?: boolean; error?: string }

function b64url(input: ArrayBuffer | string): string {
  const bytes = typeof input === 'string' ? new TextEncoder().encode(input) : new Uint8Array(input)
  let s = ''
  for (const b of bytes) s += String.fromCharCode(b)
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

async function importKey(pem: string): Promise<CryptoKey> {
  const clean = pem.replace(/-----[^-]+-----/g, '').replace(/\s+/g, '')
  const der = Uint8Array.from(atob(clean), (c) => c.charCodeAt(0))
  return crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign'])
}

async function accessToken(sa: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000)
  const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }))
  const claims = b64url(JSON.stringify({
    iss: sa.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  }))
  const key = await importKey(sa.private_key)
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(`${header}.${claims}`))
  const jwt = `${header}.${claims}.${b64url(sig)}`
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: jwt }),
  })
  if (!res.ok) throw new Error(`OAuth de Google falló: ${res.status} ${await res.text()}`)
  return (await res.json()).access_token
}

export async function fcmFromEnv() {
  const raw = Deno.env.get('FCM_SERVICE_ACCOUNT')
  if (!raw) return null
  const sa = JSON.parse(raw) as ServiceAccount
  const token = await accessToken(sa)
  const url = `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`

  async function send(deviceToken: string, msg: PushMessage): Promise<SendResult> {
    const res = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({
        message: {
          token: deviceToken,
          notification: { title: msg.title, body: msg.body },
          data: msg.data || {},
          android: { priority: 'high', notification: { channel_id: 'fulvo', icon: 'ic_stat_fulvo', color: '#10B981' } },
          apns: { payload: { aps: { sound: 'default' } } },
        },
      }),
    })
    if (res.ok) return { ok: true }
    const text = await res.text()
    // UNREGISTERED (404) o token mal formado (400 INVALID_ARGUMENT) → el token ya no sirve
    const invalid = res.status === 404 || /UNREGISTERED|registration-token-not-registered/i.test(text) ||
      (res.status === 400 && /INVALID_ARGUMENT/.test(text) && /token/i.test(text))
    return { ok: false, invalidToken: invalid, error: `${res.status} ${text.slice(0, 200)}` }
  }

  return { send }
}

/** Manda a muchos tokens de a tandas; devuelve contadores y los tokens muertos. */
export async function sendMany(
  fcm: { send: (t: string, m: PushMessage) => Promise<SendResult> },
  items: { token: string; msg: PushMessage }[],
  batch = 50,
) {
  let sent = 0, failed = 0
  const dead: string[] = []
  for (let i = 0; i < items.length; i += batch) {
    const results = await Promise.all(items.slice(i, i + batch).map((it) => fcm.send(it.token, it.msg).then((r) => ({ r, it }))))
    for (const { r, it } of results) {
      if (r.ok) sent++
      else { failed++; if (r.invalidToken) dead.push(it.token); else console.warn('fcm:', r.error) }
    }
  }
  return { sent, failed, dead }
}

export const firstName = (n?: string | null) => (n || 'crack').trim().split(/\s+/)[0]

/** Texto de "racha en peligro" (lo usan send-push y send-streak-reminders). */
export function streakMessage(name: string | null, streak: number): PushMessage {
  return {
    title: `🔥 ${firstName(name)}, tu racha de ${streak} días se corta hoy`,
    body: 'Jugá un desafío y mantenela viva.',
    data: { kind: 'streak_risk', route: '/play/points' },
  }
}

/**
 * Racha en peligro por push, de punta a punta (targets → tokens → envío →
 * limpieza → log). No tira: si falta el SQL o FCM, devuelve { skipped }.
 */
// deno-lint-ignore no-explicit-any
export async function sendStreakRiskPushes(supabase: any) {
  try {
    const fcm = await fcmFromEnv()
    if (!fcm) return { skipped: 'FCM_SERVICE_ACCOUNT no configurado' }
    const { data: targets, error } = await supabase.rpc('get_streak_risk_push_targets')
    if (error) return { skipped: error.message }
    const byUser = new Map<string, PushMessage>()
    for (const t of targets || []) byUser.set(t.user_id, streakMessage(t.display_name, t.daily_streak))
    if (!byUser.size) return { users: 0, sent: 0 }
    const { data: tokens, error: tErr } = await supabase.rpc('get_push_tokens', { p_user_ids: [...byUser.keys()], p_kind: 'streak_risk' })
    if (tErr) return { skipped: tErr.message }
    const items = (tokens || []).map((t: { user_id: string; token: string }) => ({ token: t.token, msg: byUser.get(t.user_id)!, user: t.user_id }))
    const { sent, failed, dead } = await sendMany(fcm, items)
    if (dead.length) await supabase.from('device_tokens').delete().in('token', dead)
    const reached = [...new Set(items.map((i: { user: string }) => i.user))]
    if (reached.length) await supabase.rpc('mark_push_sent', { p_user_ids: reached, p_kind: 'streak_risk' })
    return { users: byUser.size, sent, failed, removed: dead.length }
  } catch (e) {
    console.warn('push racha:', e)
    return { skipped: (e as Error).message }
  }
}
