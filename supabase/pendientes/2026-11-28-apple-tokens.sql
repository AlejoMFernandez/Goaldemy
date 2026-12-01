-- ════════════════════════════════════════════════════════════════════
--  2026-11-28 — apple_auth_tokens: refresh token de Sign in with Apple
-- ════════════════════════════════════════════════════════════════════
--  QUÉ: una fila por usuario que entró con Apple, con el refresh token
--      CIFRADO (AES-GCM, clave en el secret APPLE_TOKEN_ENC_KEY de las Edge
--      Functions; la base nunca ve el token en claro) y el client_id con el
--      que se emitió. Lo escribe la Edge Function apple-token y lo lee
--      delete-account para revocarlo en appleid.apple.com/auth/revoke.
--
--  POR QUÉ: Apple exige revocar el token de Sign in with Apple cuando el
--      usuario borra la cuenta. Para revocar hace falta un refresh/access
--      token, y el authorization code que da el login vence a los 5 minutos.
--
--  SEGURIDAD: RLS activado y SIN políticas; sin permisos para anon ni
--      authenticated. Sólo service_role (las Edge Functions) la toca.
--
--  RIESGO: Nulo para lo existente (tabla nueva).
--  DEPENDE DE: nada. ON DELETE CASCADE con auth.users.
-- ════════════════════════════════════════════════════════════════════

BEGIN;

CREATE TABLE IF NOT EXISTS public.apple_auth_tokens (
  user_id       UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  client_id     TEXT NOT NULL,
  refresh_token TEXT NOT NULL,            -- "v1:<iv>:<cifrado>" (base64)
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.apple_auth_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.apple_auth_tokens FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.apple_auth_tokens TO service_role;

COMMIT;

-- Verificación:
-- SELECT has_table_privilege('authenticated', 'public.apple_auth_tokens', 'SELECT');  -- false

-- ─── ROLLBACK ───────────────────────────────────────────────────────
-- (Ojo: sin esta tabla, los usuarios de Apple que borren la cuenta quedan sin revocar.)
-- BEGIN;
--   DROP TABLE IF EXISTS public.apple_auth_tokens;
-- COMMIT;
