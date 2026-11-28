-- ════════════════════════════════════════════════════════════════════════
--  PUSH NOTIFICATIONS (app nativa) — 2026-11-28 — rama feat/tiendas-nativo
-- ════════════════════════════════════════════════════════════════════════
--  QUÉ:
--   1) device_tokens       → tokens FCM de cada celu (RLS: cada usuario sólo los suyos)
--   2) push_preferences    → switches por tipo en Ajustes (RLS: sólo los tuyos)
--   3) push_log            → no mandar el mismo tipo dos veces el mismo día (sólo service_role)
--   4) push_rank_snapshot  → último puesto semanal visto, para "te pasaron en el ranking"
--   5) RPC para la app:     register_device_token(), unregister_device_token()
--   6) RPC para el server:  get_push_tokens(), get_streak_risk_push_targets(),
--                           get_chest_ready_push_targets(), get_ranking_passed_push_targets(),
--                           mark_push_sent()  (sólo service_role → edge function send-push)
--  POR QUÉ: Apple/Google + retención (racha, sobre del día, ranking).
--  RIESGO: bajo. Todo es nuevo; no toca tablas existentes (sólo las lee).
--  DEPENDE DE: public.app_today() (existe en prod), user_profiles, user_daily_claims, xp_events.
--  IDEMPOTENTE: sí. Transaccional. ROLLBACK: bloque comentado al final.
--  NO APLICAR sin aprobación de Alejo. Probar en staging primero.
-- ════════════════════════════════════════════════════════════════════════
BEGIN;

-- ── 1) Tokens de dispositivo ──────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.device_tokens (
  id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id      UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  token        TEXT NOT NULL UNIQUE CHECK (length(token) BETWEEN 20 AND 4096),
  platform     TEXT NOT NULL CHECK (platform IN ('android', 'ios', 'web')),
  app_version  TEXT,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS device_tokens_user_idx ON public.device_tokens (user_id);

ALTER TABLE public.device_tokens ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users read own device tokens" ON public.device_tokens;
CREATE POLICY "Users read own device tokens" ON public.device_tokens
  FOR SELECT TO authenticated USING (user_id = auth.uid());
DROP POLICY IF EXISTS "Users delete own device tokens" ON public.device_tokens;
CREATE POLICY "Users delete own device tokens" ON public.device_tokens
  FOR DELETE TO authenticated USING (user_id = auth.uid());
-- Sin INSERT/UPDATE directos: se escribe por register_device_token() (un mismo
-- celu puede cambiar de cuenta y el token tiene que pasar de un usuario al otro).
REVOKE ALL ON public.device_tokens FROM anon;
GRANT SELECT, DELETE ON public.device_tokens TO authenticated;

-- ── 2) Preferencias por tipo ──────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.push_preferences (
  user_id        UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  streak_risk    BOOLEAN NOT NULL DEFAULT true,
  chest_ready    BOOLEAN NOT NULL DEFAULT true,
  ranking_passed BOOLEAN NOT NULL DEFAULT true,
  updated_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.push_preferences ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users read own push prefs" ON public.push_preferences;
CREATE POLICY "Users read own push prefs" ON public.push_preferences
  FOR SELECT TO authenticated USING (user_id = auth.uid());
DROP POLICY IF EXISTS "Users insert own push prefs" ON public.push_preferences;
CREATE POLICY "Users insert own push prefs" ON public.push_preferences
  FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS "Users update own push prefs" ON public.push_preferences;
CREATE POLICY "Users update own push prefs" ON public.push_preferences
  FOR UPDATE TO authenticated USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());
REVOKE ALL ON public.push_preferences FROM anon;
GRANT SELECT, INSERT, UPDATE ON public.push_preferences TO authenticated;

-- ── 3) Log de envíos (sólo service_role) ──────────────────────────────────
CREATE TABLE IF NOT EXISTS public.push_log (
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  kind    TEXT NOT NULL,
  day_key DATE NOT NULL,
  sent_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, kind, day_key)
);
ALTER TABLE public.push_log ENABLE ROW LEVEL SECURITY; -- sin políticas: nadie salvo service_role
REVOKE ALL ON public.push_log FROM anon, authenticated;

