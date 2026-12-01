/**
 * NOTIFICACIONES PUSH (app nativa) — @capacitor/push-notifications.
 *
 *   Android → FCM directo.  iOS → APNs, pero el AppDelegate canjea el token de
 *   APNs por uno de FCM (Firebase Messaging), así el servidor sólo habla FCM.
 *
 * Flujo:
 *   · initPush(router)       — en el arranque nativo. Si el permiso YA está
 *                              dado, registra y refresca el token. Nunca pide
 *                              permiso al abrir.
 *   · afterGameFinished()    — lo llama el resumen de partida al cerrarse. La
 *                              primera vez que terminás una partida (logueado)
 *                              aparece la pantalla previa propia (PushPrimer):
 *                              recién si tocás "Sí, avisame" se pide el permiso
 *                              del sistema. Si decís "Ahora no", se vuelve a
 *                              ofrecer como mucho una vez más, 5 días después.
 *   · Token → RPC register_device_token (tabla device_tokens, RLS: sólo los tuyos).
 *   · Preferencias por tipo → tabla push_preferences (o localStorage si la
 *     tabla todavía no existe).
 *
 * Degradación: sin VITE_PUSH_ENABLED=1, en web/PWA o sin el plugin → todo es
 * no-op y pushSupported() da false (los componentes se ocultan). Si las RPC o
 * tablas no existen todavía, se ignora sin errores rojos en consola.
 */
import { Capacitor } from '@capacitor/core'
import { isNative, platform } from './native'
import { supabase } from './supabase'

const PUSH_ENABLED = String(import.meta.env?.VITE_PUSH_ENABLED || '') === '1'
const LS_PRIMER = 'fulvo_push_primer' // { shown: n, last: ts, answer: 'yes'|'later' }
const LS_PREFS = 'fulvo_push_prefs'
const LS_TOKEN = 'fulvo_push_token'
const PRIMER_RETRY_MS = 5 * 24 * 3600 * 1000
const PRIMER_MAX = 2

/** Tipos de aviso (los mismos keys que push_preferences y send-push). */
export const PUSH_KINDS = [
  { key: 'streak_risk', label: 'Racha en peligro', sub: 'Si se te está por cortar la racha' },
  { key: 'chest_ready', label: 'Sobre del día listo', sub: 'Cuando tenés el sobre para abrir' },
  { key: 'ranking_passed', label: 'Te pasaron en el ranking', sub: 'Si alguien te sacó el puesto de la semana' },
]
const DEFAULT_PREFS = { streak_risk: true, chest_ready: true, ranking_passed: true }

export function pushSupported() {
  if (!PUSH_ENABLED || !isNative()) return false
  try { return Capacitor.isPluginAvailable('PushNotifications') } catch { return false }
}

let _mod = null
async function plugin() {
  if (!_mod) _mod = import('@capacitor/push-notifications').then((m) => m.PushNotifications)
  return _mod
}

const readLS = (k, fb) => { try { return JSON.parse(localStorage.getItem(k)) ?? fb } catch { return fb } }
const writeLS = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)) } catch { /* sin storage */ } }

async function currentUserId() {
  try { const { data } = await supabase.auth.getSession(); return data?.session?.user?.id || null } catch { return null }
}

/** Errores "esto todavía no existe en la base" (SQL pendiente sin aplicar). */
function isMissing(err) {
  const c = String(err?.code || '')
  return c === '42P01' || c === '42883' || c === 'PGRST202' || c === 'PGRST205' || /does not exist|could not find/i.test(err?.message || '')
}

// ── Token ──
async function saveToken(token) {
  if (!token) return
  writeLS(LS_TOKEN, token)
  if (!(await currentUserId())) return // se guarda al loguearse (ver initPush)
  const { error } = await supabase.rpc('register_device_token', {
    p_token: token,
    p_platform: platform(),
    p_app_version: String(import.meta.env?.VITE_APP_VERSION || ''),
  })
  if (error && !isMissing(error)) console.warn('[push] no se pudo guardar el token', error.message)
}

/** Antes de cerrar sesión: este celu deja de recibir avisos de esa cuenta. */
export async function forgetDeviceToken() {
  if (!pushSupported()) return
  const token = readLS(LS_TOKEN, null)
  if (!token) return
  try { await supabase.rpc('unregister_device_token', { p_token: token }) } catch { /* no es grave */ }
}

