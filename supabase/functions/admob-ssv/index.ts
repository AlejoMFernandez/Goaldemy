// admob-ssv — verificación del lado servidor (SSV) de los anuncios con premio de AdMob
//
//  AdMob llama a esta URL (GET) cuando un usuario termina de ver un anuncio con premio.
//  1) Se verifica la FIRMA de Google (ECDSA P-256 / SHA-256) con las claves públicas
//     de https://www.gstatic.com/admob/reward/verifier-keys.json (cacheadas 1 h).
//     Lo firmado es la query string hasta "&signature=" (signature y key_id van al final).
//  2) custom_data = nonce de un solo uso que la app pidió con ad_reward_intent()
//     (ya validó plan Gratis, topes y elegibilidad). user_id = id de Supabase.
//  3) ad_reward_fulfill(nonce, user_id, transaction_id) acredita (idempotente:
//     un reenvío del mismo nonce/transacción no suma de nuevo).
//  Firma válida → siempre 200 (aunque el premio se rechace por topes), así AdMob
//  no reintenta. Firma inválida → 403.
//
//  Seguridad (S2, 2026-12-01): ventana de tiempo sobre el parámetro firmado
//  `timestamp` (ADMOB_SSV_MAX_AGE_SEC, 2 h por defecto, igual que el vencimiento
//  del nonce): fuera de ventana → 200 sin acreditar (no tiene sentido que AdMob
//  reintente). Un user_id que no es UUID se rechaza (no se "ignora").
//  No hay secreto propio: la firma es de Google y no se puede apagar.
//
//  Requiere supabase/pendientes/2026-11-28-monetizacion.sql.
//  Deploy: supabase functions deploy admob-ssv --no-verify-jwt
//  En AdMob → unidad de anuncio con premio → "Verificación del lado del servidor":
//    https://<proyecto>.supabase.co/functions/v1/admob-ssv

import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { withinWindow } from '../_shared/signatures.ts'

const KEYS_URL = 'https://www.gstatic.com/admob/reward/verifier-keys.json'
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })

let _keys: Map<string, CryptoKey> | null = null
let _keysAt = 0

function b64ToBytes(b64: string): Uint8Array {
  const norm = b64.replace(/-/g, '+').replace(/_/g, '/')
  const pad = norm.length % 4 ? '='.repeat(4 - (norm.length % 4)) : ''
  const bin = atob(norm + pad)
  const out = new Uint8Array(bin.length)
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i)
  return out
}

async function loadKeys(force = false): Promise<Map<string, CryptoKey>> {
  if (!force && _keys && Date.now() - _keysAt < 3600_000) return _keys
  const res = await fetch(KEYS_URL)
  if (!res.ok) throw new Error(`verifier keys ${res.status}`)
  const data = await res.json()
  const map = new Map<string, CryptoKey>()
  for (const k of data?.keys || []) {
    const der = k.base64 ? b64ToBytes(k.base64)
      : b64ToBytes(String(k.pem || '').replace(/-----[^-]+-----/g, '').replace(/\s+/g, ''))
    const key = await crypto.subtle.importKey('spki', der, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify'])
    map.set(String(k.keyId), key)
  }
  _keys = map
  _keysAt = Date.now()
  return map
}

/** Firma ECDSA en DER → formato crudo r||s (64 bytes) que pide WebCrypto. */
function derToRaw(der: Uint8Array): Uint8Array {
  let i = 0
  if (der[i++] !== 0x30) throw new Error('bad der')
  if (der[i] & 0x80) i += 1 + (der[i] & 0x7f); else i++
  const readInt = () => {
    if (der[i++] !== 0x02) throw new Error('bad der int')
    const len = der[i++]
    let v = der.slice(i, i + len)
    i += len
    while (v.length > 32 && v[0] === 0) v = v.slice(1)
    const out = new Uint8Array(32)
    out.set(v, 32 - v.length)
    return out
  }
  const r = readInt(), s = readInt()
  const raw = new Uint8Array(64)
  raw.set(r, 0); raw.set(s, 32)
  return raw
}

async function verify(query: string): Promise<boolean> {
  const sigIdx = query.indexOf('&signature=')
  if (sigIdx < 0) return false
  const message = query.slice(0, sigIdx)
  const params = new URLSearchParams(query.slice(sigIdx + 1))
  const signature = params.get('signature') || ''
  const keyId = params.get('key_id') || ''
  if (!signature || !keyId) return false
  let keys = await loadKeys()
  if (!keys.has(keyId)) keys = await loadKeys(true)   // rotación de claves
  const key = keys.get(keyId)
  if (!key) return false
  const raw = derToRaw(b64ToBytes(signature))
  return await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, key, raw, new TextEncoder().encode(message))
}

serve(async (req) => {
  if (req.method !== 'GET') return json({ error: 'Method not allowed' }, 405)
  const url = new URL(req.url)
  const query = url.search.startsWith('?') ? url.search.slice(1) : url.search

  let ok = false
  try { ok = await verify(query) } catch (e) { console.error('ssv verify', e); return json({ error: 'verify' }, 500) }
  if (!ok) return json({ error: 'bad signature' }, 403)

  const p = url.searchParams
  const nonce = p.get('custom_data') || ''
  const userId = p.get('user_id') || ''
  const tx = p.get('transaction_id') || ''
  // El botón "Verificar URL" de AdMob manda una llamada firmada sin datos: OK.
  if (!UUID_RE.test(nonce)) return json({ received: true, test: true })

  const maxAgeSec = Number(Deno.env.get('ADMOB_SSV_MAX_AGE_SEC') || 7200)
  if (!withinWindow(Number(p.get('timestamp')), Date.now(), maxAgeSec * 1000)) {
    console.warn('admob-ssv: timestamp fuera de ventana', p.get('timestamp'))
    return json({ received: true, ignored: 'timestamp_out_of_window' })
  }
  if (userId && !UUID_RE.test(userId)) return json({ received: true, ignored: 'bad_user_id' })

  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } })
  const { data, error } = await db.rpc('ad_reward_fulfill', {
    p_nonce: nonce, p_user_id: UUID_RE.test(userId) ? userId : null, p_transaction_id: tx ? `admob:${tx}` : null,
  })
  if (error) {
    // Error de base (no de topes): 500 para que AdMob reintente.
    console.error('ad_reward_fulfill', error.message)
    return json({ error: 'db' }, 500)
  }
  return json({ received: true, result: data })
})