-- ── 4) Último puesto semanal visto (sólo service_role) ────────────────────
CREATE TABLE IF NOT EXISTS public.push_rank_snapshot (
  user_id    UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  week_start DATE NOT NULL,
  rank       INTEGER NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.push_rank_snapshot ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.push_rank_snapshot FROM anon, authenticated;

-- ── 5) RPC de la app ──────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.register_device_token(p_token TEXT, p_platform TEXT, p_app_version TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE uid UUID := auth.uid();
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'No autenticado' USING ERRCODE = '42501'; END IF;
  IF p_token IS NULL OR length(p_token) NOT BETWEEN 20 AND 4096 THEN RAISE EXCEPTION 'Token inválido'; END IF;
  IF p_platform NOT IN ('android', 'ios', 'web') THEN RAISE EXCEPTION 'Plataforma inválida'; END IF;

  INSERT INTO public.device_tokens (user_id, token, platform, app_version)
  VALUES (uid, p_token, p_platform, left(p_app_version, 40))
  ON CONFLICT (token) DO UPDATE
    SET user_id = EXCLUDED.user_id,          -- el celu cambió de cuenta: el token pasa al usuario actual
        platform = EXCLUDED.platform,
        app_version = EXCLUDED.app_version,
        last_seen_at = now();

  -- Tope: 10 dispositivos por usuario (se borran los más viejos).
  DELETE FROM public.device_tokens d
  WHERE d.user_id = uid
    AND d.id NOT IN (SELECT id FROM public.device_tokens WHERE user_id = uid ORDER BY last_seen_at DESC LIMIT 10);
END$$;

CREATE OR REPLACE FUNCTION public.unregister_device_token(p_token TEXT)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  DELETE FROM public.device_tokens WHERE token = p_token AND user_id = auth.uid();
$$;

REVOKE ALL ON FUNCTION public.register_device_token(TEXT, TEXT, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.unregister_device_token(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_device_token(TEXT, TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unregister_device_token(TEXT) TO authenticated;

-- ── 6) RPC del servidor (sólo service_role) ───────────────────────────────

-- Tokens de una lista de usuarios, respetando el switch del tipo y el log del día.
CREATE OR REPLACE FUNCTION public.get_push_tokens(p_user_ids UUID[], p_kind TEXT)
RETURNS TABLE (user_id UUID, token TEXT, platform TEXT)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT d.user_id, d.token, d.platform
  FROM public.device_tokens d
  LEFT JOIN public.push_preferences p ON p.user_id = d.user_id
  WHERE d.user_id = ANY (p_user_ids)
    AND CASE p_kind
          WHEN 'streak_risk'    THEN COALESCE(p.streak_risk, true)
          WHEN 'chest_ready'    THEN COALESCE(p.chest_ready, true)
          WHEN 'ranking_passed' THEN COALESCE(p.ranking_passed, true)
          ELSE true
        END
    AND NOT EXISTS (
      SELECT 1 FROM public.push_log l
      WHERE l.user_id = d.user_id AND l.kind = p_kind AND l.day_key = public.app_today()
    );
$$;

-- Racha en peligro: jugaron ayer, todavía no hoy, racha de 2+ días y tienen celu registrado.
CREATE OR REPLACE FUNCTION public.get_streak_risk_push_targets()
RETURNS TABLE (user_id UUID, display_name TEXT, daily_streak INTEGER)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p.id, p.display_name, p.daily_streak
  FROM public.user_profiles p
  WHERE p.last_activity_date = public.app_today() - 1
    AND COALESCE(p.daily_streak, 0) >= 2
    AND EXISTS (SELECT 1 FROM public.device_tokens d WHERE d.user_id = p.id);
$$;

-- Sobre del día listo: activos en los últimos 7 días, con celu, y hoy no abrieron el sobre.
CREATE OR REPLACE FUNCTION public.get_chest_ready_push_targets()
RETURNS TABLE (user_id UUID, display_name TEXT)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p.id, p.display_name
  FROM public.user_profiles p
  WHERE p.last_activity_date >= public.app_today() - 7
    AND EXISTS (SELECT 1 FROM public.device_tokens d WHERE d.user_id = p.id)
    AND NOT EXISTS (
      SELECT 1 FROM public.user_daily_claims c
      WHERE c.user_id = p.id AND c.day = public.app_today() AND c.kind = 'daily'
    );
$$;

-- Te pasaron en el ranking semanal (mismo criterio que get_leaderboard('weekly')).
-- Compara el puesto actual con el último visto esta semana; devuelve a los que
-- bajaron (sólo si estaban en el top 100) y actualiza la foto.
CREATE OR REPLACE FUNCTION public.get_ranking_passed_push_targets()
RETURNS TABLE (user_id UUID, old_rank INTEGER, new_rank INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE v_week DATE := date_trunc('week', now())::date;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS _push_ranks (user_id UUID PRIMARY KEY, rank INTEGER) ON COMMIT DROP;
  TRUNCATE _push_ranks;
  INSERT INTO _push_ranks (user_id, rank)
  SELECT t.user_id, (dense_rank() OVER (ORDER BY t.xp DESC))::int
  FROM (
    SELECT e.user_id, SUM(e.amount) AS xp
    FROM public.xp_events e
    WHERE e.created_at >= date_trunc('week', now())
    GROUP BY e.user_id
  ) t;

  RETURN QUERY
  SELECT r.user_id, s.rank, r.rank
  FROM _push_ranks r
  JOIN public.push_rank_snapshot s ON s.user_id = r.user_id AND s.week_start = v_week
  WHERE r.rank > s.rank
    AND s.rank <= 100
    AND EXISTS (SELECT 1 FROM public.device_tokens d WHERE d.user_id = r.user_id);

  -- Foto nueva (sólo de quienes tienen celu registrado: no hace falta del resto).
  INSERT INTO public.push_rank_snapshot (user_id, week_start, rank, updated_at)
  SELECT r.user_id, v_week, r.rank, now()
  FROM _push_ranks r
  WHERE EXISTS (SELECT 1 FROM public.device_tokens d WHERE d.user_id = r.user_id)
  ON CONFLICT ON CONSTRAINT push_rank_snapshot_pkey DO UPDATE
    SET week_start = EXCLUDED.week_start, rank = EXCLUDED.rank, updated_at = now();
END$$;

-- Marca como enviados (dedupe por día y tipo).
CREATE OR REPLACE FUNCTION public.mark_push_sent(p_user_ids UUID[], p_kind TEXT)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  INSERT INTO public.push_log (user_id, kind, day_key)
  SELECT u, p_kind, public.app_today() FROM unnest(p_user_ids) AS u
  ON CONFLICT DO NOTHING;
$$;

REVOKE ALL ON FUNCTION public.get_push_tokens(UUID[], TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_streak_risk_push_targets() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_chest_ready_push_targets() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_ranking_passed_push_targets() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.mark_push_sent(UUID[], TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_push_tokens(UUID[], TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_streak_risk_push_targets() TO service_role;
GRANT EXECUTE ON FUNCTION public.get_chest_ready_push_targets() TO service_role;
GRANT EXECUTE ON FUNCTION public.get_ranking_passed_push_targets() TO service_role;
GRANT EXECUTE ON FUNCTION public.mark_push_sent(UUID[], TEXT) TO service_role;

COMMIT;

-- ─── (OPCIONAL) Disparos automáticos con pg_cron + pg_net ─────────────────
-- Requiere pg_cron y pg_net, y la edge function send-push deployada con sus
-- secrets (ver docs/relanzamiento/TIENDAS.md). Completá <PROJECT_REF> y
-- <CRON_SECRET> y descomentá. Horarios en UTC (ART = UTC-3).
--
-- -- Sobre del día: 18:00 ART
-- SELECT cron.schedule('push-chest-ready', '0 21 * * *', $$
--   SELECT net.http_post(
--     url := 'https://<PROJECT_REF>.supabase.co/functions/v1/send-push',
--     headers := jsonb_build_object('Content-Type','application/json','x-goaldemy-cron-secret','<CRON_SECRET>'),
--     body := '{"kind":"chest_ready"}'::jsonb)
-- $$);
-- -- Te pasaron en el ranking: cada 3 horas entre 12 y 24 ART
-- SELECT cron.schedule('push-ranking-passed', '0 15,18,21,0 * * *', $$
--   SELECT net.http_post(
--     url := 'https://<PROJECT_REF>.supabase.co/functions/v1/send-push',
--     headers := jsonb_build_object('Content-Type','application/json','x-goaldemy-cron-secret','<CRON_SECRET>'),
--     body := '{"kind":"ranking_passed"}'::jsonb)
-- $$);
-- -- Racha en peligro: la manda send-streak-reminders (email + push) con su cron de siempre.

-- ─── ROLLBACK ─────────────────────────────────────────────────────────────
-- BEGIN;
-- SELECT cron.unschedule('push-chest-ready');      -- si se programó
-- SELECT cron.unschedule('push-ranking-passed');   -- si se programó
-- DROP FUNCTION IF EXISTS public.mark_push_sent(UUID[], TEXT);
-- DROP FUNCTION IF EXISTS public.get_ranking_passed_push_targets();
-- DROP FUNCTION IF EXISTS public.get_chest_ready_push_targets();
-- DROP FUNCTION IF EXISTS public.get_streak_risk_push_targets();
-- DROP FUNCTION IF EXISTS public.get_push_tokens(UUID[], TEXT);
-- DROP FUNCTION IF EXISTS public.unregister_device_token(TEXT);
-- DROP FUNCTION IF EXISTS public.register_device_token(TEXT, TEXT, TEXT);
-- DROP TABLE IF EXISTS public.push_rank_snapshot;
-- DROP TABLE IF EXISTS public.push_log;
-- DROP TABLE IF EXISTS public.push_preferences;
-- DROP TABLE IF EXISTS public.device_tokens;
-- COMMIT;
