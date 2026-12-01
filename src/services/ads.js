/**
 * ANUNCIOS CON PREMIO (AdMob · sólo "rewarded", siempre opcionales)
 *
 *   adsAvailable()              true si los anuncios están prendidos en esta plataforma
 *   canShowAds()                además: el usuario es Gratis (PRO/Legend nunca ven anuncios)
 *   watchRewardedAd(kind, ref)  intent en el servidor → anuncio → espera la acreditación
 *                               { ok, status: 'granted'|'rejected'|'pending', result?, error? }
 *   showAdsPrivacyOptions()     formulario de privacidad de Google (para Ajustes)
 *
 * Tipos (topes en el servidor, ver supabase/pendientes/2026-11-28-monetizacion.sql):
 *   'extra_attempt' (ref = game_id)    · dentro del tope de 3 intentos extra por día
 *   'double_reward' (ref = session_id) · 1 por partida, 5 por día
 *   'streak_save'   (ref = null)       · 1 por semana
 *
 * El premio NUNCA lo acredita el cliente: AdMob llama a la edge function admob-ssv
 * (verificación de firma de Google) con el nonce de un solo uso en custom_data.
 *
 * Apagado por defecto: VITE_ADS_ENABLED=true para prenderlo. Sin anuncios en la web.
 * Consentimiento: UMP de Google (Europa/privacidad) + ATT en iOS. Sin consentimiento
 * → anuncios NO personalizados (npa). Clasificación de contenido: Teen (13+).
 * El plugin se importa con import() sólo en nativo.
 */
import { isNative, platform } from './native'
import { supabase } from './supabase'

// IDs de prueba oficiales de Google (no generan ingresos ni disparan SSV propio).
const TEST_UNITS = { android: 'ca-app-pub-3940256099942544/5224354917', ios: 'ca-app-pub-3940256099942544/1712485313' }
const UNITS = {
  android: import.meta.env.VITE_ADMOB_REWARDED_ANDROID || '',
  ios: import.meta.env.VITE_ADMOB_REWARDED_IOS || '',
}
const ENABLED = String(import.meta.env.VITE_ADS_ENABLED || '').toLowerCase() === 'true'
const DEV = !!import.meta.env.DEV

function unitId() {
  const p = platform()
  if (p !== 'ios' && p !== 'android') return ''
  if (DEV) return UNITS[p] || TEST_UNITS[p]
  return UNITS[p]
}

/** Prendido + nativo + hay unidad de anuncio. */
export function adsAvailable() {
  return ENABLED && isNative() && !!unitId()
}

/** Además del flag: sólo para usuarios Gratis. */
export async function canShowAds() {
  if (!adsAvailable()) return false
  try {
    const { getUserPlan } = await import('./premium')
    const plan = await getUserPlan()
    return (plan?.plan || 'free') === 'free'
  } catch { return false }
}

let _mod = null
let _ready = null
let _npa = true   // por defecto, no personalizados

async function admob() {
  if (!_mod) _mod = import('@capacitor-community/admob')
  return _mod
}

/** Inicializa AdMob + consentimiento (UMP / ATT). Una sola vez. */
function init() {
  if (_ready) return _ready
  _ready = (async () => {
    const { AdMob, MaxAdContentRating, AdmobConsentStatus } = await admob()
    await AdMob.initialize({
      initializeForTesting: DEV,
      maxAdContentRating: MaxAdContentRating?.Teen || 'Teen',
      tagForChildDirectedTreatment: false,
      tagForUnderAgeOfConsent: false,
    })
    let tracking = true
    if (platform() === 'ios') {
      try {
        const st = await AdMob.trackingAuthorizationStatus()
        if (st?.status === 'notDetermined') await AdMob.requestTrackingAuthorization()
        const after = await AdMob.trackingAuthorizationStatus()
        tracking = after?.status === 'authorized'
      } catch { tracking = false }
    }
    let consentOk = false
    let canRequest = true
    try {
      let info = await AdMob.requestConsentInfo()
      if (info?.status === AdmobConsentStatus.REQUIRED && info?.isConsentFormAvailable) {
        info = await AdMob.showConsentForm()
      }
      canRequest = info?.canRequestAds !== false
      consentOk = info?.status === AdmobConsentStatus.OBTAINED || info?.status === AdmobConsentStatus.NOT_REQUIRED
    } catch { consentOk = false }
    _npa = !(consentOk && tracking)
    if (!canRequest) throw new Error('consent_denied')
  })()
  _ready.catch(() => { _ready = null })
  return _ready
}

