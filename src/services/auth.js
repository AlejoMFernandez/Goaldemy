/**
 * SERVICIO DE AUTENTICACIÓN
 * 
 * Maneja todo el flujo de autenticación de usuarios usando Supabase Auth:
 * 
 * ESTADO DEL USUARIO:
 * - Mantiene un objeto "user" reactivo con id, email, email_confirmed_at y perfil extendido
 * - Los componentes se "suscriben" con subscribeToAuthStateChanges() para recibir cambios
 * - Cuando el usuario hace login/logout, todos los observers son notificados automáticamente
 * 
 * PATRÓN OBSERVER:
 * - observers[] = array de funciones callback que se ejecutan cuando cambia el estado
 * - setAuthUserState() notifica a todos los observers cuando hay cambios
 * - Este patrón permite que múltiples componentes reaccionen al login/logout sin prop drilling
 * 
 * FLUJO DE INICIO:
 * 1. loadUserCurrentAuthState() se ejecuta al importar este archivo (línea 15)
 * 2. Verifica si hay un usuario autenticado en Supabase (getUser())
 * 3. Si existe, carga su perfil extendido desde la tabla "users"
 * 4. Resuelve la promesa authReady para indicar que la auth está lista
 * 
 * FUNCIONES PRINCIPALES:
 * - register() - Crear cuenta nueva
 * - login() - Iniciar sesión con email/password
 * - continueWithGoogle() - OAuth con Google
 * - logout() - Cerrar sesión
 * - getAuthUser() - Obtener usuario actual
 * - subscribeToAuthStateChanges() - Suscribirse a cambios de autenticación
 */
import { captchaOptions } from './captcha';
import { supabase } from '../services/supabase';
import { createUserProfile, getUserProfileById, updateUserProfile } from './user-profiles';
import { pushSuccessToast, pushInfoToast, pushErrorToast } from '../stores/notifications';
import { publicOrigin } from './native';

/**
 * TRADUCTOR DE ERRORES DE SUPABASE AUTH
 * Supabase devuelve sus mensajes de error en inglés (ej. "Invalid login credentials").
 * Esta tabla los mapea a mensajes en español que el usuario pueda entender.
 * Si no hay match, se devuelve el mensaje original (mejor mostrar algo que nada).
 */
// Regla de contraseña (igual que Supabase Auth desde el 01/12/2026: 8+ con letras y dígitos).
export const PASSWORD_RULE_TEXT = 'Tu contraseña tiene que tener al menos 8 caracteres, con letras y números.'
export function isStrongPassword(pw) {
    const s = String(pw || '')
    return s.length >= 8 && /[A-Za-z]/.test(s) && /\d/.test(s)
}

const AUTH_ERROR_TRANSLATIONS = [
    { match: /invalid login credentials/i, es: 'El email o la contraseña son incorrectos.' },
    { match: /email not confirmed/i, es: 'Necesitás confirmar tu email antes de ingresar.' },
    { match: /user already registered/i, es: 'Ya existe una cuenta con ese email. Iniciá sesión o recuperá tu contraseña.' },
    { match: /password should be at least/i, es: 'La contraseña debe tener al menos 8 caracteres, con letras y números.' },
    { match: /password should contain at least one character/i, es: 'La contraseña tiene que tener letras y números.' },
    { match: /weak.?password|password is known to be weak/i, es: 'Esa contraseña es muy fácil de adivinar. Probá con otra.' },
    { match: /unable to validate email address/i, es: 'El email ingresado no es válido.' },
    { match: /signup requires a valid password/i, es: 'Ingresá una contraseña válida.' },
    { match: /email rate limit exceeded/i, es: 'Se enviaron demasiados correos. Esperá unos minutos e intentá de nuevo.' },
    { match: /for security purposes.*after (\d+) seconds?/i, es: (m) => `Por seguridad, esperá ${m[1]} segundos antes de volver a intentar.` },
    { match: /token has expired or is invalid/i, es: 'El enlace expiró o no es válido. Solicitá uno nuevo.' },
    { match: /new password should be different/i, es: 'La nueva contraseña debe ser diferente a la anterior.' },
    { match: /user not found/i, es: 'No encontramos ninguna cuenta registrada con ese email.' },
    { match: /captcha/i, es: 'No pudimos verificar que no seas un bot. Esperá un segundo y probá de nuevo.' },
    { match: /failed to fetch|network/i, es: 'Problema de conexión. Revisá tu internet e intentá de nuevo.' },
];

