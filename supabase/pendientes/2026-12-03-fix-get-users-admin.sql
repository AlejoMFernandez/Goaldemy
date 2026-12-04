-- Fix: el panel admin no lista usuarios (y otras 2 RPC rotas encontradas al revisar).
-- APLICADO EN PRODUCCIÓN el 2026-12-03 (las 3 partes). Verificado: admin → Usuarios = 21.
-- get_users_admin() devolvía 400 / 42702 'column reference "id" is ambiguous':
-- en el chequeo de admin (`WHERE id = auth.uid() AND role = 'admin'`) los nombres
-- `id` y `role` chocan con las columnas de salida de RETURNS TABLE (que en plpgsql
-- son variables).
--
-- 1) Columnas calificadas con alias de tabla (no depende de ningún ajuste).
-- 2) Además, `#variable_conflict use_column` como red de seguridad.
--    OJO: `ALTER FUNCTION … SET plpgsql.variable_conflict` / `SET … TO` en el CREATE
--    NO funcionan en Supabase (42501 permission denied to set parameter). La directiva
--    `#variable_conflict` dentro del cuerpo es equivalente y sí está permitida.
-- 3) Detrás del 42702 había un 42804: user_profiles.email y display_name son
--    varchar y la función declara text → casts explícitos.
--
-- Revisadas las demás funciones plpgsql RETURNS TABLE de public, llamándolas como
-- admin: ninguna tiene el problema de nombres ambiguos, pero dos estaban rotas
-- por tipos (ver PARTE B y C al final). get_friends_leaderboard, get_leaderboard,
-- get_user_level, get_user_rank, get_user_xp_by_game y get_my_profile responden 200.
-- purge_ghost_users devuelve integer (no aplica).

CREATE OR REPLACE FUNCTION public.get_users_admin()
RETURNS TABLE(
  id uuid, email text, display_name text, avatar_url text, role text,
  created_at timestamp with time zone, email_confirmed_at timestamp with time zone,
  last_sign_in_at timestamp with time zone
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
#variable_conflict use_column
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.user_profiles up
    WHERE up.id = auth.uid() AND up.role = 'admin'
  ) THEN
    RAISE EXCEPTION 'not_authorized';
  END IF;

  RETURN QUERY
  SELECT p.id, p.email::text, p.display_name::text, p.avatar_url::text, p.role::text, p.created_at,
         u.email_confirmed_at, u.last_sign_in_at
  FROM public.user_profiles p
  JOIN auth.users u ON u.id = p.id
  ORDER BY p.created_at DESC;
END
$function$;

-- ─────────────────────────────────────────────────────────────────────────────
-- PARTE B · admin_list_reports (pestaña Reportes del admin)
--   a) 42883 operator does not exist: bigint = uuid → global_chat_messages.id es
--      bigint y content_reports.message_id es uuid.
--   b) 42804 varchar vs text en reporter_name / reported_name.
-- PARTE C · get_user_max_streak_by_game (perfil): 42804 integer vs bigint en max_streak.
-- Se parchea sobre la definición actual para no reescribir el resto del cuerpo.
DO $$
DECLARE d text; n text;
BEGIN
  SELECT pg_get_functiondef('public.admin_list_reports(text,integer)'::regprocedure) INTO d;
  n := replace(d, 'gc.id = r.message_id', 'gc.id::text = r.message_id::text');
  n := replace(n, 'r.reporter_id, rp.display_name,', 'r.reporter_id, rp.display_name::text,');
  n := replace(n, 'r.reported_user_id, tp.display_name,', 'r.reported_user_id, tp.display_name::text,');
  IF n <> d THEN EXECUTE n; END IF;

  SELECT pg_get_functiondef('public.get_user_max_streak_by_game(uuid)'::regprocedure) INTO d;
  n := replace(d, 'MAX((xe.meta->>''streak'')::integer) AS max_streak',
                  'MAX((xe.meta->>''streak'')::integer)::bigint AS max_streak');
  IF n <> d THEN EXECUTE n; END IF;
END $$;
