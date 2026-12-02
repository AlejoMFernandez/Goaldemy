import { supabase } from './supabase.js';

// ─── S0 (01/12/2026): perfiles privados ──────────────────────────────
// email, role, referred_by, referral_code, last_activity_date y
// direct_messages_sent_count ya no se leen de la tabla con la clave publicable.
//  · Perfil propio completo → RPC get_my_profile()
//  · Perfiles ajenos        → vista public_profiles (respeta is_public)
// Mientras el SQL 2026-12-01-s0-perfiles-privados no esté aplicado, cae a la
// tabla con las mismas columnas públicas (sin pedir nunca las privadas).
export const PUBLIC_PROFILE_COLUMNS = [
    'id', 'display_name', 'avatar_url', 'created_at', 'is_public', 'daily_streak',
    'best_daily_streak', 'featured_achievements', 'equipped_frame', 'equipped_title',
    'equipped_icon', 'equipped_banner', 'equipped_icon_bg', 'bio', 'career',
    'nationality_code', 'favorite_team', 'favorite_player', 'linkedin_url',
    'github_url', 'x_url', 'instagram_url',
]

const isMissingRelation = (e) => !!e && (e.code === '42P01' || e.code === 'PGRST205' || /does not exist|could not find the table/i.test(e.message || ''))
const isMissingFunction = (e) => !!e && (e.code === '42883' || e.code === 'PGRST202' || /could not find the function/i.test(e.message || ''))

let _publicView = 'public_profiles'
/** Consulta perfiles públicos: build(qb) recibe el query builder de la vista (o de la tabla si la vista no existe). */
export async function queryPublicProfiles(columns, build = (q) => q) {
    const cols = Array.isArray(columns) ? columns.join(', ') : columns
    let res = await build(supabase.from(_publicView).select(cols))
    if (res.error && _publicView === 'public_profiles' && isMissingRelation(res.error)) {
        _publicView = 'user_profiles'
        res = await build(supabase.from('user_profiles').select(cols))
    }
    return res
}

/** Fila completa del usuario logueado (incluye email, role, referral_code…). null si no hay sesión. */
// Perfil propio: se comparte el pedido en vuelo y se recuerda 4 s (isAdmin, rol,
// racha, logros… lo piden varias veces al abrir). Lo borra cualquier escritura del
// perfil (invalidateMyProfile) y cualquier cambio de sesión.
let _myProfile = null, _myProfileInflight = null
export function invalidateMyProfile() { _myProfile = null }
supabase.auth.onAuthStateChange(() => { _myProfile = null })
export async function getMyProfile() {
    if (_myProfile && Date.now() - _myProfile.at < 4_000) return _myProfile.value
    if (_myProfileInflight) return _myProfileInflight
    _myProfileInflight = _getMyProfileFresh().then(v => { _myProfile = { at: Date.now(), value: v }; return v })
        .finally(() => { _myProfileInflight = null })
    return _myProfileInflight
}
async function _getMyProfileFresh() {
    const { data: { session } } = await supabase.auth.getSession()
    const uid = session?.user?.id
    if (!uid) return null
    const { data, error } = await supabase.rpc('get_my_profile').maybeSingle()
    if (!error) return data || null
    if (isMissingFunction(error)) {
        // SQL S0 todavía no aplicado: la tabla todavía deja leer la fila propia.
        const r = await supabase.from('user_profiles').select('*').eq('id', uid).maybeSingle()
        if (!r.error) return r.data || null
        console.error('[user-profiles.js getMyProfile fallback]:', r.error)
        return null
    }
    console.error('[user-profiles.js getMyProfile]:', error)
    return null
}

