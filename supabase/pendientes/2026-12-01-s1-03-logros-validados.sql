-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — S1 · 03 · LOGROS: EL SERVIDOR VERIFICA LA CONDICIÓN
-- ════════════════════════════════════════════════════════════════════
--  DEPENDE DE: 2026-12-01-s1-01-xp-por-partida.sql (game_xp_rules,
--  xp_events.verified) y 2026-11-24-05-logros.sql (achievement_xp_awards).
--
--  PROBLEMA (auditoría, hallazgo 7): unlock_achievement(code) le creía al
--  cliente que el logro se había ganado (las reglas corren en
--  achievement-rules.js / achievement-triggers.js). Cualquiera podía pedir 10
--  logros por día y cobrar su XP + 25 Fichas cada uno, y los cosméticos atados.
--
--  QUÉ HACE:
--   1. Helpers (internos, sin GRANT): _jnum, _longest_day_run,
--      _longest_true_run, _ach_sessions (partidas terminadas de modo desafío,
--      normalizadas igual que normalizeSessionRow del cliente).
--   2. _achievement_check(uid, code) → 'ok' | 'no' | 'unverifiable'. Porta a
--      SQL las reglas de TODOS los logros que hoy desbloquea el cliente
--      (partidas, victorias, rachas, días seguidos, colecciones de juegos,
--      sobres, amigos, mensajes, XP por juego). Ver la tabla en
--      docs/seguridad/S1-economia.md.
--   3. unlock_achievement (misma firma y respuesta boolean):
--      · 'no' → false (no se otorga).
--      · 'ok' → como antes: XP (+ Fichas por el trigger) una sola vez en la vida.
--        Tope 15 desbloqueos verificados por día (antes 10 para todo).
--      · 'unverifiable' (códigos que no están en la lista, p. ej. uno nuevo
--        que se agregue a achievements sin portar su regla): se otorga SIN XP
--        ni Fichas, máximo 2 por día. metadata.verified = false.
--
--  LÍMITE (honesto): las reglas leen game_sessions.metadata, que escribe el
--  cliente al cerrar la partida (resultado, aciertos, dificultad, racha). Eso
--  ya no se puede inventar sin jugar: cada partida es una fila real, limitada
--  a 1 + intentos extra por juego y día (01), y se congela al terminar. Pero
--  un cliente modificado puede declarar "gané en Difícil sin errores" en una
--  partida que sí jugó. Los logros de varios días (rachas, invicto,
--  especialista…) siguen exigiendo esos días de verdad.
--
--  RIESGO: Medio-bajo. Si una regla de SQL quedara más estricta que la del
--  cliente, el logro no se otorga (el cliente reintenta en cada partida). Se
--  probaron con los mismos casos que scripts/test-achievement-rules.mjs.
--  ROLLBACK: re-ejecutar unlock_achievement de 2026-11-24-05-logros.sql (o
--  backup_20261201.s1_functions.def). Los helpers pueden quedar.
-- ════════════════════════════════════════════════════════════════════

BEGIN;

