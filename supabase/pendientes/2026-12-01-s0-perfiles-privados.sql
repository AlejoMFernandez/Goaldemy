-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — S0 · PERFILES PRIVADOS (cierra la filtración de mails)
-- ════════════════════════════════════════════════════════════════════
--  PROBLEMA (confirmado en prod el 01/12/2026):
--   · user_profiles: política SELECT "using (true)" para todos los roles y
--     GRANT de tabla completo a anon/authenticated → sin login se leen email,
--     role, referred_by, referral_code y last_activity_date de todos.
--   · v_user_profiles: vista del dueño (postgres), SIN security_invoker y con
--     GRANT a anon → expone id + email salteándose RLS.
--   · get_leaderboard (anon puede ejecutarla) devuelve la columna email y usa
--     la parte local del mail como nombre si falta display_name.
--   · user_achievements: SELECT "using (true)" para todos los roles (anon incl.).
--   · plans: SELECT "using (true)" para todos, con stripe_price_id,
--     stripe_price_id_annual y mp_preapproval_plan_id.
--   · anon/authenticated tienen además INSERT/UPDATE/DELETE/TRUNCATE de tabla
--     en plans y user_profiles (RLS frena lo de filas, TRUNCATE no pasa por
--     RLS aunque PostgREST no lo expone). Se limpian.
--
--  QUÉ HACE:
--   0. Backup de políticas, permisos y definiciones en backup_20261201.
--   1. user_profiles: REVOKE de tabla a anon/authenticated y GRANT SELECT por
--      columna sólo de las públicas. Quedan PRIVADAS: email, role,
--      referred_by, referral_code, last_activity_date, direct_messages_sent_count.
--      authenticated conserva INSERT/UPDATE (políticas + triggers de protección
--      siguen igual); anon pierde todo salvo el SELECT por columna.
--   2. get_my_profile(): fila completa propia (SECURITY DEFINER, auth.uid()).
--   3. Vista public_profiles (security_invoker): columnas públicas; bio,
--      carrera, nacionalidad, favoritos y redes sólo si is_public o es tu perfil.
--   4. v_user_profiles: sin permisos para anon/authenticated (la siguen usando
--      funciones SECURITY DEFINER).
--   5. get_leaderboard: misma firma, email siempre NULL y sin derivar el nombre
--      del mail.
--   6. user_achievements: lectura sólo authenticated.
--   7. plans: GRANT por columna sin ids de proveedor + vista plans_public.
--      Las Edge Functions usan service_role y no cambian.
--   8. Políticas que preguntaban "p.role = 'admin'" leyendo user_profiles como
--      el usuario (fallarían sin permiso sobre role) pasan a public._mod_is_admin()
--      (SECURITY DEFINER, ya existe). Las de storage.objects se intentan; si
--      el SQL Editor no es dueño de storage.objects, quedan avisadas (NOTICE)
--      y hay que editarlas desde Storage → Policies (ver abajo).
--   9. generate_referral_code() pasa a SECURITY DEFINER (lee referral_code,
--      que ahora es privado, desde los triggers de alta).
--
--  CLIENTE: la rama seguridad/s0-perfiles ya no pide columnas privadas a la
--  tabla (usa get_my_profile / public_profiles / plans_public con fallback
--  si el SQL todavía no está). Se puede deployar antes o después de este SQL.
--
--  RIESGO: Medio. Cualquier select('*') a user_profiles o plans hecho con la
--  clave publicable falla con "permission denied". Se revisó todo src/.
--  ROLLBACK: bloque comentado al final (usa backup_20261201).
-- ════════════════════════════════════════════════════════════════════

BEGIN;

-- ─── 0. Backup ──────────────────────────────────────────────────────
CREATE SCHEMA IF NOT EXISTS backup_20261201;
REVOKE ALL ON SCHEMA backup_20261201 FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS backup_20261201.policies AS
  SELECT * FROM pg_policies WHERE schemaname IN ('public', 'storage');
CREATE TABLE IF NOT EXISTS backup_20261201.table_grants AS
  SELECT * FROM information_schema.role_table_grants
   WHERE table_schema = 'public' AND grantee IN ('anon', 'authenticated', 'PUBLIC');
CREATE TABLE IF NOT EXISTS backup_20261201.column_grants AS
  SELECT * FROM information_schema.column_privileges
   WHERE table_schema = 'public' AND grantee IN ('anon', 'authenticated', 'PUBLIC')
     AND table_name IN ('user_profiles', 'plans', 'user_achievements');
CREATE TABLE IF NOT EXISTS backup_20261201.functions AS
  SELECT p.proname, pg_get_function_identity_arguments(p.oid) AS args, pg_get_functiondef(p.oid) AS def
    FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN ('get_leaderboard', 'generate_referral_code', '_mod_is_admin');
CREATE TABLE IF NOT EXISTS backup_20261201.views AS
  SELECT 'v_user_profiles'::text AS name, pg_get_viewdef('public.v_user_profiles'::regclass) AS def;