// Utility: perform a select that progressively removes unknown columns
async function safeSelect({ table, fields, filters = [], alias = {} }) {
    let cols = [...fields]
    for (let attempt = 0; attempt < 6; attempt++) {
        const selectExpr = cols
            .map(c => alias[c] ? `${alias[c]}:${c}` : c)
            .join(', ')
        let query = supabase.from(table).select(selectExpr)
        for (const f of filters) {
            if (f.type === 'eq') query = query.eq(f.col, f.val)
            else if (f.type === 'in') query = query.in(f.col, f.val)
            else if (f.type === 'or') query = query.or(f.expr)
            else if (f.type === 'limit') query = query.limit(f.val)
        }
        const { data, error } = await query.maybeSingle ? await query.maybeSingle() : await query
        if (!error) return { data, error: null, removed: fields.filter(f => !cols.includes(f)) }
        const msg = error.message || ''
        const m = msg.match(/column\s+([a-zA-Z0-9_.\"]+)\s+does not exist/i)
        if (m) {
            const full = m[1]
            const col = full.split('.').pop()?.replace(/\"/g, '')
            const idx = cols.indexOf(col)
            if (idx !== -1) {
                cols.splice(idx, 1)
                continue
            }
        }
        return { data: null, error }
    }
    return { data: null, error: new Error('safeSelect failed') }
}

export async function getUserProfileById(id) {
    // Perfil propio → fila completa (get_my_profile). Ajeno → sólo columnas públicas.
    const { data: { session } } = await supabase.auth.getSession()
    if (session?.user?.id && session.user.id === id) {
        const mine = await getMyProfile()
        return mine || { id }
    }
    const { data, error } = await queryPublicProfiles(PUBLIC_PROFILE_COLUMNS, (q) => q.eq('id', id).maybeSingle())
    if (error) {
        console.error('[user-profiles.js getUserProfileById] - User Nº:', id, error);
        // Return a minimal object rather than throwing to avoid breaking auth boot
        return { id };
    }
    return data;
}

export async function createUserProfile(data) {
    const { error } = await supabase
        .from('user_profiles')
        .insert([data]);
    if (error) {
        console.error('[user-profiles.js createUserProfile]:', error);
        throw new Error(error.message || 'Failed to create user profile');
    }
}

export async function updateUserProfile(id, newData) {
    invalidateMyProfile()
    // Try to update; if backend complains about unknown columns in schema cache, progressively remove them and retry.
    let payload = { ...(newData || {}) }
    for (let attempt = 0; attempt < 3; attempt++) {
        const { error } = await supabase
            .from('user_profiles')
            .update(payload)
            .eq('id', id)

        if (!error) return

        const msg = (error.message || '')
        // Parse `'column_name' column` from PostgREST error
        const m = msg.match(/'([^']+)' column/i)
        if (m && payload && m[1] in payload) {
            // Remove the offending column and retry
            const bad = m[1]
            console.warn('[user-profiles.js] removing unknown column and retrying:', bad)
            const { [bad]: _omit, ...rest } = payload
            payload = rest
            continue
        }
        // If we cannot identify the column, throw the original error
        console.error('[user-profiles.js updateUserProfile] - User Nº:', id, error)
        throw new Error(error.message || 'Failed to update user profile')
    }
    // If we exhausted retries and still not returned, throw
    throw new Error('Failed to update user profile after retries')
}

// Public helpers for reading basic profile info (via view if available)
export async function getPublicProfilesByIds(ids = []) {
    if (!ids.length) return { data: [], error: null }
    return queryPublicProfiles('id, display_name, avatar_url', (q) => q.in('id', ids))
}

export async function getPublicProfile(id) {
    const fields = ['id','display_name','avatar_url','nationality_code','favorite_team','favorite_player','career','bio','linkedin_url','github_url','x_url','instagram_url','featured_achievements']
    return queryPublicProfiles(fields, (q) => q.eq('id', id).maybeSingle())
}

// Busca perfiles públicos por nombre (ya no por email: los mails son privados).
export async function searchPublicProfiles(q, limit = 10) {
    // Sacamos los comodines de LIKE y lo que PostgREST usa como separador.
    const term = (q || '').trim().replace(/[%_*,()\\]/g, ' ').trim()
    if (!term) return { data: [], error: null }
    return queryPublicProfiles('id, display_name, avatar_url', (qb) => qb.ilike('display_name', `%${term}%`).limit(limit))
}

// Update featured achievements for a user (array of achievement codes)
export async function updateFeaturedAchievements(userId, achievementCodes) {
    if (!Array.isArray(achievementCodes) || achievementCodes.length > 3) {
        throw new Error('Featured achievements must be an array of up to 3 codes')
    }
    const { error } = await supabase
        .from('user_profiles')
        .update({ featured_achievements: achievementCodes })
        .eq('id', userId)
    
    if (error) {
        console.error('[user-profiles.js updateFeaturedAchievements]:', error)
        throw new Error(error.message || 'Failed to update featured achievements')
    }
}