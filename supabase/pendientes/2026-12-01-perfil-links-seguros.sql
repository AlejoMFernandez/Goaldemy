-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — S1 · LINKS DE PERFIL SEGUROS + bug_reports CERRADO
-- ════════════════════════════════════════════════════════════════════
--  PROBLEMA (auditoría 12/2026, secciones b y h):
--   · user_profiles.linkedin_url / github_url / x_url / instagram_url se
--     pintan en <a :href> del perfil. El cliente aceptaba "javascript:…" y
--     cualquiera puede hacer UPDATE directo por REST: XSS al tocar el ícono.
--     Tampoco había topes de largo en display_name / bio / career.
--   · bug_reports: INSERT "with check (true)" → cualquier logueado inserta con
--     cualquier user_id y cualquier url ("javascript:…"), que el panel admin
--     pintaba como link (XSS contra el admin). Sin tope de frecuencia.
--
--  QUÉ HACE:
--   0. Backup en backup_20261201 (políticas de bug_reports, valores de perfil
--      que se van a limpiar, triggers previos).
--   1. public._s1_safe_https(url, dominios[], largo): devuelve la URL si es
--      https:// sin espacios/control, sin usuario:clave, con host en la lista
--      (o subdominio) y largo ≤ tope; si no, NULL.
--   2. Trigger BEFORE INSERT/UPDATE user_profiles_sanitize (todas las vías,
--      cliente o servidor):
--        · redes: https:// y dominio esperado (instagram.com, x.com/twitter.com,
--          linkedin.com, github.com), ≤ 300; si no → NULL.
--        · avatar_url: https:// ≤ 500; si no → NULL.
--        · display_name ≤ 40, bio ≤ 280, career ≤ 80, favoritos ≤ 80
--          (se recortan, no se rechaza: el alta nunca falla por esto) y sin
--          caracteres de control.
--        · nationality_code: 'ar', 'gb-eng'… (si no, NULL).
--   3. Limpieza de filas existentes con valores inválidos (quedan en el backup).
--   4. bug_reports:
--        · INSERT sólo TO authenticated con user_id = auth.uid() (la app no
--          deja reportar sin sesión: ver src/services/feedback.js + la
--          política vieja ya era sólo authenticated).
--        · Trigger BEFORE INSERT: url http(s):// o capacitor:// (app iOS) ≤ 2048
--          (si no, NULL: el reporte entra igual), message ≤ 2000, contact ≤ 200,
--          user_agent ≤ 500, y máximo 10 reportes por hora por usuario.
--        · Se borran las políticas INSERT viejas, cualquiera sea su nombre.
--
--  CLIENTE: la rama seguridad/s1-web ya valida al guardar (safe-url.js) y
--  pinta los links con safeSocialUrl; el panel admin muestra la url como texto
--  salvo que sea una ruta de la propia app. Anda antes y después de este SQL.
--
--  RIESGO: Bajo. Un usuario con un link mal cargado (sin https o de otro
--  dominio) lo pierde (queda en backup_20261201.s1_user_profiles_links).
--  ROLLBACK: bloque comentado al final.
-- ════════════════════════════════════════════════════════════════════

BEGIN;

-- ─── 0. Backup ──────────────────────────────────────────────────────
CREATE SCHEMA IF NOT EXISTS backup_20261201;
REVOKE ALL ON SCHEMA backup_20261201 FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS backup_20261201.s1_bug_reports_policies AS
  SELECT * FROM pg_policies WHERE schemaname = 'public' AND tablename = 'bug_reports';
CREATE TABLE IF NOT EXISTS backup_20261201.s1_perfil_triggers AS
  SELECT t.tgname, c.relname, pg_get_triggerdef(t.oid) AS def
    FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
   WHERE c.relnamespace = 'public'::regnamespace
     AND c.relname IN ('user_profiles', 'bug_reports') AND NOT t.tgisinternal;
