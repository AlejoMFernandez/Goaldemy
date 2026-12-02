/**
 * CONFIGURACIÓN DE SUPABASE
 * 
 * Este archivo inicializa el cliente de Supabase que se usa en toda la aplicación.
 * Supabase proporciona:
 * - Base de datos PostgreSQL (tablas: users, games, achievements, etc.)
 * - Autenticación (login, registro, JWT tokens)
 * - Storage (subida de avatares)
 * - Realtime (actualizaciones en tiempo real de chat, logros, etc.)
 * - Row Level Security (RLS) para proteger datos por usuario
 * 
 * Las credenciales se obtienen de variables de entorno (.env) o valores por defecto para desarrollo.
 */
import { createClient } from '@supabase/supabase-js';

// Obtiene variables de entorno con fallback a valores de desarrollo
const env = (k, fallback = '') => (import.meta?.env?.[k] ?? fallback);
const SUPABASE_URL = env('VITE_SUPABASE_URL', 'https://pihoijedkkapkilylavn.supabase.co');
const SUPABASE_KEY = env('VITE_SUPABASE_ANON_KEY', 'sb_publishable_cUwYdSgZsU_R3wHzHQi7mA_-pDF8iOt');

// Cliente único de Supabase exportado para toda la app
// flowType: 'pkce' evita que el access_token/refresh_token viajen expuestos
// en la URL tras el login con Google (flujo implicit por defecto) — con PKCE
// vuelve un "?code=" de un solo uso que el SDK intercambia y limpia de la URL.
export const supabase = createClient(SUPABASE_URL, SUPABASE_KEY, {
    auth: {
        flowType: 'pkce',
    },
});
// ── Menos pedidos repetidos al abrir la app ─────────────────────────
// Al arrancar, ~10 lugares preguntan "¿quién soy?" (auth.getUser, que va a la red
// cada vez) casi al mismo tiempo. Se comparte el pedido en vuelo y se recuerda el
// resultado 30 s; cualquier cambio de sesión (login, logout, token nuevo) lo borra.
// Con un jwt explícito no se toca nada. La seguridad no cambia: RLS valida igual.
{
    const auth = supabase.auth
    const original = auth.getUser.bind(auth)
    let cached = null       // { at, value }
    let inflight = null
    auth.getUser = (jwt) => {
        if (jwt) return original(jwt)
        if (cached && Date.now() - cached.at < 30_000) return Promise.resolve(cached.value)
        if (inflight) return inflight
        inflight = original().then((value) => {
            if (!value?.error) cached = { at: Date.now(), value }
            return value
        }).finally(() => { inflight = null })
        return inflight
    }
    auth.onAuthStateChange(() => { cached = null })
}