-- ─── 1. Helpers ─────────────────────────────────────────────────────
-- Número de un valor jsonb (número o texto numérico), NULL si no es.
CREATE OR REPLACE FUNCTION public._jnum(v JSONB)
RETURNS NUMERIC LANGUAGE sql IMMUTABLE SET search_path = public AS $$
  SELECT CASE
    WHEN v IS NULL THEN NULL
    WHEN jsonb_typeof(v) = 'number' THEN (v #>> '{}')::numeric
    WHEN jsonb_typeof(v) = 'string' AND (v #>> '{}') ~ '^\s*-?[0-9]+(\.[0-9]+)?\s*$' THEN btrim(v #>> '{}')::numeric
    ELSE NULL END;
$$;

-- Racha más larga de días calendario consecutivos.
CREATE OR REPLACE FUNCTION public._longest_day_run(p_days DATE[])
RETURNS INTEGER LANGUAGE sql IMMUTABLE SET search_path = public AS $$
  SELECT COALESCE(max(n), 0)::int FROM (
    SELECT count(*) AS n FROM (
      SELECT d, d - (row_number() OVER (ORDER BY d))::int AS grp
        FROM (SELECT DISTINCT unnest(p_days) AS d) a WHERE d IS NOT NULL
    ) b GROUP BY grp
  ) c;
$$;

-- Racha más larga de true seguidos en un arreglo ordenado.
CREATE OR REPLACE FUNCTION public._longest_true_run(p_flags BOOLEAN[])
RETURNS INTEGER LANGUAGE sql IMMUTABLE SET search_path = public AS $$
  SELECT COALESCE(max(n), 0)::int FROM (
    SELECT count(*) AS n FROM (
      SELECT f, i - row_number() OVER (PARTITION BY f ORDER BY i) AS grp
        FROM unnest(p_flags) WITH ORDINALITY AS t(f, i)
    ) a WHERE f GROUP BY grp
  ) b;
$$;

-- Partidas terminadas de modo desafío, normalizadas (espejo de
-- normalizeSessionRow en src/services/achievement-rules.js).
CREATE OR REPLACE FUNCTION public._ach_sessions(p_uid UUID)
RETURNS TABLE (
  id UUID, slug TEXT, started_at TIMESTAMPTZ, ended_at TIMESTAMPTZ, day DATE,
  result TEXT, difficulty TEXT, corrects NUMERIC, max_streak NUMERIC, guess_count NUMERIC,
  base_seconds NUMERIC, seconds_used NUMERIC, seconds_left NUMERIC, basta BOOLEAN,
  powerups NUMERIC, shield_saves NUMERIC, errors NUMERIC, attempts NUMERIC,
  first_try BOOLEAN, clock BOOLEAN, ord BIGINT
) LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT gs.id, g.slug, gs.started_at, gs.ended_at,
         (gs.started_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::date,
         CASE WHEN gs.metadata->>'result' IN ('win', 'loss') THEN gs.metadata->>'result' END,
         CASE WHEN jsonb_typeof(gs.metadata->'difficulty') = 'string' THEN gs.metadata->>'difficulty' END,
         public._jnum(gs.metadata->'corrects'),
         public._jnum(gs.metadata->'maxStreak'),
         public._jnum(gs.metadata->'guessCount'),
         public._jnum(gs.metadata->'seconds'),
         public._jnum(gs.metadata->'secondsUsed'),
         COALESCE(public._jnum(gs.metadata->'secondsLeft'), public._jnum(gs.metadata->'timeBonus'->'secondsLeft')),
         (gs.metadata->'basta' = 'true'::jsonb) OR public._jnum(gs.metadata->'timeBonus'->'secondsLeft') IS NOT NULL,
         public._jnum(gs.metadata->'powerups'),
         COALESCE(public._jnum(gs.metadata->'shieldSaves'), 0),
         public._jnum(gs.metadata->'errors'),
         public._jnum(gs.metadata->'attempts'),
         COALESCE(gs.metadata->'firstTryCorrect' = 'true'::jsonb, false),
         COALESCE(x.clock, false),
         row_number() OVER (ORDER BY gs.ended_at, gs.started_at)
    FROM public.game_sessions gs
    LEFT JOIN public.games g ON g.id = gs.game_id
    LEFT JOIN public.game_xp_rules x ON x.slug = g.slug
   WHERE gs.user_id = p_uid AND gs.ended_at IS NOT NULL
     AND COALESCE(gs.metadata->>'mode', 'challenge') = 'challenge';
$$;

DO $$
DECLARE f TEXT;
BEGIN
  FOREACH f IN ARRAY ARRAY['public._jnum(jsonb)', 'public._longest_day_run(date[])',
                           'public._longest_true_run(boolean[])', 'public._ach_sessions(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;

-- ─── 2. Condición de cada logro, en el servidor ─────────────────────
CREATE OR REPLACE FUNCTION public._achievement_check(p_uid UUID, p_code TEXT)
RETURNS TEXT LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  -- Logros que no dependen de partidas
  NON_GAME CONSTANT TEXT[] := ARRAY['social_butterfly', 'chat_master', 'coleccionista', 'xp_multi_5k_3'];
  -- achievements-new-1: nunca con 1 sola partida (MIN_PRIOR_GAMES = 1)
  NEW_CODES CONSTANT TEXT[] := ARRAY[
    'tiempo_descuento', 'ni_la_mitad', 'relampago', 'salvado_escudo', 'ascenso',
    'ojo_halcon', 'cadena_oro', 'scout', 'once_gala', 'trotamundos', 'todoterreno',
    'semana_primera', 'relojero', 'especialista', 'doble_jornada',
    'invicto', 'invicto_temporada', 'sin_red', 'jornada_primera',
    'fuego_azul', 'cazador_cracks', 'enciclopedia'];
  v_active  TEXT[];
  v_nactive INTEGER;
  v_nclock  INTEGER;
  v_total   INTEGER;
  v_n       INTEGER;
  v_ok      BOOLEAN := false;
BEGIN
  IF p_uid IS NULL OR p_code IS NULL THEN RETURN 'no'; END IF;

  SELECT COALESCE(array_agg(x.slug), ARRAY[]::text[]), count(*), count(*) FILTER (WHERE x.clock)
    INTO v_active, v_nactive, v_nclock
    FROM public.game_xp_rules x JOIN public.games g ON g.slug = x.slug
   WHERE x.active;

  -- ── Sin partidas ──
  IF p_code = 'social_butterfly' THEN
    SELECT count(*) INTO v_n FROM public.connections
     WHERE (user_a = p_uid OR user_b = p_uid) AND status = 'accepted';
    RETURN CASE WHEN v_n >= 10 THEN 'ok' ELSE 'no' END;
  ELSIF p_code = 'chat_master' THEN
    BEGIN
      EXECUTE 'SELECT COALESCE(direct_messages_sent_count, 0) FROM public.user_profiles WHERE id = $1' INTO v_n USING p_uid;
    EXCEPTION WHEN undefined_column THEN RETURN 'unverifiable';
    END;
    RETURN CASE WHEN COALESCE(v_n, 0) >= 100 THEN 'ok' ELSE 'no' END;
  ELSIF p_code = 'coleccionista' THEN
    SELECT count(*) INTO v_n FROM public.user_daily_claims WHERE user_id = p_uid AND kind = 'daily';
    RETURN CASE WHEN v_n >= 7 THEN 'ok' ELSE 'no' END;
  ELSIF p_code = 'xp_multi_5k_3' THEN
    SELECT count(*) INTO v_n FROM (
      SELECT game_id FROM public.xp_events
       WHERE user_id = p_uid AND game_id IS NOT NULL AND verified
       GROUP BY game_id HAVING sum(amount) >= 5000) t;
    RETURN CASE WHEN v_n >= 3 THEN 'ok' ELSE 'no' END;
  ELSIF p_code ~ '^daily_streak_[0-9]+$' THEN
    v_n := substring(p_code from '[0-9]+$')::int;
    SELECT GREATEST(COALESCE(best_daily_streak, 0), COALESCE(daily_streak, 0)) INTO v_total
      FROM public.user_profiles WHERE id = p_uid;
    RETURN CASE WHEN COALESCE(v_total, 0) >= v_n THEN 'ok' ELSE 'no' END;
  END IF;

  SELECT count(*) INTO v_total FROM public._ach_sessions(p_uid);
  IF p_code = ANY (NEW_CODES) AND v_total <= 1 THEN RETURN 'no'; END IF;

  -- ── Clásicos (achievement-triggers.js / game-modes.js) ──
  IF p_code = 'first_win' THEN
    SELECT EXISTS (SELECT 1 FROM public._ach_sessions(p_uid) s WHERE s.result = 'win') INTO v_ok;
  ELSIF p_code IN ('streak_5', 'streak_10', 'streak_15') THEN
    v_n := substring(p_code from '[0-9]+$')::int;
    SELECT EXISTS (SELECT 1 FROM public._ach_sessions(p_uid) s WHERE s.result = 'win' AND s.max_streak >= v_n) INTO v_ok;
  ELSIF p_code IN ('hat_trick', 'daily_wins_5', 'daily_wins_10') THEN
    v_n := CASE p_code WHEN 'hat_trick' THEN 3 WHEN 'daily_wins_5' THEN 5 ELSE 10 END;
    SELECT EXISTS (SELECT 1 FROM public._ach_sessions(p_uid) s WHERE s.result = 'win' AND s.slug IS NOT NULL
                    GROUP BY s.day HAVING count(DISTINCT s.slug) >= v_n) INTO v_ok;
  ELSIF p_code = 'daily_wins_all' THEN
    SELECT v_nactive > 0 AND EXISTS (SELECT 1 FROM public._ach_sessions(p_uid) s
                    WHERE s.result = 'win' AND s.slug = ANY (v_active)
                    GROUP BY s.day HAVING count(DISTINCT s.slug) >= v_nactive) INTO v_ok;
  ELSIF p_code = 'grand_slam' THEN
    -- Todos los juegos ganados dentro de 7 días.
    SELECT v_nactive > 0 AND EXISTS (
      WITH w AS MATERIALIZED (SELECT s.slug, s.started_at FROM public._ach_sessions(p_uid) s
                               WHERE s.result = 'win' AND s.slug = ANY (v_active))
      SELECT 1 FROM w a
       WHERE (SELECT count(DISTINCT b.slug) FROM w b
               WHERE b.started_at > a.started_at - interval '7 days' AND b.started_at <= a.started_at) >= v_nactive) INTO v_ok;
  ELSIF p_code = 'centurion' THEN
    SELECT count(*) >= 100 FROM public._ach_sessions(p_uid) s WHERE s.result = 'win' INTO v_ok;
  ELSIF p_code = 'guess_master' THEN
    SELECT count(*) >= 20 FROM public._ach_sessions(p_uid) s WHERE s.result = 'win' AND s.slug = 'guess-player' INTO v_ok;
  ELSIF p_code IN ('nationality_expert', 'position_guru') THEN
    SELECT COALESCE(sum(s.corrects), 0) >= 50 FROM public._ach_sessions(p_uid) s
     WHERE s.slug = CASE p_code WHEN 'nationality_expert' THEN 'nationality' ELSE 'player-position' END INTO v_ok;
  ELSIF p_code = 'lucky_first' THEN
    SELECT count(*) >= 10 FROM public._ach_sessions(p_uid) s WHERE s.first_try OR s.attempts = 1 INTO v_ok;
  ELSIF p_code = 'perfectionist' THEN
    SELECT EXISTS (SELECT 1 FROM public._ach_sessions(p_uid) s
                    WHERE s.result = 'win' AND s.errors = 0 AND COALESCE(s.attempts, s.corrects) > 0) INTO v_ok;
  ELSIF p_code = 'comeback_king' THEN
    -- Ganaste un juego que el día anterior (último resultado de ese día) habías perdido.
    SELECT EXISTS (
      WITH s AS MATERIALIZED (SELECT * FROM public._ach_sessions(p_uid)),
           last AS (SELECT DISTINCT ON (s.slug, s.day) s.slug, s.day, s.result FROM s ORDER BY s.slug, s.day, s.ended_at DESC)
      SELECT 1 FROM s w JOIN last l ON l.slug = w.slug AND l.day = w.day - 1
       WHERE w.result = 'win' AND l.result = 'loss') INTO v_ok;
  ELSIF p_code = 'daily_super_5x3' THEN
    -- 3 juegos con racha diaria actual ≥ 5 (fetchDailyWinStreak: los días sin
    -- jugar no cortan; un día perdido sí; un día pasado sólo abandonado = derrota).
    SELECT count(*) >= 3 INTO v_ok FROM (
      WITH rows AS (
        SELECT g.slug, (gs.started_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::date AS day,
               gs.started_at, gs.ended_at, gs.metadata->>'result' AS res
          FROM public.game_sessions gs JOIN public.games g ON g.id = gs.game_id
         WHERE gs.user_id = p_uid AND COALESCE(gs.metadata->>'mode', 'challenge') = 'challenge'
      ), per_day AS (
        SELECT slug, day,
               (array_agg(res ORDER BY started_at DESC) FILTER (WHERE ended_at IS NOT NULL AND res IS NOT NULL))[1] AS fin,
               bool_or(ended_at IS NULL) AS open
          FROM rows GROUP BY slug, day
      ), res AS (
        SELECT slug, day, CASE WHEN fin IS NOT NULL THEN fin
                               WHEN open AND day <> public.app_today() THEN 'loss' END AS r
          FROM per_day
      )
      SELECT r1.slug
        FROM res r1
       WHERE r1.r = 'win'
         AND r1.day > COALESCE((SELECT max(r2.day) FROM res r2 WHERE r2.slug = r1.slug AND r2.r = 'loss'), '-infinity'::date)
       GROUP BY r1.slug HAVING count(*) >= 5
    ) t;
  ELSIF p_code = 'streak_dual_100' THEN
    -- "100 victorias en 2 juegos distintos"
    SELECT count(*) >= 2 INTO v_ok FROM (
      SELECT s.slug FROM public._ach_sessions(p_uid) s WHERE s.result = 'win' AND s.slug IS NOT NULL
       GROUP BY s.slug HAVING count(*) >= 100) t;

  -- ── achievements-new-1 (achievement-rules.js) ──
  -- "De una partida": cualquier partida que no sea la primera de la cuenta.
  ELSIF p_code IN ('tiempo_descuento', 'ni_la_mitad', 'relampago', 'salvado_escudo',
                   'ojo_halcon', 'cadena_oro', 'scout', 'once_gala') THEN
    SELECT EXISTS (SELECT 1 FROM public._ach_sessions(p_uid) s
      WHERE s.ord > 1 AND s.result = 'win' AND CASE p_code
        WHEN 'tiempo_descuento' THEN s.clock AND s.basta AND s.seconds_left <= 3
        WHEN 'ni_la_mitad'      THEN s.clock AND s.basta AND s.base_seconds > 0 AND s.seconds_used < s.base_seconds / 2
        WHEN 'relampago'        THEN s.clock AND s.basta AND s.difficulty = 'hard' AND s.base_seconds > 0
                                     AND s.seconds_used IS NOT NULL AND s.base_seconds - s.seconds_used >= s.base_seconds * 0.4
        WHEN 'salvado_escudo'   THEN s.clock AND s.shield_saves >= 1
        WHEN 'ojo_halcon'       THEN s.slug = 'football-wordle' AND s.guess_count BETWEEN 1 AND 3
        WHEN 'cadena_oro'       THEN s.slug = 'higher-or-lower'
        WHEN 'scout'            THEN s.slug = 'stat-challenge' AND s.max_streak >= 10 AND s.shield_saves = 0
        WHEN 'once_gala'        THEN s.slug = 'once-ideal' AND s.seconds_left > 60
        ELSE false END) INTO v_ok;
  ELSIF p_code = 'trotamundos' THEN
    SELECT count(DISTINCT s.slug) >= 7 FROM public._ach_sessions(p_uid) s WHERE s.result = 'win' INTO v_ok;
  ELSIF p_code = 'todoterreno' THEN
    SELECT v_nactive > 0 AND count(DISTINCT s.slug) >= v_nactive FROM public._ach_sessions(p_uid) s
     WHERE s.result = 'win' AND s.slug = ANY (v_active) INTO v_ok;
  ELSIF p_code = 'ascenso' THEN
    SELECT v_nclock > 0 AND count(DISTINCT s.slug) >= v_nclock FROM public._ach_sessions(p_uid) s
     WHERE s.result = 'win' AND s.clock AND s.difficulty = 'hard' INTO v_ok;
  ELSIF p_code = 'semana_primera' THEN
    SELECT public._longest_day_run(array_agg(s.day)) >= 7 FROM public._ach_sessions(p_uid) s
     WHERE s.result = 'win' AND s.difficulty = 'hard' INTO v_ok;
  ELSIF p_code = 'relojero' THEN
    SELECT public._longest_day_run(array_agg(s.day)) >= 3 FROM public._ach_sessions(p_uid) s
     WHERE s.result = 'win' AND s.clock AND s.basta INTO v_ok;
  ELSIF p_code = 'especialista' THEN
    SELECT EXISTS (SELECT 1 FROM public._ach_sessions(p_uid) s WHERE s.result = 'win' AND s.slug IS NOT NULL
                    GROUP BY s.slug HAVING public._longest_day_run(array_agg(s.day)) >= 14) INTO v_ok;
  ELSIF p_code IN ('doble_jornada', 'jornada_primera') THEN
    SELECT CASE WHEN v_nactive = 0 THEN false
                WHEN p_code = 'doble_jornada' THEN public._longest_day_run(array_agg(t.day)) >= 2
                ELSE count(*) > 0 END INTO v_ok
      FROM (SELECT s.day FROM public._ach_sessions(p_uid) s
             WHERE s.result = 'win' AND s.slug = ANY (v_active)
               AND (p_code = 'doble_jornada' OR s.difficulty = 'hard')
             GROUP BY s.day HAVING count(DISTINCT s.slug) >= v_nactive) t;
  ELSIF p_code IN ('invicto', 'invicto_temporada') THEN
    SELECT public._longest_true_run(array_agg(s.result = 'win' ORDER BY s.ord))
           >= CASE p_code WHEN 'invicto' THEN 10 ELSE 30 END
      FROM public._ach_sessions(p_uid) s WHERE s.result IS NOT NULL INTO v_ok;
  ELSIF p_code = 'sin_red' THEN
    SELECT public._longest_true_run(array_agg(COALESCE(s.result = 'win' AND s.difficulty = 'hard' AND s.powerups = 0, false) ORDER BY s.ord)) >= 5
      FROM public._ach_sessions(p_uid) s WHERE s.clock INTO v_ok;
  ELSIF p_code = 'fuego_azul' THEN
    SELECT EXISTS (SELECT 1 FROM public._ach_sessions(p_uid) s WHERE s.max_streak >= 10 AND s.slug IS NOT NULL
                    GROUP BY s.day HAVING count(DISTINCT s.slug) >= 3) INTO v_ok;
  ELSIF p_code = 'cazador_cracks' THEN
    SELECT count(DISTINCT s.day) >= 5 FROM public._ach_sessions(p_uid) s
     WHERE s.result = 'win' AND s.slug = 'football-wordle' AND s.guess_count BETWEEN 1 AND 3 INTO v_ok;
  ELSIF p_code = 'enciclopedia' THEN
    SELECT COALESCE(sum(s.corrects), 0) >= 1000 FROM public._ach_sessions(p_uid) s INTO v_ok;
  ELSE
    RETURN 'unverifiable';
  END IF;

  RETURN CASE WHEN COALESCE(v_ok, false) THEN 'ok' ELSE 'no' END;
END$$;
REVOKE ALL ON FUNCTION public._achievement_check(UUID, TEXT) FROM PUBLIC, anon, authenticated;

-- ─── 3. unlock_achievement ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.unlock_achievement(
  p_code text,
  p_meta jsonb default '{}'::jsonb
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  MAX_UNLOCKS_PER_DAY     CONSTANT INTEGER := 15;  -- verificados
  MAX_UNVERIFIED_PER_DAY  CONSTANT INTEGER := 2;   -- sin regla en el servidor (sin XP)
  SOCIAL_CODES CONSTANT TEXT[] := ARRAY['chat_master', 'social_butterfly'];
  v_user uuid := auth.uid();
  v_ach  RECORD;
  v_inserted int := 0;
  v_paid int := 0;
  v_verdict text;
  v_day_start TIMESTAMPTZ := (public.app_today()::timestamp AT TIME ZONE 'America/Argentina/Buenos_Aires');
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT id, points, active INTO v_ach FROM public.achievements WHERE code = p_code;
  IF v_ach.id IS NULL THEN RAISE EXCEPTION 'Achievement code % not found', p_code; END IF;

  IF EXISTS (SELECT 1 FROM public.user_achievements WHERE user_id = v_user AND achievement_id = v_ach.id) THEN
    RETURN false;
  END IF;
  IF NOT COALESCE(v_ach.active, true) THEN RETURN false; END IF;

  PERFORM pg_advisory_xact_lock(hashtext('ach:' || v_user::text));

  -- Al menos 1 partida terminada (salvo logros sociales)
  IF NOT (p_code = ANY (SOCIAL_CODES)) AND NOT EXISTS (
       SELECT 1 FROM public.game_sessions WHERE user_id = v_user AND ended_at IS NOT NULL) THEN
    RETURN false;
  END IF;

  v_verdict := public._achievement_check(v_user, p_code);
  IF v_verdict = 'no' THEN RETURN false; END IF;

  IF v_verdict = 'unverifiable' THEN
    IF (SELECT count(*) FROM public.user_achievements
         WHERE user_id = v_user AND earned_at >= v_day_start AND metadata->>'verified' = 'false') >= MAX_UNVERIFIED_PER_DAY THEN
      RETURN false;
    END IF;
  ELSIF (SELECT count(*) FROM public.user_achievements
          WHERE user_id = v_user AND earned_at >= v_day_start
            AND COALESCE(metadata->>'verified', 'true') <> 'false') >= MAX_UNLOCKS_PER_DAY THEN
    RETURN false;
  END IF;

  INSERT INTO public.user_achievements(user_id, achievement_id, metadata)
  VALUES (v_user, v_ach.id, COALESCE(p_meta, '{}'::jsonb) || jsonb_build_object('verified', v_verdict = 'ok'))
  ON CONFLICT (user_id, achievement_id) DO NOTHING;
  GET DIAGNOSTICS v_inserted = ROW_COUNT;
  IF v_inserted = 0 THEN RETURN false; END IF;

  -- Sin regla en el servidor: el logro (y su cosmético) sí, la XP y las Fichas no.
  IF v_verdict <> 'ok' THEN RETURN true; END IF;

  -- XP una sola vez en la vida por (usuario, logro)
  INSERT INTO public.achievement_xp_awards (user_id, achievement_id, xp)
  VALUES (v_user, v_ach.id, COALESCE(v_ach.points, 0))
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_paid = ROW_COUNT;
  IF v_paid > 0 AND COALESCE(v_ach.points, 0) > 0 THEN
    -- award_xp desde acá corre como owner → ruta confiable (ver 2026-11-24-04)
    PERFORM public.award_xp(v_ach.points, 'achievement', NULL, NULL, jsonb_build_object('achievement', p_code));
  END IF;

  RETURN true;
END$$;
REVOKE ALL ON FUNCTION public.unlock_achievement(text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.unlock_achievement(text, jsonb) TO authenticated;

COMMIT;

-- ─── Verificación (correr aparte) ──────────────────────────────────
-- Qué diría el servidor de cada logro para un usuario (como postgres):
--   SELECT a.code, public._achievement_check('<uid>', a.code) FROM public.achievements a WHERE a.active ORDER BY 1;
-- Logros ya otorgados que hoy NO pasarían la regla (para revisar a mano, no se tocan):
--   SELECT ua.user_id, a.code FROM public.user_achievements ua JOIN public.achievements a ON a.id = ua.achievement_id
--    WHERE public._achievement_check(ua.user_id, a.code) = 'no';

-- ─── ROLLBACK ───────────────────────────────────────────────────────
-- BEGIN;
--   -- unlock_achievement: re-ejecutar el bloque de 2026-11-24-05-logros.sql
--   -- (o backup_20261201.s1_functions.def WHERE proname = 'unlock_achievement').
--   DROP FUNCTION IF EXISTS public._achievement_check(UUID, TEXT);
-- COMMIT;
