import { supabase } from './supabase'
import { pushLevelUpToast } from '../stores/notifications'

let channel = null
let channelUserId = null
let currentUserId = null
let lastKnownLevel = null
let initialized = false
let authUnsubscribe = null

const storageKeyForUser = (id) => `gl:last_level:${id}`

async function fetchLevel(userId) {
  try {
    const { data, error } = await supabase.rpc('get_user_level', { p_user_id: userId })
    if (error) return null
    const info = Array.isArray(data) ? data[0] : data
    return info?.level ?? null
  } catch {
    return null
  }
}

export function initLevelUpRealtime() {
  if (initialized) return channel
  initialized = true

  // `subscribing`: onAuthStateChange y getUser() llaman casi juntos; sin esto los dos pasaban
  // el chequeo de `channel` durante el await y el canal quedaba con el listener DOBLE.
  // El canal sólo se recrea si cambia el usuario (no en cada TOKEN_REFRESHED).
  let subscribing = false
  const dropChannel = () => {
    if (channel) { try { supabase.removeChannel(channel) } catch {} }
    channel = null
    channelUserId = null
  }
  const ensureSubscribed = async () => {
    if (!currentUserId) return
    if (channel && channelUserId === currentUserId) return
    if (subscribing) return
    subscribing = true
    const uid = currentUserId
    try { lastKnownLevel = await fetchLevel(uid) } finally { subscribing = false }
    if (uid !== currentUserId) return ensureSubscribed() // cambió el usuario durante el await
    if (channel && channelUserId === uid) return
    dropChannel()
    try { if (lastKnownLevel != null) localStorage.setItem(storageKeyForUser(uid), String(lastKnownLevel)) } catch {}
    channelUserId = uid
    channel = supabase
      .channel(`xp_events_levelup:${uid}`)
      .on(
        'postgres_changes',
        // Filtro en el servidor: Realtime sólo manda los xp_events de este usuario
        // (antes llegaban los de todos y se descartaban acá). Si un evento no llegara,
        // xp.js igual detecta la subida (detectAndToastLevelUp).
        { event: 'INSERT', schema: 'public', table: 'xp_events', filter: `user_id=eq.${uid}` },
        async payload => {
          if (!currentUserId) return
          const row = payload?.new
          if (!row || row.user_id !== currentUserId) return
          const newLevel = await fetchLevel(currentUserId)
          if (newLevel && lastKnownLevel && newLevel > lastKnownLevel) {
            pushLevelUpToast({ level: newLevel, oldLevel: lastKnownLevel })
          }
          lastKnownLevel = newLevel ?? lastKnownLevel
          try { if (lastKnownLevel != null) localStorage.setItem(storageKeyForUser(currentUserId), String(lastKnownLevel)) } catch {}
        }
      )
      .subscribe()
  }

  authUnsubscribe = supabase.auth.onAuthStateChange(async (_evt, session) => {
    currentUserId = session?.user?.id || null
    if (!currentUserId) {
      dropChannel()
      lastKnownLevel = null
      return
    }
    await ensureSubscribed()
  }).data?.subscription?.unsubscribe

  supabase.auth.getUser().then(async ({ data }) => {
    currentUserId = data?.user?.id || null
    if (currentUserId) await ensureSubscribed()
  }).catch(() => {})

  return channel
}

export function teardownLevelUpRealtime() {
  try {
    if (channel) supabase.removeChannel(channel)
    if (typeof authUnsubscribe === 'function') authUnsubscribe()
  } finally {
    authUnsubscribe = null
    channel = null
    channelUserId = null
    lastKnownLevel = null
    initialized = false
  }
}

// Allow other modules (e.g., fallback post-award checks) to sync the known level
export function setKnownLevel(level) {
  lastKnownLevel = typeof level === 'number' ? level : Number(level || 0) || lastKnownLevel
  try { if (currentUserId && lastKnownLevel != null) localStorage.setItem(storageKeyForUser(currentUserId), String(lastKnownLevel)) } catch {}
}
