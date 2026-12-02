-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — S1 · HIGIENE DE PERMISOS EN LA BASE
-- ════════════════════════════════════════════════════════════════════
--  Sale de docs/auditoria-seguridad-2026-12.md (secciones a, b y c).
--  QUÉ HACE:
--   1. get_users_cosmetic_stats (ejecutable sin login) dejaba ver
--      last_activity_date de cualquier usuario. Misma firma: ahora devuelve
--      la racha ya "efectiva" y last_activity_date sólo como hoy (si la racha
--      sigue viva) o NULL. El cliente (effectiveStreak) sigue funcionando.
--   2. anon pierde EXECUTE en las RPC que ESCRIBEN (claim_*, purchase_*,
--      equip_*, set_*, use_*…). Sin login ya fallaban por auth.uid() NULL;
--      así no dependemos de eso. Las de lectura (get_*) y las utilidades
--      públicas quedan como están (la tienda y el pase se ven sin sesión).
--   3. search_path fijo en las 8 funciones que el Security Advisor marcó.
--   4. anon y authenticated pierden TRUNCATE / REFERENCES / TRIGGER en todas
--      las tablas de public, y anon pierde INSERT / UPDATE / DELETE (ninguna
--      política deja escribir sin sesión).
--   5. connections: el que acepta (user_b) ya no puede reescribir user_a /
--      user_b al actualizar la fila.
--  RIESGO: Bajo. No cambia firmas ni lo que ve un usuario logueado.
--  ROLLBACK: al final.
-- ════════════════════════════════════════════════════════════════════

BEGIN;

CREATE SCHEMA IF NOT EXISTS backup_20261201;
CREATE TABLE IF NOT EXISTS backup_20261201.s1_functions AS
  SELECT p.oid::regprocedure::text AS sig, pg_get_functiondef(p.oid) AS def,
         has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec
    FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f'
     AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e');
ALTER TABLE backup_20261201.s1_functions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON backup_20261201.s1_functions FROM PUBLIC, anon, authenticated;

-- ─── 1. Stats de cosméticos sin última actividad ────────────────────
CREATE OR REPLACE FUNCTION public.get_users_cosmetic_stats(p_user_ids uuid[])
RETURNS TABLE(user_id uuid, level integer, daily_streak integer, last_activity_date date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
  WITH ids AS (
    SELECT DISTINCT u FROM unnest(p_user_ids[1:200]) AS u
  ),
  xp AS (
    SELECT i.u AS uid, COALESCE(SUM(e.amount), 0) AS total
    FROM ids i LEFT JOIN public.xp_events e ON e.user_id = i.u
    GROUP BY i.u
  ),
  st AS (
    SELECT up.id,
           (up.last_activity_date IS NOT NULL
            AND up.last_activity_date >= public.app_today() - 1) AS alive,
           up.daily_streak
      FROM public.user_profiles up
     WHERE up.id IN (SELECT uid FROM xp)
  )
  SELECT
    xp.uid,
    COALESCE(
      (SELECT lt.level FROM public.level_thresholds lt WHERE lt.xp_required <= xp.total ORDER BY lt.level DESC LIMIT 1),
      GREATEST(1, (xp.total / 300)::int + 1)
    )::int,
    CASE WHEN st.alive THEN st.daily_streak ELSE 0 END,
    CASE WHEN st.alive THEN public.app_today() END
  FROM xp LEFT JOIN st ON st.id = xp.uid;
$function$;

-- ─── 2. Sin login, sólo las RPC públicas a propósito ────────────────
DO $$
DECLARE
  r record;
  keep text[] := ARRAY[
    'get_leaderboard', 'get_users_cosmetic_stats', 'get_user_level', 'get_user_xp_by_game',
    'get_user_max_streak_by_game', 'get_plan_badge', 'count_real_users',
    'pass_rewards_month', 'pass_overtime_earned',
    -- utilidades invocador sin efectos (las usan otras funciones/políticas)
    'app_today', '_day_start', '_offer_price', '_level_up_bonus_xp',
    'league_week_start', 'league_week_ts', 'generate_referral_code'
  ];
BEGIN
  FOR r IN
    SELECT p.oid, p.proname FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f'
       AND has_function_privilege('anon', p.oid, 'EXECUTE')
       AND NOT (p.proname = ANY (keep))
       -- Las de lectura (get_*) quedan: la tienda/pase/desafíos se ven sin
       -- login y devuelven catálogo o vacío con auth.uid() NULL.
       AND p.proname NOT LIKE 'get\_%'
       AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', r.oid::regprocedure);
    -- authenticated conserva lo que ya tenía explícito; si dependía de PUBLIC, se lo damos.
    IF r.proname NOT LIKE 'tg\_%' AND r.proname NOT LIKE 'trg\_%' THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.oid::regprocedure);
    END IF;
    RAISE NOTICE 'anon sin EXECUTE: %', r.oid::regprocedure;
  END LOOP;
END $$;

-- ─── 3. search_path fijo ────────────────────────────────────────────
ALTER FUNCTION public.activate_subscription(uuid, text, text, text, timestamptz, timestamptz) SET search_path = public;
ALTER FUNCTION public.activate_subscription(uuid, text, text, text, timestamptz, timestamptz, boolean) SET search_path = public;
ALTER FUNCTION public.app_today() SET search_path = public;
ALTER FUNCTION public._level_up_bonus_xp(integer) SET search_path = public;
ALTER FUNCTION public.use_powerup(text) SET search_path = public;
ALTER FUNCTION public._offer_price(integer) SET search_path = public;
ALTER FUNCTION public._day_start(date) SET search_path = public;
ALTER FUNCTION public.get_user_plan(uuid) SET search_path = public;

-- ─── 4. Permisos de tabla ───────────────────────────────────────────
DO $$
DECLARE t record;
BEGIN
  FOR t IN SELECT c.oid::regclass AS rel FROM pg_class c
            WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
  LOOP
    EXECUTE format('REVOKE TRUNCATE, REFERENCES, TRIGGER ON %s FROM anon, authenticated', t.rel);
    EXECUTE format('REVOKE INSERT, UPDATE, DELETE ON %s FROM anon', t.rel);
  END LOOP;
END $$;

-- ─── 5. connections: no reescribir los participantes ───────────────
CREATE OR REPLACE FUNCTION public.tg_connections_protect_parties()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF current_user NOT IN ('anon', 'authenticated') THEN RETURN NEW; END IF;
  IF NEW.user_a IS DISTINCT FROM OLD.user_a OR NEW.user_b IS DISTINCT FROM OLD.user_b THEN
    RAISE EXCEPTION 'No se pueden cambiar los participantes de una conexión' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.tg_connections_protect_parties() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS connections_protect_parties ON public.connections;
CREATE TRIGGER connections_protect_parties BEFORE UPDATE ON public.connections
  FOR EACH ROW EXECUTE FUNCTION public.tg_connections_protect_parties();

COMMIT;

-- ─── ROLLBACK ───────────────────────────────────────────────────────
-- BEGIN;
-- -- get_users_cosmetic_stats: re-ejecutar la def de backup_20261201.s1_functions.
-- -- EXECUTE a anon: para cada fila con anon_exec = true:
-- --   GRANT EXECUTE ON FUNCTION <sig> TO anon;
-- DROP TRIGGER IF EXISTS connections_protect_parties ON public.connections;
-- DROP FUNCTION IF EXISTS public.tg_connections_protect_parties();
-- -- Permisos de tabla: GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated; (default de Supabase)
-- COMMIT;