/** Muestra el anuncio y resuelve cuando el usuario se ganó el premio (o lo cerró antes). */
async function showOnce(nonce, userId) {
  const { AdMob, RewardAdPluginEvents } = await admob()
  const handles = []
  try {
    let rewarded = false
    const closed = new Promise((resolve) => {
      AdMob.addListener(RewardAdPluginEvents.Rewarded, () => { rewarded = true }).then(h => handles.push(h))
      AdMob.addListener(RewardAdPluginEvents.Dismissed, () => resolve()).then(h => handles.push(h))
      AdMob.addListener(RewardAdPluginEvents.FailedToShow, () => resolve()).then(h => handles.push(h))
    })
    await AdMob.prepareRewardVideoAd({ adId: unitId(), isTesting: DEV, npa: _npa, ssv: { userId, customData: nonce } })
    const res = await AdMob.showRewardVideoAd()
    if (res) rewarded = true
    await Promise.race([closed, new Promise(r => setTimeout(r, 1500))])
    return rewarded
  } finally {
    handles.forEach(h => { try { h.remove() } catch { /* noop */ } })
  }
}

export const AD_ERRORS = {
  premium_no_ads: 'Con tu plan no hay anuncios',
  daily_cap: 'Llegaste al tope de hoy',
  weekly_cap: 'Ya lo usaste esta semana',
  already_doubled: 'Esta partida ya tiene el premio doble',
  unused_attempt: 'Todavía tenés un intento sin usar',
  not_at_risk: 'Tu racha no está en peligro',
  already_protected: 'Ya tenés protectores suficientes',
  too_late: 'Ya no se puede salvar esta racha',
  consent_denied: 'No podemos mostrar anuncios sin tu permiso de privacidad',
  no_fill: 'No hay anuncios disponibles ahora. Probá en un rato',
  not_rewarded: 'Cerraste el anuncio antes de terminar',
}

/**
 * Flujo completo. Nunca tira: devuelve { ok, status, result?, error? }.
 * status 'pending' = el anuncio se vio pero el servidor todavía no confirmó (raro: avisar
 * "te lo acreditamos en unos minutos").
 */
export async function watchRewardedAd(kind, ref = null) {
  if (!(await canShowAds())) return { ok: false, error: 'unavailable' }
  const { data: intent, error } = await supabase.rpc('ad_reward_intent', { p_kind: kind, p_ref: ref })
  if (error) return { ok: false, error: 'unavailable' }
  if (!intent?.ok) return { ok: false, error: intent?.error || 'unavailable' }
  const userId = (await supabase.auth.getUser())?.data?.user?.id || ''
  try {
    await init()
    const rewarded = await showOnce(intent.nonce, userId)
    if (!rewarded) return { ok: false, error: 'not_rewarded' }
  } catch (e) {
    const msg = String(e?.message || e)
    return { ok: false, error: msg.includes('consent') ? 'consent_denied' : 'no_fill' }
  }
  // Esperar la confirmación del servidor (SSV llega en segundos).
  const end = Date.now() + 20_000
  while (Date.now() < end) {
    await new Promise(r => setTimeout(r, 1500))
    const { data: st } = await supabase.rpc('ad_reward_status', { p_nonce: intent.nonce })
    if (st?.status === 'granted') return { ok: true, status: 'granted', result: st.result }
    if (st?.status === 'rejected' || st?.status === 'expired') return { ok: false, status: st.status, error: st?.result?.error || 'rejected' }
  }
  return { ok: true, status: 'pending' }
}

/** Formulario de privacidad de Google (botón "Privacidad de anuncios" en Ajustes). */
export async function showAdsPrivacyOptions() {
  if (!adsAvailable()) return false
  try { await init(); const { AdMob } = await admob(); await AdMob.showPrivacyOptionsForm(); return true } catch { return false }
}
