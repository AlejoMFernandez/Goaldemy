/**
 * Sonidos de lo social (chat, amigos, notificaciones) — moodboard 10, fila 14.
 *
 * Reglas:
 *  - Se pueden silenciar aparte del resto (switch "Sonidos del chat").
 *  - Nunca suenan en medio de una partida (rutas inmersivas): ahí sólo se
 *    muestra el aviso, sin ruido que distraiga del reloj.
 *  - Antirrebote: si llegan varios mensajes juntos, suena uno solo.
 */
import { soundManager } from './sounds'
import { tap } from './haptics'

const KEY = 'fulvo_social_sound'
const MIN_GAP_MS = 900
let lastAt = 0
let inGame = false

export function isSocialSoundOn() {
  try { return localStorage.getItem(KEY) !== 'off' } catch { return true }
}
export function setSocialSoundOn(on) {
  try { localStorage.setItem(KEY, on ? 'on' : 'off') } catch {}
}
/** El router avisa cuando se entra/sale de una partida. */
export function setInGame(v) { inGame = !!v }

/**
 * kind: 'msgIn' | 'msgSent' | 'dmChime' | 'friendOn' | 'friendReq' | 'challenge' | 'reaction'
 * Los que el usuario dispara (enviar, reaccionar) no tienen antirrebote ni bloqueo por partida.
 */
export function playSocial(kind, { haptic = false } = {}) {
  const userAction = kind === 'msgSent' || kind === 'reaction'
  if (!userAction) {
    if (inGame) return
    const now = Date.now()
    if (now - lastAt < MIN_GAP_MS) return
    lastAt = now
  }
  if (haptic) { try { tap() } catch {} }
  if (!isSocialSoundOn()) return
  try { soundManager.play(kind) } catch {}
}