CREATE TABLE IF NOT EXISTS backup_20261201.s1_user_profiles_links AS
  SELECT id, display_name, bio, career, favorite_team, favorite_player, nationality_code,
         avatar_url, linkedin_url, github_url, x_url, instagram_url, now() AS backed_up_at
    FROM public.user_profiles
   WHERE coalesce(linkedin_url, '') <> '' OR coalesce(github_url, '') <> ''
      OR coalesce(x_url, '') <> '' OR coalesce(instagram_url, '') <> ''
      OR coalesce(avatar_url, '') <> ''
      OR char_length(coalesce(display_name, '')) > 40 OR char_length(coalesce(bio, '')) > 280
      OR char_length(coalesce(career, '')) > 80 OR coalesce(nationality_code, '') <> '';
DO $$
DECLARE t text;
BEGIN
  FOR t IN SELECT unnest(ARRAY['backup_20261201.s1_bug_reports_policies',
                               'backup_20261201.s1_perfil_triggers',
                               'backup_20261201.s1_user_profiles_links']) LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %s FROM PUBLIC, anon, authenticated', t);
  END LOOP;
END $$;

-- ─── 1. Validador de URLs ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION public._s1_safe_https(p_url text, p_hosts text[] DEFAULT NULL, p_max int DEFAULT 300)
RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = public AS $$
DECLARE
  u text := btrim(coalesce(p_url, ''));
  host text;
  d text;
BEGIN
  IF u = '' OR char_length(u) > p_max THEN RETURN NULL; END IF;
  -- https:// + autoridad sin usuario:clave; nada de espacios ni control.
  IF u !~* '^https://[^/?#@\s]+([/?#][^\s]*)?$' THEN RETURN NULL; END IF;
  IF u ~ '[[:cntrl:]]' THEN RETURN NULL; END IF;
  host := lower(substring(u FROM '^https://([^/?#:]+)'));
  IF host IS NULL OR host = '' THEN RETURN NULL; END IF;
  IF p_hosts IS NULL OR cardinality(p_hosts) = 0 THEN RETURN u; END IF;
  FOREACH d IN ARRAY p_hosts LOOP
    IF host = d OR right(host, char_length(d) + 1) = '.' || d THEN RETURN u; END IF;
  END LOOP;
  RETURN NULL;
END$$;
REVOKE ALL ON FUNCTION public._s1_safe_https(text, text[], int) FROM PUBLIC, anon, authenticated;
-- Lo llama el trigger con el rol del que escribe (función pura, sin datos).
GRANT EXECUTE ON FUNCTION public._s1_safe_https(text, text[], int) TO authenticated, service_role;

-- ─── 2. Trigger de saneamiento del perfil ───────────────────────────
CREATE OR REPLACE FUNCTION public.tg_user_profiles_sanitize()
RETURNS trigger
LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  NEW.instagram_url := public._s1_safe_https(NEW.instagram_url, ARRAY['instagram.com'], 300);
  NEW.x_url         := public._s1_safe_https(NEW.x_url, ARRAY['x.com', 'twitter.com'], 300);
  NEW.linkedin_url  := public._s1_safe_https(NEW.linkedin_url, ARRAY['linkedin.com'], 300);
  NEW.github_url    := public._s1_safe_https(NEW.github_url, ARRAY['github.com'], 300);
  NEW.avatar_url    := public._s1_safe_https(NEW.avatar_url, NULL, 500);

  IF NEW.display_name IS NOT NULL THEN
    NEW.display_name := left(btrim(regexp_replace(NEW.display_name, '[[:cntrl:]]', '', 'g')), 40);
  END IF;
  IF NEW.bio IS NOT NULL THEN
    -- La bio puede tener saltos de línea; el resto del control se va.
    NEW.bio := left(regexp_replace(NEW.bio, '[\x01-\x09\x0b-\x1f\x7f]', '', 'g'), 280);
  END IF;
  IF NEW.career IS NOT NULL THEN
    NEW.career := left(btrim(regexp_replace(NEW.career, '[[:cntrl:]]', '', 'g')), 80);
  END IF;
  IF NEW.favorite_team IS NOT NULL THEN
    NEW.favorite_team := left(regexp_replace(NEW.favorite_team, '[[:cntrl:]]', '', 'g'), 80);
  END IF;
  IF NEW.favorite_player IS NOT NULL THEN
    NEW.favorite_player := left(regexp_replace(NEW.favorite_player, '[[:cntrl:]]', '', 'g'), 80);
  END IF;
  IF NEW.nationality_code IS NOT NULL THEN
    NEW.nationality_code := nullif(lower(btrim(NEW.nationality_code)), '');
    IF NEW.nationality_code !~ '^[a-z]{2}(-[a-z]{2,3})?$' THEN NEW.nationality_code := NULL; END IF;
  END IF;
  RETURN NEW;