export function translateAuthError(message) {
    const msg = message || '';
    for (const rule of AUTH_ERROR_TRANSLATIONS) {
        const m = msg.match(rule.match);
        if (m) return typeof rule.es === 'function' ? rule.es(m) : rule.es;
    }
    return msg || 'Ocurrió un error inesperado. Intentá de nuevo.';
}

// Estado global del usuario autenticado (reactivo mediante observers)
let user = {
    id: null,
    email: null,
    email_confirmed_at: null,
}

// Array de funciones callback que se ejecutan cuando cambia el estado de auth
let observers = [];

// Promesa que se resuelve cuando la autenticación inicial está lista
let readyResolved = false;
let resolveReady;
export const authReady = new Promise((resolve) => { resolveReady = resolve; });

// INICIO AUTOMÁTICO: Cargar estado actual del usuario al importar este módulo
loadUserCurrentAuthState();

/**
 * Carga el estado actual de autenticación desde Supabase
 * Se ejecuta automáticamente al iniciar la app
 */
async function loadUserCurrentAuthState() {
    const { data, error } = await supabase.auth.getUser();
    if (error) {
        console.error('[Auth.vue loadUserCurrentAuthState]:', error);
        // Si el refresh token es inválido, cerrar sesión para limpiar el estado
        try { if (/Invalid Refresh Token/i.test(error.message || '')) await supabase.auth.signOut() } catch {}
        setAuthUserState({ id: null, email: null }, { replace: true });
        if (!readyResolved && resolveReady) { readyResolved = true; resolveReady(true); }
        return;
    }
    const u = data?.user || null;
    if (!u) {
        setAuthUserState({ id: null, email: null, email_confirmed_at: null }, { replace: true });
        if (!readyResolved && resolveReady) { readyResolved = true; resolveReady(true); }
        return;
    }
    setAuthUserState({ id: u.id, email: u.email, email_confirmed_at: u.email_confirmed_at || u.confirmed_at || null }, { replace: true });
    loadExtendedProfile(); // Cargar datos adicionales del perfil desde tabla "users"
    if (!readyResolved && resolveReady) { readyResolved = true; resolveReady(true); }
}

/**
 * Carga datos extendidos del perfil del usuario desde la tabla "users"
 * Incluye: display_name, avatar_url, nationality_code, favorite_team, etc.
 */
// ── Nombre elegido al registrarse ──
// Antes el signUp no mandaba el nombre en los metadatos: el trigger handle_new_user creaba
// el perfil con la parte del mail antes de la @ y el insert del cliente fallaba (fila ya
// existente, o sin sesión hasta confirmar el mail). Resultado: el usuario nuevo no veía su
// nombre. Ahora va en los metadatos y, además, se guarda acá hasta poder escribirlo.
const PENDING_NAME_KEY = 'fulvo:pending_profile'
function savePendingProfile(email, data) {
    try { localStorage.setItem(PENDING_NAME_KEY, JSON.stringify({ email: String(email || '').toLowerCase(), data })) } catch {}
}
function readPendingProfile(email) {
    try {
        const raw = JSON.parse(localStorage.getItem(PENDING_NAME_KEY) || 'null')
        return raw && raw.email === String(email || '').toLowerCase() ? (raw.data || null) : null
    } catch { return null }
}
const emailPrefix = (email) => String(email || '').split('@')[0]
/** Nombre a mostrar: el del perfil, el de los metadatos del alta o, último recurso, el del mail. */
export function displayNameFor(u) {
    const n = String(u?.display_name || '').trim()
    if (n) return n
    const meta = String(u?.user_metadata?.display_name || u?.user_metadata?.username || '').trim()
    return meta || emailPrefix(u?.email) || 'Jugador'
}

