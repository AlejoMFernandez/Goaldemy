-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — S1 · 02 · EVENTOS SEMANALES Y LIGA: SÓLO XP VALIDADA
-- ════════════════════════════════════════════════════════════════════
--  DEPENDE DE: 2026-12-01-s1-01-xp-por-partida.sql (columna xp_events.verified)
--  y de 2026-11-28-eventos-semanales.sql + 2026-11-28-liga-semanal.sql.
--
--  PROBLEMA (auditoría, hallazgo 3): _event_points sumaba toda la XP con
--  game_id, que el cliente podía fabricar con award_game_xp → todos los hitos
--  (~1500 Fichas) y el título exclusivo cada semana con una sola llamada. La
--  liga semanal sumaba toda la XP (Fichas por puesto y título de campeón).
--
--  QUÉ HACE (mismas firmas y respuestas; sólo se agrega "AND verified"):
--   · _event_points / get_active_event: puntos y tablero del evento cuentan
--     sólo xp_events.verified (XP de partidas validadas por 01).
--   · _league_week_xp (lo usan join_week_league y close_league_week) y
--     get_my_league: la XP de la semana cuenta sólo verified. Quedan afuera las
--     bienvenidas con aciertos declarados (guest/reto/carrera) y todo lo que un
--     admin marque a mano como verified = false.
--  Lo acreditado ANTES de 01 tiene verified = true (default): esta semana no
--  pierde nadie sus puntos. Para sacar trampas previas de un tablero:
--    UPDATE public.xp_events SET verified = false WHERE user_id = '<id>' AND …;
--
--  RIESGO: Bajo. Cálculo idéntico salvo el filtro.
--  ROLLBACK: re-ejecutar los bloques de estas 4 funciones de
--  2026-11-28-eventos-semanales.sql y 2026-11-28-liga-semanal.sql (o
--  backup_20261201.s1_functions.def).
-- ════════════════════════════════════════════════════════════════════

BEGIN;

CREATE INDEX IF NOT EXISTS idx_xp_events_user_created_verified ON public.xp_events(user_id, created_at) WHERE verified;

CREATE OR REPLACE FUNCTION public._event_points(p_event_id UUID, p_uid UUID)
RETURNS INTEGER LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT COALESCE(FLOOR(SUM(
           e.amount * CASE WHEN g.slug = ANY(ev.game_slugs) THEN ev.bonus_weight ELSE ev.base_weight END
         )), 0)::int
    FROM public.weekly_events ev
    JOIN public.xp_events e ON e.user_id = p_uid AND e.created_at >= ev.starts_at AND e.created_at < ev.ends_at
                           AND e.verified   -- S1: sólo XP validada
    JOIN public.games g ON g.id = e.game_id
   WHERE ev.id = p_event_id;
$$;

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
       AND e.verified   -- S1: sólo XP validada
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

CREATE OR REPLACE FUNCTION public._league_week_xp(p_uid UUID, p_week DATE)
RETURNS INTEGER LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT COALESCE(SUM(amount), 0)::int FROM public.xp_events
   WHERE user_id = p_uid
     AND verified   -- S1: sólo XP validada
     AND created_at >= public.league_week_ts(p_week)
     AND created_at <  public.league_week_ts(p_week + 7);
$$;

CREATE OR REPLACE FUNCTION public.get_my_league()
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid      UUID := auth.uid();
  v_week   DATE := public.league_week_start();
  v_from   TIMESTAMPTZ;
  v_to     TIMESTAMPTZ;
  v_div    SMALLINT;
  d        RECORD;
  v_group  UUID;
  v_rows   JSON;
  v_last   JSON;
  v_divs   JSON;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  v_from := public.league_week_ts(v_week);
  v_to   := public.league_week_ts(v_week + 7);

  -- Si ya jugó esta semana y por algún motivo no entró (trigger aplicado después), entra ahora.
  SELECT group_id INTO v_group FROM public.league_members WHERE week_start = v_week AND user_id = uid;
  IF v_group IS NULL AND public._league_week_xp(uid, v_week) > 0 THEN
    v_group := public._league_join(uid);
  END IF;

  SELECT COALESCE((SELECT division FROM public.league_members WHERE week_start = v_week AND user_id = uid),
                  (SELECT division FROM public.user_league WHERE user_id = uid), 1)
    INTO v_div;
  SELECT * INTO d FROM public.league_divisions WHERE tier = v_div;

  IF v_group IS NOT NULL THEN
    SELECT COALESCE(json_agg(t ORDER BY t.rank), '[]'::json) INTO v_rows FROM (
      SELECT m.user_id,
             CASE WHEN p.display_name IS NULL OR p.display_name = '' OR position('@' in p.display_name) > 0
                  THEN 'Jugador' ELSE p.display_name END AS display_name,
             p.avatar_url,
             COALESCE(x.xp, 0) AS xp,
             (m.user_id = uid) AS is_me,
             row_number() OVER (ORDER BY COALESCE(x.xp, 0) DESC, m.joined_at ASC) AS rank
        FROM public.league_members m
        LEFT JOIN public.user_profiles p ON p.id = m.user_id
        LEFT JOIN LATERAL (
          SELECT SUM(e.amount)::int AS xp FROM public.xp_events e
           WHERE e.user_id = m.user_id AND e.created_at >= v_from AND e.created_at < v_to
             AND e.verified   -- S1: sólo XP validada
        ) x ON true
       WHERE m.group_id = v_group
    ) t;
  END IF;

  -- Último resultado cerrado sin ver (para la animación al entrar).
  SELECT json_build_object(
           'week_start', m.week_start, 'division', m.division, 'new_division', m.new_division,
           'rank', m.final_rank, 'xp', m.final_xp, 'outcome', m.outcome,
           'prize_fichas', m.prize_fichas, 'prize_cosmetic', m.prize_cosmetic,
           'cosmetic', (SELECT json_build_object('code', c.code, 'type', c.type, 'name', c.name, 'rarity', c.rarity, 'style_key', c.style_key)
                          FROM public.cosmetics c WHERE c.code = m.prize_cosmetic),
           'group_size', (SELECT count(*) FROM public.league_members m2 WHERE m2.group_id = m.group_id))
    INTO v_last
    FROM public.league_members m
   WHERE m.user_id = uid AND m.final_rank IS NOT NULL AND m.result_seen_at IS NULL
   ORDER BY m.week_start DESC LIMIT 1;

  SELECT json_agg(json_build_object('tier', tier, 'key', key, 'name', name) ORDER BY tier) INTO v_divs
    FROM public.league_divisions;

  RETURN json_build_object(
    'ok', true,
    'week_start', v_week,
    'ends_at', v_to,
    'joined', v_group IS NOT NULL,
    'division', json_build_object('tier', d.tier, 'key', d.key, 'name', d.name,
                                  'promote', d.promote_count, 'demote', d.demote_count,
                                  'group_size', d.group_size,
                                  'prize_top', d.prize_top, 'prize_rest', d.prize_rest,
                                  'champion_cosmetic', (SELECT json_build_object('code', c.code, 'type', c.type, 'name', c.name, 'rarity', c.rarity, 'style_key', c.style_key)
                                                          FROM public.cosmetics c WHERE c.code = d.champion_cosmetic)),
    'divisions', v_divs,
    'members', COALESCE(v_rows, '[]'::json),
    'last_result', v_last
  );
END$$;

REVOKE ALL ON FUNCTION public._event_points(UUID, UUID)  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._league_week_xp(UUID, DATE) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_active_event()          FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_my_league()             FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_active_event()       TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_league()          TO authenticated;

COMMIT;