DO $$
DECLARE t text;
BEGIN
  FOR t IN SELECT unnest(ARRAY['backup_20261201.policies','backup_20261201.table_grants',
                               'backup_20261201.column_grants','backup_20261201.functions',
                               'backup_20261201.views']) LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %s FROM PUBLIC, anon, authenticated', t);
  END LOOP;
END $$;

-- ─── 1. user_profiles: permisos por columna ─────────────────────────
REVOKE ALL ON public.user_profiles FROM anon, authenticated;
GRANT INSERT, UPDATE ON public.user_profiles TO authenticated;
GRANT SELECT (
  id, display_name, bio, career, created_at, nationality_code, favorite_team,
  favorite_player, is_public, avatar_url, linkedin_url, github_url, x_url,
  instagram_url, daily_streak, best_daily_streak, featured_achievements,
  equipped_frame, equipped_title, equipped_icon, equipped_banner, equipped_icon_bg
) ON public.user_profiles TO anon, authenticated;

-- ─── 2. Perfil propio completo ──────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_my_profile()
RETURNS SETOF public.user_profiles
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT * FROM public.user_profiles WHERE id = auth.uid();
$$;
REVOKE ALL ON FUNCTION public.get_my_profile() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_profile() TO authenticated;

-- ─── 3. Perfiles públicos ───────────────────────────────────────────
CREATE OR REPLACE VIEW public.public_profiles
WITH (security_invoker = true) AS
SELECT
  p.id, p.display_name, p.avatar_url, p.created_at, p.is_public,
  p.daily_streak, p.best_daily_streak, p.featured_achievements,
  p.equipped_frame, p.equipped_title, p.equipped_icon, p.equipped_banner, p.equipped_icon_bg,
  CASE WHEN p.is_public OR p.id = auth.uid() THEN p.bio              END AS bio,
  CASE WHEN p.is_public OR p.id = auth.uid() THEN p.career           END AS career,
  CASE WHEN p.is_public OR p.id = auth.uid() THEN p.nationality_code END AS nationality_code,
  CASE WHEN p.is_public OR p.id = auth.uid() THEN p.favorite_team    END AS favorite_team,
  CASE WHEN p.is_public OR p.id = auth.uid() THEN p.favorite_player  END AS favorite_player,
  CASE WHEN p.is_public OR p.id = auth.uid() THEN p.linkedin_url     END AS linkedin_url,
  CASE WHEN p.is_public OR p.id = auth.uid() THEN p.github_url       END AS github_url,
  CASE WHEN p.is_public OR p.id = auth.uid() THEN p.x_url            END AS x_url,
  CASE WHEN p.is_public OR p.id = auth.uid() THEN p.instagram_url    END AS instagram_url
FROM public.user_profiles p;
REVOKE ALL ON public.public_profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.public_profiles TO anon, authenticated;

-- ─── 4. Vista vieja con email ───────────────────────────────────────
REVOKE ALL ON public.v_user_profiles FROM PUBLIC, anon, authenticated;