async function loadExtendedProfile() {
    if (user.id === null) return;
    try {
        let metaName = ''
        try { const { data } = await supabase.auth.getUser(); metaName = String(data?.user?.user_metadata?.display_name || '').trim() } catch {}
        const pending = readPendingProfile(user.email)
        const chosen = String(pending?.display_name || metaName || '').trim()
        let profile = await getUserProfileById(user.id)
        if (!profile || !profile.email) {
            try {
                await createUserProfile({ id: user.id, email: user.email, display_name: chosen || emailPrefix(user.email) || 'Usuario', ...(pending ? { ...pending, display_name: chosen || pending.display_name } : {}) })
            } catch {}
            profile = await getUserProfileById(user.id).catch(() => null)
        }
        // Perfil creado por el trigger con el nombre del mail (o vacío) y el usuario había
        // elegido otro: se escribe el elegido (y los datos del alta que falten).
        if (profile && chosen) {
            const current = String(profile.display_name || '').trim()
            if (!current || current === emailPrefix(user.email)) {
                const patch = { display_name: chosen }
                for (const k of ['nationality_code', 'favorite_team', 'favorite_player']) if (pending?.[k] && !profile[k]) patch[k] = pending[k]
                try { await updateUserProfile(user.id, patch); profile = { ...profile, ...patch } } catch {}
            }
        }
        if (profile && chosen && String(profile.display_name || '').trim() === chosen) { try { localStorage.removeItem(PENDING_NAME_KEY) } catch {} }
        if (profile) setAuthUserState(profile)
    } catch (e) {
        console.warn('[auth.js] loadExtendedProfile failed, continuing with base user')
    }
}

/**
 * REGISTRO: Crear nueva cuenta de usuario
 * @param {string} email - Email del usuario
 * @param {string} password - Contraseña (mínimo 6 caracteres por defecto de Supabase)
 * @param {Object} profileData - Datos adicionales del perfil (display_name, nationality_code, etc.)
 * @returns {Object} { user, session, requiresConfirmation }
 */
export async function register(email, password, profileData = {}, captchaToken = null) {
    try {
        const allowed = ['display_name','bio','career','avatar_url','nationality_code','favorite_team','favorite_player']
        const extra = Object.fromEntries(Object.entries(profileData || {}).filter(([k, v]) => allowed.includes(k) && v != null && v !== ''))
        // El nombre viaja en los metadatos: el trigger handle_new_user lo copia al perfil
        // (supabase/patch-fix-profiles.sql). Y queda guardado por si hay que escribirlo después.
        if (extra.display_name) savePendingProfile(email, extra)
        const { data, error } = await supabase.auth.signUp({
            email,
            password,
            options: {
                emailRedirectTo: `${publicOrigin()}/login?confirmed=1`,
                data: extra.display_name ? { display_name: extra.display_name } : undefined,
                ...captchaOptions(captchaToken),
            }
        });

        if (error) {
            console.error('[Register.vue register]:', error);
            throw new Error(translateAuthError(error.message));
        }

        const u = data?.user || null;
        // If email confirmation is required, user can be null here
        if (u) {
            setAuthUserState({ id: u.id, email: u.email, email_confirmed_at: u.email_confirmed_at || u.confirmed_at || null }, { replace: true });
            // La fila la crea el trigger handle_new_user (SECURITY DEFINER) con el nombre de los
            // metadatos. Nada de INSERT desde acá: sin sesión (mail sin confirmar) RLS lo rechaza
            // (42501). Con sesión, UPDATE de lo que el trigger no copia; si no, al primer login.
            if (data?.session) { try { await updateUserProfile(u.id, extra) } catch {} }
        } else {
            setAuthUserState({ id: null, email: email, email_confirmed_at: null });
        }

        // If email not confirmed, proactively resend verification and sign out to enforce flow
        const isConfirmed = !!(data?.user?.email_confirmed_at || data?.user?.confirmed_at);
        if (!isConfirmed) {
            // (El signUp ya manda el mail de confirmación; no se reenvía acá:
            // con CAPTCHA activo el token es de un solo uso y el reenvío fallaría.)
            try { await supabase.auth.signOut(); } catch {}
        }

        return { user: data?.user || null, session: data?.session || null, requiresConfirmation: !isConfirmed };

    } catch (error) {
        console.error('[Register.vue register]:', error);
        throw new Error(translateAuthError(error?.message));
    }
}

