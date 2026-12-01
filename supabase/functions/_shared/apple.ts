// Sign in with Apple — client_secret, canje de código, revocación y cifrado
// del refresh token. Lo usan las Edge Functions `apple-token` (guarda el token
// al iniciar sesión) y `delete-account` (lo revoca al borrar la cuenta:
// Apple lo exige, guideline 5.1.1(v) + "Sign in with Apple REST API").
//
// Secrets (Project Settings > Edge Functions > Secrets). Nunca van al repo:
//   APPLE_TEAM_ID         - Team ID de developer.apple.com (10 caracteres).
//   APPLE_KEY_ID          - Key ID de la clave "Sign in with Apple" (.p8).
//   APPLE_PRIVATE_KEY     - contenido ENTERO del .p8 (con las líneas BEGIN/END).
//   APPLE_CLIENT_IDS      - client_id permitidos separados por coma: el bundle
//                           de la app (ar.com.fulvo.app, login nativo iOS) y el
//                           Services ID (ar.com.fulvo.web, login web).
//                           Por defecto: "ar.com.fulvo.app".
//   APPLE_TOKEN_ENC_KEY   - 32 bytes en base64 para cifrar (AES-GCM) el refresh
//                           token en la base. Generalo con: openssl rand -base64 32
//
// Si falta alguno, appleConfig() devuelve null y todo esto se saltea (logueado):
// ni el login ni el borrado de cuenta se bloquean.

export type AppleConfig = {
  teamId: string
  keyId: string
  privateKey: string
  clientIds: string[]
  encKey: string
}

export function appleConfig(): AppleConfig | null {
  const teamId = Deno.env.get('APPLE_TEAM_ID') || ''
  const keyId = Deno.env.get('APPLE_KEY_ID') || ''
  const privateKey = Deno.env.get('APPLE_PRIVATE_KEY') || ''
  const encKey = Deno.env.get('APPLE_TOKEN_ENC_KEY') || ''
  const clientIds = (Deno.env.get('APPLE_CLIENT_IDS') || 'ar.com.fulvo.app')
    .split(',').map((s) => s.trim()).filter(Boolean)
  if (!teamId || !keyId || !privateKey || !encKey) return null
  return { teamId, keyId, privateKey, clientIds, encKey }
}

function b64url(input: ArrayBuffer | Uint8Array | string): string {
  const bytes = typeof input === 'string' ? new TextEncoder().encode(input) : new Uint8Array(input as ArrayBuffer)
  let s = ''
  for (const b of bytes) s += String.fromCharCode(b)
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}
const fromB64 = (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0))
const toB64 = (u: Uint8Array) => { let s = ''; for (const b of u) s += String.fromCharCode(b); return btoa(s) }

/** client_secret = JWT ES256 firmado con la clave .p8 (vale hasta 6 meses; acá 5 min). */
export async function appleClientSecret(cfg: AppleConfig, clientId: string): Promise<string> {
  const pem = cfg.privateKey.replace(/\\n/g, '\n')
  const der = fromB64(pem.replace(/-----[^-]+-----/g, '').replace(/\s+/g, ''))
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign'])
  const now = Math.floor(Date.now() / 1000)
  const header = b64url(JSON.stringify({ alg: 'ES256', kid: cfg.keyId, typ: 'JWT' }))
  const claims = b64url(JSON.stringify({
    iss: cfg.teamId, iat: now, exp: now + 300, aud: 'https://appleid.apple.com', sub: clientId,
  }))
  // WebCrypto devuelve la firma ECDSA en formato r||s (P1363), que es justo el de JWS.
  const sig = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(`${header}.${claims}`))
  return `${header}.${claims}.${b64url(sig)}`
}

async function postForm(url: string, form: Record<string, string>) {
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams(form).toString(),
  })
  const text = await res.text()
  let data: any = null
  try { data = text ? JSON.parse(text) : null } catch { data = { raw: text } }
  return { ok: res.ok, status: res.status, data }
}

/** Canjea el authorization code (vale 5 min, un solo uso) → refresh_token. */
export async function appleExchangeCode(cfg: AppleConfig, clientId: string, code: string) {
  const r = await postForm('https://appleid.apple.com/auth/token', {
    client_id: clientId,
    client_secret: await appleClientSecret(cfg, clientId),
    code,
    grant_type: 'authorization_code',
  })
  return { ok: r.ok && !!r.data?.refresh_token, refreshToken: r.data?.refresh_token as string | undefined, error: r.ok ? 'sin refresh_token' : `${r.status} ${JSON.stringify(r.data)}` }
}

/** Valida un refresh_token (p. ej. el que da Supabase en el login web). */
export async function appleCheckRefresh(cfg: AppleConfig, clientId: string, refreshToken: string) {
  const r = await postForm('https://appleid.apple.com/auth/token', {
    client_id: clientId,
    client_secret: await appleClientSecret(cfg, clientId),
    refresh_token: refreshToken,
    grant_type: 'refresh_token',
  })
  return { ok: r.ok, error: r.ok ? '' : `${r.status} ${JSON.stringify(r.data)}` }
}

/** Revoca el token: Apple corta el vínculo de la app con el Apple ID del usuario. 200 = ok. */
export async function appleRevoke(cfg: AppleConfig, clientId: string, token: string, hint: 'refresh_token' | 'access_token' = 'refresh_token') {
  const r = await postForm('https://appleid.apple.com/auth/revoke', {
    client_id: clientId,
    client_secret: await appleClientSecret(cfg, clientId),
    token,
    token_type_hint: hint,
  })
  return { ok: r.ok, error: r.ok ? '' : `${r.status} ${JSON.stringify(r.data)}` }
}

// ── Cifrado del refresh token en reposo (AES-GCM 256) ──
async function aesKey(cfg: AppleConfig) {
  const raw = fromB64(cfg.encKey)
  if (raw.length !== 32) throw new Error('APPLE_TOKEN_ENC_KEY tiene que ser 32 bytes en base64')
  return crypto.subtle.importKey('raw', raw, 'AES-GCM', false, ['encrypt', 'decrypt'])
}

/** → "v1:<iv b64>:<cifrado b64>" */
export async function encryptToken(cfg: AppleConfig, plain: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12))
  const ct = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, await aesKey(cfg), new TextEncoder().encode(plain))
  return `v1:${toB64(iv)}:${toB64(new Uint8Array(ct))}`
}

export async function decryptToken(cfg: AppleConfig, stored: string): Promise<string> {
  const [v, ivB64, ctB64] = String(stored || '').split(':')
  if (v !== 'v1' || !ivB64 || !ctB64) throw new Error('formato de token desconocido')
  const pt = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: fromB64(ivB64) }, await aesKey(cfg), fromB64(ctB64))
  return new TextDecoder().decode(pt)
}

/** ¿El usuario de Supabase entró alguna vez con Apple? */
export function hasAppleIdentity(user: any): boolean {
  const ids = Array.isArray(user?.identities) ? user.identities : []
  if (ids.some((i: any) => i?.provider === 'apple')) return true
  const providers = user?.app_metadata?.providers
  return Array.isArray(providers) && providers.includes('apple')
}