END$$;
REVOKE ALL ON FUNCTION public.tg_user_profiles_sanitize() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS user_profiles_sanitize ON public.user_profiles;
CREATE TRIGGER user_profiles_sanitize
  BEFORE INSERT OR UPDATE ON public.user_profiles
  FOR EACH ROW EXECUTE FUNCTION public.tg_user_profiles_sanitize();

-- ─── 3. Limpieza de lo que ya está guardado ─────────────────────────
-- El trigger hace el trabajo: sólo tocamos filas que cambian.
UPDATE public.user_profiles p SET display_name = p.display_name
 WHERE p.instagram_url IS DISTINCT FROM public._s1_safe_https(p.instagram_url, ARRAY['instagram.com'], 300)
    OR p.x_url         IS DISTINCT FROM public._s1_safe_https(p.x_url, ARRAY['x.com', 'twitter.com'], 300)
    OR p.linkedin_url  IS DISTINCT FROM public._s1_safe_https(p.linkedin_url, ARRAY['linkedin.com'], 300)
    OR p.github_url    IS DISTINCT FROM public._s1_safe_https(p.github_url, ARRAY['github.com'], 300)
    OR p.avatar_url    IS DISTINCT FROM public._s1_safe_https(p.avatar_url, NULL, 500)
    OR char_length(coalesce(p.display_name, '')) > 40
    OR char_length(coalesce(p.bio, '')) > 280
    OR char_length(coalesce(p.career, '')) > 80
    OR (p.nationality_code IS NOT NULL AND p.nationality_code !~ '^[a-z]{2}(-[a-z]{2,3})?$');

-- ─── 4. bug_reports ─────────────────────────────────────────────────
DO $$
DECLARE pol record;
BEGIN
  FOR pol IN SELECT policyname FROM pg_policies
              WHERE schemaname = 'public' AND tablename = 'bug_reports' AND cmd = 'INSERT' LOOP
    EXECUTE format('DROP POLICY %I ON public.bug_reports', pol.policyname);
  END LOOP;
END $$;

CREATE POLICY "bug_reports insert own" ON public.bug_reports
  FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

REVOKE INSERT ON public.bug_reports FROM anon;

-- Conteo con SECURITY DEFINER: el usuario no puede leer bug_reports (sólo admin).
-- Sólo cuenta los del propio usuario (auth.uid()): no expone nada ajeno.
CREATE OR REPLACE FUNCTION public._s1_bug_reports_recent()
RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT count(*)::int FROM public.bug_reports
   WHERE user_id = auth.uid() AND created_at > now() - interval '1 hour';
$$;
REVOKE ALL ON FUNCTION public._s1_bug_reports_recent() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._s1_bug_reports_recent() TO authenticated;

