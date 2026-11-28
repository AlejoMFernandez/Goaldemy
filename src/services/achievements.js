/**
 * SERVICIO DE LOGROS (ACHIEVEMENTS)
 * 
 * Gestiona el catálogo de logros y la consulta de logros desbloqueados por usuarios.
 * 
 * SISTEMA DE LOGROS:
 * - Cada logro tiene: code (identificador único), name, description, icon_url, points, active
 * - Los logros se almacenan en la tabla "achievements" (catálogo)
 * - active=false = retirado (fusionado/cortado): no aparece como "pendiente" para nadie
 *   nuevo, pero quien ya lo tenía conserva su logro (getUserAchievements no filtra por active)
 * - Los logros desbloqueados se guardan en "user_achievements" (relación usuario-logro)
 * 
 * DESBLOQUEO:
 * - Se usa el RPC unlock_achievement(p_code, p_meta) desde xp.js
 * - Es SECURITY DEFINER: se ejecuta con permisos del servidor (anti-trampa)
 * - Retorna true si se desbloqueó ahora, false si ya estaba desbloqueado
 * 
 * CACHE:
 * - El catálogo de logros se cachea 5 minutos en memoria
 * - Evita consultas repetitivas a la BD
 * - Se puede forzar la recarga con force=true
 * 
 * PORCENTAJES DE DESBLOQUEO:
 * - Calcula qué % de usuarios tiene cada logro
 * - Útil para mostrar rareza de logros (ej: "Solo el 3.5% lo tiene")
 */
import { supabase } from './supabase'
import { PRODE_ENABLED, isProdeAchievement } from './features'

// Copy en rioplatense aunque la base todavía tenga el texto viejo ("cromos" es de España;
// supabase/pendientes/2026-11-26-logros-copy.sql lo corrige en la tabla).
export function fixAchievementCopy(a) {
  if (!a || typeof a !== 'object') return a
  const fix = (t) => typeof t === 'string' ? t.replace(/\bcromos\b/g, 'jugadores').replace(/\bCromos\b/g, 'Jugadores').replace(/\bcromo\b/g, 'jugador') : t
  return { ...a, name: fix(a.name), description: fix(a.description) }
}

/**
 * Obtiene todos los logros desbloqueados de un usuario
 * @param {string} userId - UUID del usuario
 * @returns {Object} { data: [{ earned_at, achievements: {...} }], error }
 */
export async function getUserAchievements(userId) {
  const { data, error } = await supabase
    .from('user_achievements')
    .select('earned_at, metadata, achievements:achievement_id (id, code, name, description, icon_url, points)')
    .eq('user_id', userId)
    .order('earned_at', { ascending: false })
  return { data: Array.isArray(data) ? data.map(r => (r?.achievements ? { ...r, achievements: fixAchievementCopy(r.achievements) } : r)) : data, error }
}

// Cache for achievements catalog from DB
let _achievementsCatalog = null
let _achievementsCatalogAt = 0
const CACHE_TTL = 5 * 60 * 1000 // 5 minutes

/**
 * Fetch all achievements from the database (with cache)
 * Returns a map: { code: { id, code, name, description, icon_url, points } }
 */
export async function getAchievementsCatalog(force = false) {
  const now = Date.now()
  if (!force && _achievementsCatalog && (now - _achievementsCatalogAt < CACHE_TTL)) {
    return _achievementsCatalog
  }

  const { data, error } = await supabase
    .from('achievements')
    .select('id, code, name, description, icon_url, points')
    .eq('active', true)
    .order('code', { ascending: true })

  if (error) {
    console.error('[achievements.js] Error fetching catalog:', error)
    return _achievementsCatalog || {} // Return cached or empty
  }

  // Build map by code
  const catalog = {}
  for (const ach of data || []) {
    if (ach?.code) {
      // Prode apagado (VITE_PRODE_ENABLED): sus logros no se listan como pendientes
      if (!PRODE_ENABLED && isProdeAchievement(ach.code)) continue
      catalog[ach.code] = fixAchievementCopy(ach)
    }
  }

  _achievementsCatalog = catalog
  _achievementsCatalogAt = now
  return catalog
}

/**
 * Get a single achievement by code from the catalog
 */
export async function getAchievementByCode(code) {
  const catalog = await getAchievementsCatalog()
  return catalog[code] || null
}

// ── Caché SINCRÓNICA del catálogo ──
// Para textos que se arman en un v-for del template (hover de cosméticos bloqueados
// en el vestuario) no se puede esperar una promesa ahí adentro. `preloadAchievementsSync()`
// llena esta copia en memoria (comparte el caché de 5 min de arriba) y `achievementSync()`
// la lee al toque; si todavía no cargó, devuelve null y el que llama cae a un texto genérico.
let _syncCatalog = {}
export async function preloadAchievementsSync(force = false) {
  _syncCatalog = await getAchievementsCatalog(force)
  return _syncCatalog
}
export function achievementSync(code) {
  return (code && _syncCatalog[code]) || null
}

/**
 * Get achievement unlock percentage: (users with achievement / total users) * 100
 * Returns a map: { achievement_code: percentage }
 */
export async function getAchievementUnlockPercentages() {
  try {
    // Total de usuarios REALES (confirmados). Los fantasmas (mail sin confirmar)
    // inflaban el total y bajaban los %. count_real_users los excluye; si el RPC
    // no está instalado todavía, caemos al conteo de user_profiles.
    let totalUsers = null
    try {
      const { data, error } = await supabase.rpc('count_real_users')
      if (!error && typeof data === 'number') totalUsers = data
    } catch { /* RPC no disponible aún */ }

    if (!totalUsers) {
      const { count, error: countError } = await supabase
        .from('user_profiles')
        .select('id', { count: 'exact', head: true })
      if (countError || !count) {
        console.error('[achievements.js] Error counting users:', countError)
        return {}
      }
      totalUsers = count
    }

    // Get count of users per achievement
    const { data: achievements, error: achError } = await supabase
      .from('user_achievements')
      .select('achievement_id, achievements!inner(code)')
    
    if (achError) {
      console.error('[achievements.js] Error fetching achievement stats:', achError)
      return {}
    }

    // Count users per achievement code
    const counts = {}
    for (const row of achievements || []) {
      const code = row?.achievements?.code
      if (code) {
        counts[code] = (counts[code] || 0) + 1
      }
    }

    // Calculate percentages
    const percentages = {}
    for (const code in counts) {
      percentages[code] = Math.round((counts[code] / totalUsers) * 100 * 10) / 10 // 1 decimal
    }

    return percentages
  } catch (e) {
    console.error('[achievements.js] Exception calculating percentages:', e)
    return {}
  }
}

