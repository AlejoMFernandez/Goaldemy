-- ============================================================
-- PENDIENTE · NO APLICADO · 2026-11-28 (rama feat/liga-eventos)
-- QUÉ: EVENTO SEMANAL. Un tema por semana ("Semana de arqueros", "Clásicos"…)
--      que da puntos de evento extra en ciertos juegos, con ranking propio y
--      premios por hitos (el último hito = 1 cosmético exclusivo del evento).
-- CÓMO: catálogo en la tabla weekly_events (fechas, juegos, pesos, hitos,
--      exclusivo). Los puntos se calculan desde xp_events del período:
--        puntos = Σ XP × bonus_weight (juegos del evento) + Σ XP × base_weight (resto)
--      Sólo cuenta XP de partidas (xp_events.game_id no nulo). Los puntos de
--      evento NO dan XP ni Fichas por sí mismos: sólo destraban hitos.
-- RPCs: get_active_event() (null si no hay evento activo),
--       claim_event_milestone(p_event_id, p_index) (valida puntos en servidor,
--       una sola vez por hito, entrega Fichas y/o cosmético).
-- SEGURIDAD: tablas con RLS; el usuario no escribe nada directo. Premios sólo en
--      claim_event_milestone (SECURITY DEFINER, idempotente por PK).
-- DEPENDE DE: xp_events, games(slug), user_profiles, cosmetics, user_cosmetics,
--      award_fichas, grant_cosmetic. NO depende de la liga (se aplica sola).
-- IDEMPOTENTE: IF NOT EXISTS / CREATE OR REPLACE / ON CONFLICT.
-- ROLLBACK: bloque comentado al final.
-- ============================================================

BEGIN;

-- ─── 1. Catálogo de eventos ─────────────────────────────────
CREATE TABLE IF NOT EXISTS public.weekly_events (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code               TEXT NOT NULL UNIQUE,
  name               TEXT NOT NULL,
  tagline            TEXT,
  theme              TEXT NOT NULL DEFAULT 'emerald',   -- clave de color en el front (services/weekly-event.js)
  starts_at          TIMESTAMPTZ NOT NULL,
  ends_at            TIMESTAMPTZ NOT NULL,
  game_slugs         TEXT[] NOT NULL DEFAULT '{}',     -- juegos con bonus
  bonus_weight       NUMERIC(4,2) NOT NULL DEFAULT 2,  -- multiplicador en esos juegos
  base_weight        NUMERIC(4,2) NOT NULL DEFAULT 1,  -- multiplicador en el resto (0 = no suman)
  -- Hitos: [{ "points": 300, "fichas": 150 }, …, { "points": 2500, "fichas": 400, "cosmetic": "title_evt_…" }]
  milestones         JSONB NOT NULL DEFAULT '[]'::jsonb,
  exclusive_cosmetic TEXT REFERENCES public.cosmetics(code),
  active             BOOLEAN NOT NULL DEFAULT true,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (ends_at > starts_at)
);
CREATE INDEX IF NOT EXISTS idx_weekly_events_window ON public.weekly_events(starts_at, ends_at) WHERE active;
ALTER TABLE public.weekly_events ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Weekly events public read" ON public.weekly_events;
DROP POLICY IF EXISTS "Weekly events admin write" ON public.weekly_events;
CREATE POLICY "Weekly events public read" ON public.weekly_events FOR SELECT USING (active);
CREATE POLICY "Weekly events admin write" ON public.weekly_events FOR ALL
  USING      (EXISTS (SELECT 1 FROM public.user_profiles p WHERE p.id = auth.uid() AND p.role = 'admin'))
  WITH CHECK (EXISTS (SELECT 1 FROM public.user_profiles p WHERE p.id = auth.uid() AND p.role = 'admin'));

