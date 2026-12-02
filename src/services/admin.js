import { supabase } from './supabase.js';
import { getMyProfile } from './user-profiles.js';

/**
 * Verifica si el usuario actual es administrador
 * @returns {Promise<boolean>}
 */
export async function isAdmin() {
    // El rol es privado (S0): se lee con get_my_profile(), nunca de la tabla.
    const me = await getMyProfile();
    return me?.role === 'admin';
}

/**
 * Obtiene el rol del usuario actual
 * @returns {Promise<string|null>} 'admin' o 'user'
 */
export async function getCurrentUserRole() {
    const me = await getMyProfile();
    if (!me) return null;
    return me.role || 'user';
}

/**
 * Lista todos los usuarios (solo para admins)
 * @returns {Promise<Array>}
 */
export async function getAllUsers() {
    const admin = await isAdmin();
    if (!admin) {
        throw new Error('No tienes permisos de administrador');
    }
    
    // Preferir el RPC get_users_admin: incluye email_confirmed_at + last_sign_in_at
    // (necesario para detectar usuarios fantasma). Fallback al query directo si el
    // RPC todavía no está instalado (ver supabase/ghost-users.sql).
    // Sólo por el RPC get_users_admin (SECURITY DEFINER, rechaza a no-admins):
    // email y role ya no se leen de la tabla con la clave publicable (S0).
    const { data: profiles, error: rpcError } = await supabase.rpc('get_users_admin');
    if (rpcError || !Array.isArray(profiles)) {
        console.error('Error obteniendo usuarios:', rpcError);
        throw rpcError || new Error('No se pudo cargar la lista de usuarios');
    }

    // Enriquecer con nivel y XP usando la función get_user_level
    const usersWithLevels = await Promise.all(
        profiles.map(async (user) => {
            try {
                const { data: levelData } = await supabase
                    .rpc('get_user_level', { p_user_id: user.id });
                
                const levelInfo = Array.isArray(levelData) ? levelData[0] : levelData;
                
                return {
                    ...user,
                    level: levelInfo?.level ?? 1,
                    total_xp: levelInfo?.xp_total ?? 0
                };
            } catch (err) {
                console.error(`Error obteniendo nivel para usuario ${user.id}:`, err);
                return {
                    ...user,
                    level: 1,
                    total_xp: 0
                };
            }
        })
    );
    
    return usersWithLevels;
}

/**
 * Métricas agregadas del panel (MRR, PRO activos, DAU, partidas, altas…).
 * Todo se calcula server-side en el RPC get_admin_dashboard (SECURITY DEFINER)
 * porque subscriptions/game_sessions tienen RLS "solo lo propio".
 * Requiere correr supabase/mejoras11-admin-dashboard.sql.
 * @returns {Promise<Object>}
 */
export async function getAdminDashboard() {
    const { data, error } = await supabase.rpc('get_admin_dashboard');
    if (error) {
        console.error('Error cargando dashboard admin:', error);
        throw new Error('No se pudo cargar el dashboard. ¿Corriste supabase/mejoras11-admin-dashboard.sql?');
    }
    return data || {};
}

/**
 * Cambia el rol de un usuario (solo para admins)
 * @param {string} userId - ID del usuario
 * @param {string} newRole - 'admin' o 'user'
 * @returns {Promise<Object>}
 */
export async function changeUserRole(userId, newRole) {
    const admin = await isAdmin();
    if (!admin) {
        throw new Error('No tienes permisos de administrador');
    }
    
    if (!['admin', 'user'].includes(newRole)) {
        throw new Error('Rol inválido. Debe ser "admin" o "user"');
    }
    
    // Intentar usar función RPC primero (bypassa RLS)
    try {
        const { data, error } = await supabase.rpc('change_user_role_admin', {
            target_user_id: userId,
            new_role: newRole
        });
        
        if (error) {
            console.warn('Función RPC change_user_role_admin no disponible:', error);
            throw error;
        }
        
        // La función RPC no retorna data, así que devolvemos un objeto simple
        return { id: userId, role: newRole };
    } catch (error) {
        console.error('Error cambiando rol:', error);
        throw error;
    }
}

/**
 * Elimina un usuario (solo para admins)
 * NOTA: Esto elimina tanto el perfil como el usuario de auth
 * @param {string} userId - ID del usuario
 * @returns {Promise<void>}
 */
export async function deleteUser(userId) {
    const admin = await isAdmin();
    if (!admin) {
        throw new Error('No tienes permisos de administrador');
    }
    
    // Verificar que no se está intentando eliminar a sí mismo
    const { data: { user } } = await supabase.auth.getUser();
    if (user.id === userId) {
        throw new Error('No puedes eliminarte a ti mismo');
    }
    
    // Intentar usar función RPC si existe, si no, eliminar solo el perfil
    try {
        const { error: rpcError } = await supabase.rpc('delete_user_admin', { 
            target_user_id: userId 
        });
        
        if (rpcError) {
            // Si la función RPC no existe o falla, no hacer nada más
            console.error('Error usando función RPC delete_user_admin:', rpcError);
            throw new Error('No se pudo eliminar el usuario. Por favor, ejecuta el script SQL delete_user_admin.sql en Supabase.');
        }
    } catch (error) {
        console.error('Error eliminando usuario:', error);
        throw error;
    }
}

/**
 * Borra de un saque los usuarios fantasma (mail sin confirmar, viejos y sin
 * actividad). Requiere correr supabase/ghost-users.sql. Devuelve cuántos borró.
 * @param {number} days - Días de gracia desde la creación (default 5)
 * @returns {Promise<number>}
 */
export async function purgeGhostUsers(days = 5) {
    const admin = await isAdmin();
    if (!admin) {
        throw new Error('No tienes permisos de administrador');
    }
    const { data, error } = await supabase.rpc('purge_ghost_users', { p_days: days });
    if (error) {
        console.error('Error purgando usuarios fantasma:', error);
        throw new Error('No se pudo purgar. ¿Corriste supabase/ghost-users.sql?');
    }
    return data || 0;
}

/**
 * Busca usuarios por nombre o email (solo para admins)
 * @param {string} query - Término de búsqueda
 * @returns {Promise<Array>}
 */
export async function searchUsers(query) {
    const admin = await isAdmin();
    if (!admin) {
        throw new Error('No tienes permisos de administrador');
    }
    // get_users_admin ya trae email y rol (sólo para admins) y suma nivel/XP.
    const term = String(query || '').trim().toLowerCase();
    const all = await getAllUsers();
    if (!term) return all.slice(0, 50);
    return all
        .filter(u => (u.display_name || '').toLowerCase().includes(term) || (u.email || '').toLowerCase().includes(term))
        .slice(0, 50);
}
