import { supabase } from './supabase'
import { pushAchievementToast } from '../stores/notifications'
import { fixAchievementCopy } from './achievements'

// Un solo canal por usuario, filtrado EN EL SERVIDOR (filter: user_id=eq.<uid>):
// antes escuchaba los INSERT de user_achievements de TODOS los usuarios y los
// descartaba en el cliente. El canal sólo se recrea si cambia el usuario (no en
// cada TOKEN_REFRESHED / USER_UPDATED de Supabase Auth).
let channel = null
let channelUserId = null
let currentUserId = null
let initialized = false
let authUnsubscribe = null

function dropChannel() {
  if (channel) {
    try { supabase.removeChannel(channel) } catch {}
  }
  channel = null
  channelUserId = null
}

async function onInsert(payload) {
  const row = payload?.new
  if (!row) return
  if (!currentUserId || row.user_id !== currentUserId) return
  let { data: achievement, error } = await supabase
    .from('achievements')
    .select('code, name, description, icon_url, points')
    .eq('id', row.achievement_id)
    .single()
  if (!error && achievement) {
    achievement = fixAchievementCopy(achievement)
    // Stagger slightly when multiple achievements arrive at the exact same time.
    // El sonido lo decide quien lo muestra (escena grande / toast / tarjeta
    // agrupada en AchievementUnlockOverlay.vue), no acá — evita duplicar sonidos.
    const delay = 120 * (Math.random() * 2) // 0-240ms random
    setTimeout(() => {
      pushAchievementToast({
        code: achievement.code,
        title: achievement.name,
        description: achievement.description || '',
        iconUrl: achievement.icon_url || null,
        earnedAt: row.earned_at || new Date().toISOString(),
        points: achievement.points || null,
      })
    }, delay)
  }
}

function syncChannel() {
  if (!currentUserId) { dropChannel(); return }
  if (channel && channelUserId === currentUserId) return
  dropChannel()
  channelUserId = currentUserId
  channel = supabase
    .channel(`user_achievements_inserts:${currentUserId}`)
    .on(
      'postgres_changes',
      { event: 'INSERT', schema: 'public', table: 'user_achievements', filter: `user_id=eq.${currentUserId}` },
      onInsert
    )
    .subscribe()
}

export function initAchievementsRealtime() {
  try {
    if (initialized) return channel
    initialized = true

    // Auth state wiring (single listener)
    authUnsubscribe = supabase.auth.onAuthStateChange((_event, session) => {
      currentUserId = session?.user?.id || null
      syncChannel()
    }).data?.subscription?.unsubscribe

    // Kick once with current state
    supabase.auth.getUser().then(({ data }) => {
      currentUserId = data?.user?.id || null
      syncChannel()
    }).catch(() => {})

    return channel
  } catch (e) {
    return null
  }
}

export function teardownAchievementsRealtime() {
  try {
    dropChannel()
    if (typeof authUnsubscribe === 'function') authUnsubscribe()
  } catch (e) {
    // ignore
  }
  authUnsubscribe = null
  currentUserId = null
  initialized = false
}