-- ─── 2. Reclamos de hitos ───────────────────────────────────
CREATE TABLE IF NOT EXISTS public.user_event_claims (
  event_id   UUID NOT NULL REFERENCES public.weekly_events(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  milestone  INTEGER NOT NULL,           -- índice (0-based) en weekly_events.milestones
  points     INTEGER NOT NULL,           -- puntos que tenía al reclamar
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (event_id, user_id, milestone)
);
ALTER TABLE public.user_event_claims ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Event claims read own" ON public.user_event_claims;
CREATE POLICY "Event claims read own" ON public.user_event_claims FOR SELECT USING (auth.uid() = user_id);

CREATE INDEX IF NOT EXISTS idx_xp_events_user_created ON public.xp_events(user_id, created_at);
CREATE INDEX IF NOT EXISTS idx_xp_events_created ON public.xp_events(created_at);

-- ─── 3. Exclusivos de evento (sólo por grant) ───────────────
INSERT INTO public.cosmetics (code, type, name, rarity, style_key, unlock_level, premium_only, sort_order) VALUES
  ('title_evt_arqueros', 'title', 'El Muro',             'epic',      NULL, 999, false, 920),
  ('title_evt_numeros',  'title', 'Calculadora',         'epic',      NULL, 999, false, 921),
  ('title_evt_clasicos', 'title', 'Hombre de Clásicos',  'epic',      NULL, 999, false, 922),
  ('title_evt_grilla',   'title', 'Arquitecto',          'epic',      NULL, 999, false, 923),
  ('title_evt_cierre',   'title', 'Fin de Temporada',    'legendary', NULL, 999, false, 924)
ON CONFLICT (code) DO NOTHING;

-- ─── 4. Seed: próximas 5 semanas (lunes 00:00 ART → lunes 00:00 ART) ──
-- Hitos iguales para todas (se pueden ajustar por evento). Se puede sumar más
-- con un INSERT igual; para pausar uno: UPDATE weekly_events SET active = false.
INSERT INTO public.weekly_events (code, name, tagline, theme, starts_at, ends_at, game_slugs, bonus_weight, base_weight, milestones, exclusive_cosmetic) VALUES
  ('2026-w49-arqueros', 'Semana de arqueros', 'Posiciones, alturas y el once: ahí se ataja todo.', 'emerald',
   '2026-11-30 00:00 America/Argentina/Buenos_Aires', '2026-12-07 00:00 America/Argentina/Buenos_Aires',
   ARRAY['player-position','height-order','once-ideal'], 2, 1,
   '[{"points":300,"fichas":150},{"points":800,"fichas":250},{"points":1500,"fichas":350},{"points":2500,"fichas":400,"cosmetic":"title_evt_arqueros"}]', 'title_evt_arqueros'),
  ('2026-w50-numeros', 'Semana de los números', 'Dorsales, cotizaciones, edades y stats.', 'sky',
   '2026-12-07 00:00 America/Argentina/Buenos_Aires', '2026-12-14 00:00 America/Argentina/Buenos_Aires',
   ARRAY['shirt-number','value-order','age-order','stat-challenge'], 2, 1,
   '[{"points":300,"fichas":150},{"points":800,"fichas":250},{"points":1500,"fichas":350},{"points":2500,"fichas":400,"cosmetic":"title_evt_numeros"}]', 'title_evt_numeros'),
  ('2026-w51-clasicos', 'Clásicos', 'Los juegos de siempre valen doble.', 'rose',
   '2026-12-14 00:00 America/Argentina/Buenos_Aires', '2026-12-21 00:00 America/Argentina/Buenos_Aires',
   ARRAY['guess-player','who-is','football-wordle','higher-or-lower'], 2, 1,
   '[{"points":300,"fichas":150},{"points":800,"fichas":250},{"points":1500,"fichas":350},{"points":2500,"fichas":400,"cosmetic":"title_evt_clasicos"}]', 'title_evt_clasicos'),
  ('2026-w52-grilla', 'Semana de la Grilla', 'Cruzá datos: grilla, conexiones y nacionalidades.', 'violet',
   '2026-12-21 00:00 America/Argentina/Buenos_Aires', '2026-12-28 00:00 America/Argentina/Buenos_Aires',
   ARRAY['football-grid','connections','nationality'], 2, 1,
   '[{"points":300,"fichas":150},{"points":800,"fichas":250},{"points":1500,"fichas":350},{"points":2500,"fichas":400,"cosmetic":"title_evt_grilla"}]', 'title_evt_grilla'),
  ('2026-w53-cierre', 'Fin de temporada', 'Todo suma ×1,5. Cerrá el año arriba.', 'amber',
   '2026-12-28 00:00 America/Argentina/Buenos_Aires', '2027-01-04 00:00 America/Argentina/Buenos_Aires',
   ARRAY[]::text[], 1.5, 1.5,
   '[{"points":400,"fichas":200},{"points":1000,"fichas":300},{"points":2000,"fichas":400},{"points":3500,"fichas":600,"cosmetic":"title_evt_cierre"}]', 'title_evt_cierre')
ON CONFLICT (code) DO NOTHING;

-- ─── 5. Puntos de evento (interno) ──────────────────────────
CREATE OR REPLACE FUNCTION public._event_points(p_event_id UUID, p_uid UUID)
RETURNS INTEGER LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT COALESCE(FLOOR(SUM(
           e.amount * CASE WHEN g.slug = ANY(ev.game_slugs) THEN ev.bonus_weight ELSE ev.base_weight END
         )), 0)::int
    FROM public.weekly_events ev
    JOIN public.xp_events e ON e.user_id = p_uid AND e.created_at >= ev.starts_at AND e.created_at < ev.ends_at
    JOIN public.games g ON g.id = e.game_id
   WHERE ev.id = p_event_id;
$$;

-- ─── 6. RPC: get_active_event() ─────────────────────────────
-- null si no hay evento activo en este momento.
CREATE OR REPLACE FUNCTION public.get_active_event()
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid     UUID := auth.uid();
  ev      RECORD;
  v_board JSON;
  v_rank  INTEGER;
  v_mypts INTEGER;
  v_total INTEGER;
  v_claim JSON;
BEGIN
  SELECT * INTO ev FROM public.weekly_events
   WHERE active AND starts_at <= now() AND ends_at > now()
   ORDER BY starts_at DESC LIMIT 1;
  IF ev IS NULL THEN RETURN NULL; END IF;

  WITH pts AS (
    SELECT e.user_id,
           FLOOR(SUM(e.amount * CASE WHEN g.slug = ANY(ev.game_slugs) THEN ev.bonus_weight ELSE ev.base_weight END))::int AS points
      FROM public.xp_events e
      JOIN public.games g ON g.id = e.game_id
     WHERE e.created_at >= ev.starts_at AND e.created_at < ev.ends_at
     GROUP BY e.user_id
  ), ranked AS (
    SELECT p.user_id, p.points, row_number() OVER (ORDER BY p.points DESC, p.user_id) AS rank
      FROM pts p WHERE p.points > 0
  )
  SELECT
    (SELECT COALESCE(json_agg(json_build_object(
        'rank', r.rank, 'user_id', r.user_id, 'points', r.points, 'is_me', r.user_id = uid,
        'display_name', CASE WHEN up.display_name IS NULL OR up.display_name = '' OR position('@' in up.display_name) > 0
                             THEN 'Jugador' ELSE up.display_name END,
        'avatar_url', up.avatar_url) ORDER BY r.rank), '[]'::json)
       FROM ranked r LEFT JOIN public.user_profiles up ON up.id = r.user_id
      WHERE r.rank <= 50),
    (SELECT r.rank FROM ranked r WHERE r.user_id = uid),
    (SELECT r.points FROM ranked r WHERE r.user_id = uid),
    (SELECT count(*) FROM ranked)
  INTO v_board, v_rank, v_mypts, v_total;

  SELECT COALESCE(json_agg(milestone ORDER BY milestone), '[]'::json) INTO v_claim
    FROM public.user_event_claims WHERE event_id = ev.id AND user_id = uid;

  RETURN json_build_object(
    'id', ev.id, 'code', ev.code, 'name', ev.name, 'tagline', ev.tagline, 'theme', ev.theme,
    'starts_at', ev.starts_at, 'ends_at', ev.ends_at,
    'game_slugs', ev.game_slugs, 'bonus_weight', ev.bonus_weight, 'base_weight', ev.base_weight,
    'milestones', ev.milestones,
    'exclusive', (SELECT json_build_object('code', c.code, 'type', c.type, 'name', c.name, 'rarity', c.rarity, 'style_key', c.style_key)
                    FROM public.cosmetics c WHERE c.code = ev.exclusive_cosmetic),
    'my_points', COALESCE(v_mypts, 0),
    'my_rank', v_rank,
    'participants', COALESCE(v_total, 0),
    'claimed', v_claim,
    'board', v_board
  );
END$$;

-- ─── 7. RPC: claim_event_milestone(event, índice) ───────────
CREATE OR REPLACE FUNCTION public.claim_event_milestone(p_event_id UUID, p_index INTEGER)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid    UUID := auth.uid();
  ev     RECORD;
  ms     JSONB;
  v_pts  INTEGER;
  v_need INTEGER;
  v_fich INTEGER;
  v_cos  TEXT;
  v_rows INTEGER;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  SELECT * INTO ev FROM public.weekly_events WHERE id = p_event_id AND active;
  IF ev IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;
  -- Se puede reclamar hasta 48 h después del cierre (por si terminó mientras jugabas).
  IF now() < ev.starts_at OR now() > ev.ends_at + interval '48 hours' THEN
    RETURN json_build_object('ok', false, 'error', 'closed');
  END IF;
  IF p_index IS NULL OR p_index < 0 OR p_index >= jsonb_array_length(ev.milestones) THEN
    RETURN json_build_object('ok', false, 'error', 'bad_milestone');
  END IF;

  ms     := ev.milestones -> p_index;
  v_need := COALESCE((ms->>'points')::int, 0);
  v_fich := COALESCE((ms->>'fichas')::int, 0);
  v_cos  := NULLIF(ms->>'cosmetic', '');
  v_pts  := public._event_points(ev.id, uid);
  IF v_pts < v_need THEN
    RETURN json_build_object('ok', false, 'error', 'not_enough', 'points', v_pts, 'need', v_need);
  END IF;

  INSERT INTO public.user_event_claims (event_id, user_id, milestone, points)
  VALUES (ev.id, uid, p_index, v_pts)
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN RETURN json_build_object('ok', false, 'error', 'already_claimed'); END IF;

  IF v_fich > 0 THEN
    PERFORM public.award_fichas(uid, v_fich, 'event_milestone',
      json_build_object('event', ev.code, 'milestone', p_index)::jsonb);
  END IF;
  IF v_cos IS NOT NULL AND EXISTS (SELECT 1 FROM public.cosmetics WHERE code = v_cos) THEN
    PERFORM public.grant_cosmetic(uid, v_cos);
  ELSE
    v_cos := NULL;
  END IF;

  RETURN json_build_object('ok', true, 'fichas', v_fich,
    'cosmetic', (SELECT json_build_object('code', c.code, 'type', c.type, 'name', c.name, 'rarity', c.rarity, 'style_key', c.style_key)
                   FROM public.cosmetics c WHERE c.code = v_cos));
END$$;

-- ─── 8. Permisos ────────────────────────────────────────────
REVOKE ALL ON FUNCTION public._event_points(UUID, UUID)               FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_active_event()                      FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.claim_event_milestone(UUID, INTEGER)    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_active_event()                   TO authenticated;
GRANT EXECUTE ON FUNCTION public.claim_event_milestone(UUID, INTEGER) TO authenticated;

COMMIT;

-- ─── Cargar un evento nuevo (ejemplo) ───────────────────────
-- INSERT INTO public.weekly_events (code, name, tagline, theme, starts_at, ends_at, game_slugs, milestones, exclusive_cosmetic)
-- VALUES ('2027-w01-…', 'Nombre', 'Bajada', 'emerald',
--         '2027-01-04 00:00 America/Argentina/Buenos_Aires', '2027-01-11 00:00 America/Argentina/Buenos_Aires',
--         ARRAY['guess-player'], '[{"points":300,"fichas":150}, … ,{"points":2500,"fichas":400,"cosmetic":"<code>"}]', '<code>');
-- (el cosmético exclusivo tiene que existir antes en public.cosmetics con unlock_level = 999)

-- ─── ROLLBACK ───────────────────────────────────────────────
-- BEGIN;
--   DROP FUNCTION IF EXISTS public.claim_event_milestone(UUID, INTEGER);
--   DROP FUNCTION IF EXISTS public.get_active_event();
--   DROP FUNCTION IF EXISTS public._event_points(UUID, UUID);
--   DROP TABLE IF EXISTS public.user_event_claims;
--   DROP TABLE IF EXISTS public.weekly_events;
--   DROP INDEX IF EXISTS public.idx_xp_events_created;
--   DELETE FROM public.cosmetics c WHERE c.code LIKE 'title_evt_%'
--     AND NOT EXISTS (SELECT 1 FROM public.user_cosmetics uc WHERE uc.cosmetic_code = c.code);
-- COMMIT;