-- SIN security definer: necesita ver el rol real (current_user) del que inserta.
CREATE OR REPLACE FUNCTION public.tg_bug_reports_before_insert()
RETURNS trigger
LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  recent int;
BEGIN
  -- Desde el cliente: el reporte es siempre del que lo manda.
  IF current_user IN ('anon', 'authenticated') THEN
    IF auth.uid() IS NULL THEN
      RAISE EXCEPTION 'Tenés que iniciar sesión para reportar' USING ERRCODE = '42501';
    END IF;
    NEW.user_id := auth.uid();
    recent := public._s1_bug_reports_recent();
    IF recent >= 10 THEN
      RAISE EXCEPTION 'Mandaste muchos reportes seguidos: probá de nuevo en un rato' USING ERRCODE = 'P0001';
    END IF;
    NEW.status := 'open';
  END IF;

  NEW.url := btrim(coalesce(NEW.url, ''));
  IF NEW.url = '' OR char_length(NEW.url) > 2048
     OR NEW.url !~* '^(https?|capacitor)://[^\s]+$' OR NEW.url ~ '[[:cntrl:]]' THEN
    NEW.url := NULL;
  END IF;
  NEW.message    := left(coalesce(NEW.message, ''), 2000);
  NEW.contact    := left(NEW.contact, 200);
  NEW.user_agent := left(NEW.user_agent, 500);
  RETURN NEW;
END$$;
REVOKE ALL ON FUNCTION public.tg_bug_reports_before_insert() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS bug_reports_before_insert ON public.bug_reports;
CREATE TRIGGER bug_reports_before_insert
  BEFORE INSERT ON public.bug_reports
  FOR EACH ROW EXECUTE FUNCTION public.tg_bug_reports_before_insert();

CREATE INDEX IF NOT EXISTS idx_bug_reports_user_created ON public.bug_reports (user_id, created_at DESC);

-- Reportes viejos con url peligrosa: se neutralizan (el texto queda en message).
UPDATE public.bug_reports SET url = NULL
 WHERE url IS NOT NULL AND (url !~* '^(https?|capacitor)://[^\s]+$' OR char_length(url) > 2048);

COMMIT;

-- ─── Verificación ───────────────────────────────────────────────────
--   SELECT policyname, cmd, with_check FROM pg_policies WHERE tablename = 'bug_reports';
--   SELECT count(*) FROM public.user_profiles
--    WHERE coalesce(instagram_url, x_url, linkedin_url, github_url, '') !~* '^(https://|$)';  -- 0

-- ─── ROLLBACK ───────────────────────────────────────────────────────
-- BEGIN;
--   DROP TRIGGER IF EXISTS user_profiles_sanitize ON public.user_profiles;
--   DROP FUNCTION IF EXISTS public.tg_user_profiles_sanitize();
--   DROP TRIGGER IF EXISTS bug_reports_before_insert ON public.bug_reports;
--   DROP FUNCTION IF EXISTS public.tg_bug_reports_before_insert();
--   DROP FUNCTION IF EXISTS public._s1_bug_reports_recent();
--   DROP FUNCTION IF EXISTS public._s1_safe_https(text, text[], int);
--   DROP POLICY IF EXISTS "bug_reports insert own" ON public.bug_reports;
--   -- política vieja (ver backup_20261201.s1_bug_reports_policies):
--   CREATE POLICY "bug_reports insert authenticated" ON public.bug_reports
--     FOR INSERT TO authenticated WITH CHECK (true);
--   -- valores de perfil limpiados (sólo si hace falta devolverlos):
--   -- UPDATE public.user_profiles p SET linkedin_url = b.linkedin_url, github_url = b.github_url,
--   --        x_url = b.x_url, instagram_url = b.instagram_url, avatar_url = b.avatar_url,
--   --        display_name = b.display_name, bio = b.bio, career = b.career, nationality_code = b.nationality_code
--   --   FROM backup_20261201.s1_user_profiles_links b WHERE b.id = p.id;   -- (con el trigger ya borrado)
-- COMMIT;