// ── Arranque ──
let _inited = false
export async function initPush(router) {
  if (_inited || !pushSupported()) return
  _inited = true
  try {
    const P = await plugin()
    await P.addListener('registration', (t) => saveToken(t?.value))
    await P.addListener('registrationError', (e) => console.warn('[push] registro', e?.error))
    // Tocar la notificación → ir a la ruta que mandó el servidor (data.route).
    await P.addListener('pushNotificationActionPerformed', (a) => {
      const route = a?.notification?.data?.route
      if (route && typeof route === 'string' && route.startsWith('/')) router?.push(route).catch(() => {})
    })
    if (platform() === 'android') {
      try {
        await P.createChannel({ id: 'fulvo', name: 'Avisos de FULVO', description: 'Racha, sobre del día y ranking', importance: 4, visibility: 1, vibration: true })
      } catch { /* Android < 8 */ }
    }
    const perm = await P.checkPermissions()
    if (perm?.receive === 'granted') await P.register()

    // Si te logueás después de registrar, el token se asocia a tu cuenta.
    supabase.auth.onAuthStateChange((event) => {
      if (event === 'SIGNED_IN') { const t = readLS(LS_TOKEN, null); if (t) saveToken(t) }
    })
  } catch (e) {
    console.warn('[push] init', e)
  }
}

/** Estado del permiso: 'granted' | 'denied' | 'prompt' | 'unsupported'. */
export async function pushPermission() {
  if (!pushSupported()) return 'unsupported'
  try {
    const r = (await (await plugin()).checkPermissions())?.receive
    return r === 'granted' ? 'granted' : r === 'denied' ? 'denied' : 'prompt'
  } catch { return 'unsupported' }
}

/** Pide el permiso del sistema y registra. Devuelve el estado final. */
export async function enablePush() {
  if (!pushSupported()) return 'unsupported'
  try {
    const P = await plugin()
    const r = await P.requestPermissions()
    if (r?.receive === 'granted') { await P.register(); return 'granted' }
    return r?.receive === 'denied' ? 'denied' : 'prompt'
  } catch (e) {
    console.warn('[push] permiso', e)
    return 'prompt'
  }
}

// ── Pantalla previa (después de la primera partida terminada) ──
let _primerOpen = false
export async function afterGameFinished() {
  try {
    if (!pushSupported() || _primerOpen) return
    if (!(await currentUserId())) return
    const st = readLS(LS_PRIMER, { shown: 0, last: 0, answer: null })
    if (st.answer === 'yes' || st.shown >= PRIMER_MAX) return
    if (st.shown > 0 && Date.now() - st.last < PRIMER_RETRY_MS) return
    if ((await pushPermission()) !== 'prompt') return
    // Que terminen de salir el resumen / la navegación antes de mostrarla.
    await new Promise((r) => setTimeout(r, 900))
    _primerOpen = true
    const answer = await showPrimer()
    _primerOpen = false
    writeLS(LS_PRIMER, { shown: st.shown + 1, last: Date.now(), answer })
    if (answer === 'yes') await enablePush()
  } catch (e) {
    _primerOpen = false
    console.warn('[push] primer', e)
  }
}

async function showPrimer() {
  const [{ createApp, h }, { default: PushPrimer }] = await Promise.all([
    import('vue'),
    import('../components/push/PushPrimer.vue'),
  ])
  return new Promise((resolve) => {
    const host = document.createElement('div')
    document.body.appendChild(host)
    const app = createApp({
      render: () => h(PushPrimer, {
        onDone: (answer) => {
          resolve(answer)
          setTimeout(() => { app.unmount(); host.remove() }, 260)
        },
      }),
    })
    app.mount(host)
  })
}

// ── Preferencias por tipo ──
export async function getPushPrefs() {
  const local = { ...DEFAULT_PREFS, ...readLS(LS_PREFS, {}) }
  const uid = await currentUserId()
  if (!uid) return local
  try {
    const { data, error } = await supabase.from('push_preferences').select('streak_risk, chest_ready, ranking_passed').eq('user_id', uid).maybeSingle()
    if (error || !data) return local
    const merged = { ...DEFAULT_PREFS, ...data }
    writeLS(LS_PREFS, merged)
    return merged
  } catch { return local }
}

export async function setPushPref(key, value) {
  if (!(key in DEFAULT_PREFS)) return
  const next = { ...DEFAULT_PREFS, ...readLS(LS_PREFS, {}), [key]: !!value }
  writeLS(LS_PREFS, next)
  const uid = await currentUserId()
  if (!uid) return
  try {
    const { error } = await supabase.from('push_preferences').upsert({ user_id: uid, ...next, updated_at: new Date().toISOString() }, { onConflict: 'user_id' })
    if (error && !isMissing(error)) console.warn('[push] prefs', error.message)
  } catch { /* queda local */ }
}

/** Abrir los ajustes del sistema no es posible desde el plugin: texto de ayuda. */
export const DENIED_HELP = platform() === 'ios'
  ? 'Activalas en Ajustes › FULVO › Notificaciones.'
  : 'Activalas en Ajustes › Apps › FULVO › Notificaciones.'