/**
 * LOGIN: Iniciar sesión con email y contraseña
 * Verifica que el email esté confirmado antes de permitir el acceso
 * @param {string} email
 * @param {string} password
 */
export async function login(email, password, captchaToken = null) {
    const { data, error } = await supabase.auth.signInWithPassword({
        email,
        password,
        options: captchaOptions(captchaToken),
    });

    if (error) {
        console.error('[Login.vue login]:', error);
        const friendly = translateAuthError(error.message);
        try { pushErrorToast(friendly); } catch {}
        throw new Error(friendly);
    }

    const u = data?.user || null;
    if (u) {
        const confirmed = !!(u.email_confirmed_at || u.confirmed_at);
        if (!confirmed) {
            try { await supabase.auth.signOut(); } catch {}
            setAuthUserState({ id: null, email: null, email_confirmed_at: null }, { replace: true });
            try { pushInfoToast('Necesitás confirmar tu email antes de ingresar'); } catch {}
            throw new Error('Necesitás confirmar tu email antes de ingresar');
        }
        setAuthUserState({ id: u.id, email: u.email, email_confirmed_at: u.email_confirmed_at || u.confirmed_at || null }, { replace: true });
        loadExtendedProfile();
        try { pushSuccessToast('Sesión iniciada'); } catch {}
    } else {
        setAuthUserState({ id: null, email: null, email_confirmed_at: null }, { replace: true });
    }
}

/**
 * OAUTH GOOGLE: Iniciar sesión/registro con cuenta de Google
 * Redirige automáticamente al flujo de OAuth de Google
 * @param {string} redirectPath - Ruta a donde volver después del login
 */
export async function continueWithGoogle(redirectPath = '/profile') {
    try {
        // Nota: En web, este método redirige automáticamente al proveedor
        const { data, error } = await supabase.auth.signInWithOAuth({
            provider: 'google',
            options: {
                redirectTo: `${window.location.origin}${redirectPath}`,
                queryParams: { prompt: 'select_account' }
            }
        });
        if (error) {
            console.error('[auth.js continueWithGoogle]:', error);
            const friendly = translateAuthError(error.message);
            try { pushErrorToast(friendly); } catch {}
            throw new Error(friendly);
        }
        try { pushInfoToast('Redirigiendo a Google…'); } catch {}
        return data;
    } catch (e) {
        // Ya se notificó con toast arriba si es un error de Supabase
        throw e;
    }
}

/**
 * LOGOUT: Cerrar sesión del usuario
 * Limpia el estado local y cierra la sesión en Supabase
 */
export async function logout() {
    // Push: este celu deja de recibir avisos de esta cuenta (no-op en web).
    try { await (await import('./push')).forgetDeviceToken(); } catch {}
    // Compras (RevenueCat): desvincula este celu de la cuenta (no-op en web).
    try { await (await import('./iap')).iapLogout(); } catch {}
    supabase.auth.signOut();

    setAuthUserState({
        id: null,
        email: null,
        email_confirmed_at: null,
    }, { replace: true });
    try { pushInfoToast('Cerraste sesión'); } catch {}
}

// Enviar email de reseteo de contraseña
export async function resetPasswordForEmail(email, captchaToken = null) {
    const { error } = await supabase.auth.resetPasswordForEmail(email, {
        redirectTo: publicOrigin() + '/reset-password',
        ...captchaOptions(captchaToken),
    })
    if (error) {
        console.error('[auth.js resetPasswordForEmail]:', error)
        const friendly = /invalid/i.test(error.message || '')
            ? 'No encontramos ninguna cuenta registrada con ese email'
            : translateAuthError(error.message)
        try { pushErrorToast(friendly) } catch {}
        throw new Error(friendly)
    }
    try { pushSuccessToast('Te enviamos un email para recuperar tu contraseña') } catch {}
}

// Completar cambio de contraseña cuando el usuario vuelve desde el email (opcional)
export async function updatePassword(newPassword) {
    const { error } = await supabase.auth.updateUser({ password: newPassword })
    if (error) {
        console.error('[auth.js updatePassword]:', error)
        const friendly = translateAuthError(error.message)
        try { pushErrorToast(friendly) } catch {}
        throw new Error(friendly)
    }
    try { pushSuccessToast('Contraseña actualizada') } catch {}
}