-- ─── 5. Ranking sin mails ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_leaderboard(
  p_period text DEFAULT 'all_time'::text, p_game_id uuid DEFAULT NULL::uuid,
  p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
RETURNS TABLE(user_id uuid, username text, email text, display_name text, avatar_url text,
              xp_total bigint, user_level integer, rank bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
begin
    p_limit := least(greatest(coalesce(p_limit, 50), 1), 200);
    p_offset := greatest(coalesce(p_offset, 0), 0);
    return query
    with gfilter as (
        select id, slug from public.games where id = p_game_id
    ),
    filtered as (
        select e.user_id, e.amount, e.created_at
        from public.xp_events e
        left join gfilter gf on true
        where (
                p_game_id is null
                or e.game_id = p_game_id
                or (e.game_id is null and gf.slug is not null and (e.meta->>'game') = gf.slug)
            )
            and (
                case
                    when lower(p_period) in ('weekly','week') then e.created_at >= date_trunc('week', now())
                    when lower(p_period) in ('monthly','month') then e.created_at >= date_trunc('month', now())
                    else true
                end
            )
    ),
    totals as (
        select f.user_id, sum(f.amount)::bigint as xp_total
        from filtered f
        group by f.user_id
    ),
    all_time_totals as (
        select e.user_id, sum(e.amount)::bigint as xp_global
        from public.xp_events e
        group by e.user_id
    )
    select
        t.user_id,
        null::text as username,
        null::text as email,
        (coalesce(nullif(btrim(p.display_name), ''), 'Jugador'))::text as display_name,
        (p.avatar_url)::text as avatar_url,
        t.xp_total,
        (
          select lt.level from public.level_thresholds lt
          where lt.xp_required <= coalesce(a.xp_global, 0)
          order by lt.level desc
          limit 1
        )::int as user_level,
        dense_rank() over (order by t.xp_total desc) as rank
    from totals t
    left join public.user_profiles p on p.id = t.user_id
    left join all_time_totals a on a.user_id = t.user_id
    order by t.xp_total desc, t.user_id
    limit p_limit offset p_offset;
end$function$;

-- ─── 6. Logros de usuarios: sólo con sesión ─────────────────────────
REVOKE ALL ON public.user_achievements FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.user_achievements FROM authenticated;
DROP POLICY IF EXISTS "Achievements are viewable by authenticated" ON public.user_achievements;
CREATE POLICY "Achievements are viewable by authenticated" ON public.user_achievements
  FOR SELECT TO authenticated USING (true);

-- ─── 7. Planes sin ids de proveedor ─────────────────────────────────
REVOKE ALL ON public.plans FROM anon, authenticated;
GRANT SELECT (
  slug, name, price_ars, price_usd_cents, price_ars_annual, price_usd_cents_annual,
  daily_challenges_per_game, daily_powerups, xp_multiplier, weekly_streak_protectors,
  badge, sort_order
) ON public.plans TO anon, authenticated;

CREATE OR REPLACE VIEW public.plans_public
WITH (security_invoker = true) AS
SELECT slug, name, price_ars, price_usd_cents, price_ars_annual, price_usd_cents_annual,
       daily_challenges_per_game, daily_powerups, xp_multiplier, weekly_streak_protectors,
       badge, sort_order
FROM public.plans;
REVOKE ALL ON public.plans_public FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.plans_public TO anon, authenticated;

-- ─── 8. Políticas de admin que leían role como el usuario ───────────
DO $$
DECLARE
  r record; q text; c text;
  pat text := 'EXISTS \(\s*SELECT 1\s+FROM user_profiles p\s+WHERE \(\(p\.id = auth\.uid\(\)\) AND \(p\.role = ''admin''::text\)\)\)';
BEGIN
  FOR r IN SELECT schemaname, tablename, policyname, qual, with_check FROM pg_policies
            WHERE (coalesce(qual,'') || coalesce(with_check,'')) ~ pat
  LOOP
    q := CASE WHEN r.qual IS NULL THEN NULL ELSE regexp_replace(r.qual, pat, 'public._mod_is_admin()', 'g') END;
    c := CASE WHEN r.with_check IS NULL THEN NULL ELSE regexp_replace(r.with_check, pat, 'public._mod_is_admin()', 'g') END;
    BEGIN
      EXECUTE format('ALTER POLICY %I ON %I.%I%s%s', r.policyname, r.schemaname, r.tablename,
                     CASE WHEN q IS NULL THEN '' ELSE ' USING (' || q || ')' END,
                     CASE WHEN c IS NULL THEN '' ELSE ' WITH CHECK (' || c || ')' END);
      RAISE NOTICE 'Política actualizada: %.% / %', r.schemaname, r.tablename, r.policyname;
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE NOTICE 'SIN PERMISO para %.% / % → editarla desde Storage > Policies reemplazando el EXISTS(...role...) por public._mod_is_admin()',
        r.schemaname, r.tablename, r.policyname;
    END;
  END LOOP;
END $$;
-- storage.objects evalúa _mod_is_admin() como el usuario: necesita EXECUTE.
GRANT EXECUTE ON FUNCTION public._mod_is_admin() TO authenticated;

-- ─── 9. Código de referido desde triggers ───────────────────────────
ALTER FUNCTION public.generate_referral_code() SECURITY DEFINER;
ALTER FUNCTION public.generate_referral_code() SET search_path = public;

COMMIT;

-- ─── Verificación (correr aparte) ──────────────────────────────────
-- SELECT grantee, column_name FROM information_schema.column_privileges
--  WHERE table_schema='public' AND table_name='user_profiles' AND grantee='anon' ORDER BY 2;
-- SELECT schemaname, tablename, policyname FROM pg_policies
--  WHERE (coalesce(qual,'')||coalesce(with_check,'')) ILIKE '%p.role%';   -- debería quedar vacío
-- Sin login: GET /rest/v1/user_profiles?select=email → 401/42501 "permission denied".

-- ─── ROLLBACK (sólo si algo se rompe) ──────────────────────────────
-- BEGIN;
-- GRANT ALL ON public.user_profiles TO anon, authenticated;
-- GRANT ALL ON public.plans TO anon, authenticated;
-- GRANT ALL ON public.user_achievements TO anon, authenticated;
-- GRANT ALL ON public.v_user_profiles TO anon, authenticated;
-- DROP POLICY IF EXISTS "Achievements are viewable by authenticated" ON public.user_achievements;
-- CREATE POLICY "Achievements are viewable by authenticated" ON public.user_achievements FOR SELECT USING (true);
-- DROP VIEW IF EXISTS public.public_profiles; DROP VIEW IF EXISTS public.plans_public;
-- DROP FUNCTION IF EXISTS public.get_my_profile();
-- -- get_leaderboard y generate_referral_code: re-ejecutar backup_20261201.functions.def
-- -- Políticas de admin: re-crear desde backup_20261201.policies (qual / with_check originales).
-- COMMIT;