export async function updateAuthUserData(data) {
    try {
        await updateUserProfile(user.id, data);
        setAuthUserState(data);
        try { pushSuccessToast('Perfil actualizado') } catch {}
    } catch (error) {
        console.error('[auth.js updateAuthUserData]:', error);
        try { pushErrorToast(error?.message || 'No se pudo actualizar tu perfil') } catch {}
        throw error;
    }
}

// Reenviar email de verificación de cuenta
export async function resendVerificationEmail(email, captchaToken = null) {
    try {
        const { data, error } = await supabase.auth.resend({
            type: 'signup',
            email,
            options: captchaOptions(captchaToken),
        });
        if (error) throw error;
        try { pushSuccessToast('Te enviamos nuevamente el correo de verificación'); } catch {}
        return data;
    } catch (e) {
        console.error('[auth.js resendVerificationEmail]:', e);
        const friendly = translateAuthError(e?.message);
        try { pushErrorToast(friendly); } catch {}
        throw new Error(friendly);
    }
}

/**
 * PATRÓN OBSERVER: Funciones para suscribirse a cambios de autenticación
 */

/**
 * Suscribe un callback para recibir notificaciones cuando cambie el estado de auth
 * @param {Function} callback - Función que recibe el objeto user actualizado
 * @returns {Function} Función para cancelar la suscripción
 * 
 * Ejemplo de uso:
 *   const unsubscribe = subscribeToAuthStateChanges((user) => {
 *     console.log('Usuario actualizado:', user)
 *   })
 *   // Cancelar suscripción:
 *   unsubscribe()
 */
export function subscribeToAuthStateChanges(callback) {
    observers.push(callback);
    notify(callback);

    return () => {
        observers = observers.filter(obs => obs !== callback);
    };
}

function notify(callback) {
    callback({...user});
}

function notifyAll() {
    observers.forEach(notify);
}

/**
 * Actualiza el estado del usuario y notifica a todos los observers
 * @param {Object} newState - Nuevos datos del usuario
 * @param {Object} opts - Opciones { replace: boolean }
 *   - replace: true = reemplaza todo el objeto user (usado en login/logout)
 *   - replace: false = hace merge con el estado actual (usado para updates parciales)
 */
function setAuthUserState(newState, opts = {}){
    const { replace = false } = opts || {}
    // If replacing or switching to a different user id, reset to a clean base first
    const isIdChange = Object.prototype.hasOwnProperty.call(newState, 'id') && newState.id !== user.id
    if (replace || isIdChange) {
        user = { id: null, email: null, email_confirmed_at: null }
    }
    user = {
        ...user,
        ...newState
    };
    notifyAll();
}

/**
 * Obtiene el usuario actual sin suscribirse a cambios
 * Útil para acceder al usuario de forma puntual sin crear una suscripción reactiva
 * @returns {Object} Copia del objeto user actual
 */
export function getAuthUser() {
    return { ...user };
}

/**
 * LISTENER DE SUPABASE: Sincroniza cambios de sesión
 * Escucha eventos de Supabase (SIGNED_IN, SIGNED_OUT, TOKEN_REFRESHED, etc.)
 * y actualiza el estado local automáticamente
 */
try {
    const { data: authListener } = supabase.auth.onAuthStateChange((_event, session) => {
        const u = session?.user || null;
        // Sign in with Apple (web): guardar el token para revocarlo si borra la cuenta.
        if (_event === 'SIGNED_IN' && session?.provider_refresh_token && u?.app_metadata?.provider === 'apple') {
            import('./apple-token').then(m => m.maybeSaveAppleWebToken(session)).catch(() => {});
        }
        if (u) {
            setAuthUserState({ id: u.id, email: u.email, email_confirmed_at: u.email_confirmed_at || u.confirmed_at || null }, { replace: true });
            loadExtendedProfile();
        } else {
            setAuthUserState({ id: null, email: null, email_confirmed_at: null }, { replace: true });
        }
    });
    // Nota: en dev HMR esta suscripción se reemplaza; no requiere limpieza manual aquí
} catch {}