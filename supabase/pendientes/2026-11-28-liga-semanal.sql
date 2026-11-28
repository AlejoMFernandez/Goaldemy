-- ============================================================
-- PENDIENTE · NO APLICADO · 2026-11-28 (rama feat/liga-eventos)
-- QUÉ: LIGA SEMANAL POR DIVISIONES (estilo ligas de Duolingo).
--      6 divisiones: Potrero → Barrio → Ascenso → Primera → Copa → Gloria.
--      Grupos de hasta 30 jugadores de la misma división, armados cuando cada
--      uno juega su primera partida de la semana (lunes 00:00 hora Argentina).
--      Puntos = XP de la semana (xp_events). Al cierre: top 5 suben, últimos 5
--      bajan, Fichas por puesto y un título exclusivo para el 1.° de cada división.
-- POR QUÉ: un motivo para volver todos los días y un premio que no se compra.
-- CÓMO: tablas league_divisions / user_league / league_groups / league_members,
--      RPCs get_my_league(), join_week_league(), mark_league_result_seen() y la
--      función de cierre close_league_week() (sólo servidor, para pg_cron).
--      Un trigger sobre xp_events mete al jugador en su grupo con su primera XP
--      de la semana (el cliente no tiene que hacer nada). El trigger nunca puede
--      romper el alta de XP: cualquier error se traga.
-- SEGURIDAD: premios sólo los da close_league_week() (sin GRANT a nadie).
--      Las tablas tienen RLS y no tienen políticas de escritura: todo pasa por
--      funciones SECURITY DEFINER.
-- DEPENDE DE: xp_events, user_profiles, cosmetics, user_cosmetics, award_fichas,
--      grant_cosmetic (todas existen en prod).
-- IDEMPOTENTE: IF NOT EXISTS / CREATE OR REPLACE / ON CONFLICT.
-- ROLLBACK: bloque comentado al final.
-- ============================================================

BEGIN;

-- ─── 1. Divisiones (catálogo fijo) ──────────────────────────
CREATE TABLE IF NOT EXISTS public.league_divisions (
  tier              SMALLINT PRIMARY KEY CHECK (tier BETWEEN 1 AND 6),
  key               TEXT NOT NULL UNIQUE,
  name              TEXT NOT NULL,
  promote_count     INTEGER NOT NULL DEFAULT 5,
  demote_count      INTEGER NOT NULL DEFAULT 5,
  group_size        INTEGER NOT NULL DEFAULT 30,
  prize_top         INTEGER[] NOT NULL,          -- Fichas por puesto 1..N
  prize_rest        INTEGER NOT NULL DEFAULT 0,  -- Fichas del resto (participación)
  champion_cosmetic TEXT                          -- cosmético exclusivo del 1.°
);
ALTER TABLE public.league_divisions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "League divisions public read" ON public.league_divisions;
CREATE POLICY "League divisions public read" ON public.league_divisions FOR SELECT USING (true);

-- Títulos exclusivos (unlock_level 999 + sin logro = sólo por grant).
INSERT INTO public.cosmetics (code, type, name, rarity, style_key, unlock_level, premium_only, sort_order)
VALUES
  ('title_liga_potrero', 'title', 'Campeón del Potrero', 'rare',      NULL, 999, false, 900),
  ('title_liga_barrio',  'title', 'Campeón del Barrio',  'rare',      NULL, 999, false, 901),
  ('title_liga_ascenso', 'title', 'Campeón del Ascenso', 'epic',      NULL, 999, false, 902),
  ('title_liga_primera', 'title', 'Campeón de Primera',  'epic',      NULL, 999, false, 903),
  ('title_liga_copa',    'title', 'Rey de Copas',        'legendary', NULL, 999, false, 904),
  ('title_liga_gloria',  'title', 'Gloria Eterna',       'legendary', NULL, 999, false, 905)
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.league_divisions (tier, key, name, prize_top, prize_rest, champion_cosmetic) VALUES
  (1, 'potrero', 'Potrero', ARRAY[300,200,150,100,100, 60,60,60,60,60], 20, 'title_liga_potrero'),
  (2, 'barrio',  'Barrio',  ARRAY[400,280,200,140,140, 80,80,80,80,80], 25, 'title_liga_barrio'),
  (3, 'ascenso', 'Ascenso', ARRAY[500,350,250,180,180,100,100,100,100,100], 30, 'title_liga_ascenso'),
  (4, 'primera', 'Primera', ARRAY[650,450,320,220,220,120,120,120,120,120], 40, 'title_liga_primera'),
  (5, 'copa',    'Copa',    ARRAY[800,560,400,280,280,150,150,150,150,150], 50, 'title_liga_copa'),
  (6, 'gloria',  'Gloria',  ARRAY[1000,700,500,350,350,200,200,200,200,200], 60, 'title_liga_gloria')
ON CONFLICT (tier) DO NOTHING;
-- Gloria no sube (no hay división 7) y Potrero no baja: lo resuelve close_league_week().

-- ─── 2. División actual de cada jugador ─────────────────────
CREATE TABLE IF NOT EXISTS public.user_league (
  user_id    UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  division   SMALLINT NOT NULL DEFAULT 1 REFERENCES public.league_divisions(tier),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.user_league ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "User league read own" ON public.user_league;
CREATE POLICY "User league read own" ON public.user_league FOR SELECT USING (auth.uid() = user_id);

-- ─── 3. Grupos y miembros por semana ────────────────────────
CREATE TABLE IF NOT EXISTS public.league_groups (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  week_start DATE NOT NULL,                 -- lunes (hora Argentina)
  division   SMALLINT NOT NULL REFERENCES public.league_divisions(tier),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  closed_at  TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_league_groups_week ON public.league_groups(week_start, division);
ALTER TABLE public.league_groups ENABLE ROW LEVEL SECURITY;
-- Sin políticas: se lee sólo por get_my_league().

CREATE TABLE IF NOT EXISTS public.league_members (
  week_start     DATE NOT NULL,
  user_id        UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  group_id       UUID NOT NULL REFERENCES public.league_groups(id) ON DELETE CASCADE,
  division       SMALLINT NOT NULL,
  joined_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  -- Se completan al cierre:
  final_xp       INTEGER,
  final_rank     INTEGER,
  outcome        TEXT CHECK (outcome IN ('up','down','stay')),
  new_division   SMALLINT,
  prize_fichas   INTEGER NOT NULL DEFAULT 0,
  prize_cosmetic TEXT,
  result_seen_at TIMESTAMPTZ,
  PRIMARY KEY (week_start, user_id)
);
CREATE INDEX IF NOT EXISTS idx_league_members_group ON public.league_members(group_id);
CREATE INDEX IF NOT EXISTS idx_league_members_user ON public.league_members(user_id, week_start DESC);
ALTER TABLE public.league_members ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "League members read own" ON public.league_members;
CREATE POLICY "League members read own" ON public.league_members FOR SELECT USING (auth.uid() = user_id);

-- Para sumar la XP de la semana rápido.
CREATE INDEX IF NOT EXISTS idx_xp_events_user_created ON public.xp_events(user_id, created_at);

-- ─── 4. Helpers de semana (hora Argentina) ──────────────────
CREATE OR REPLACE FUNCTION public.league_week_start(p_at TIMESTAMPTZ DEFAULT now())
RETURNS DATE LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT date_trunc('week', (p_at AT TIME ZONE 'America/Argentina/Buenos_Aires'))::date;
$$;

-- Instante (timestamptz) en que arranca una semana: lunes 00:00 ART.
CREATE OR REPLACE FUNCTION public.league_week_ts(p_week DATE)
RETURNS TIMESTAMPTZ LANGUAGE sql IMMUTABLE SET search_path = public AS $$
  SELECT (p_week::timestamp AT TIME ZONE 'America/Argentina/Buenos_Aires');
$$;

-- XP de un usuario en la semana p_week.
CREATE OR REPLACE FUNCTION public._league_week_xp(p_uid UUID, p_week DATE)
RETURNS INTEGER LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT COALESCE(SUM(amount), 0)::int FROM public.xp_events
   WHERE user_id = p_uid
     AND created_at >= public.league_week_ts(p_week)
     AND created_at <  public.league_week_ts(p_week + 7);
$$;

-- ─── 5. Entrar al grupo de la semana (interno) ──────────────
CREATE OR REPLACE FUNCTION public._league_join(p_uid UUID)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_week  DATE := public.league_week_start();
  v_div   SMALLINT;
  v_size  INTEGER;
  v_group UUID;
BEGIN
  IF p_uid IS NULL THEN RETURN NULL; END IF;

  SELECT group_id INTO v_group FROM public.league_members WHERE week_start = v_week AND user_id = p_uid;
  IF v_group IS NOT NULL THEN RETURN v_group; END IF;

  INSERT INTO public.user_league (user_id) VALUES (p_uid) ON CONFLICT (user_id) DO NOTHING;
  SELECT division INTO v_div FROM public.user_league WHERE user_id = p_uid;
  SELECT group_size INTO v_size FROM public.league_divisions WHERE tier = v_div;

  -- Un solo armado a la vez por (semana, división): no se pasan de 30.
  PERFORM pg_advisory_xact_lock(hashtext('fulvo_league_' || v_week::text || '_' || v_div::text));

  SELECT g.id INTO v_group
    FROM public.league_groups g
   WHERE g.week_start = v_week AND g.division = v_div AND g.closed_at IS NULL
     AND (SELECT count(*) FROM public.league_members m WHERE m.group_id = g.id) < COALESCE(v_size, 30)
   ORDER BY g.created_at
   LIMIT 1;

  IF v_group IS NULL THEN
    INSERT INTO public.league_groups (week_start, division) VALUES (v_week, v_div) RETURNING id INTO v_group;
  END IF;

  INSERT INTO public.league_members (week_start, user_id, group_id, division)
  VALUES (v_week, p_uid, v_group, v_div)
  ON CONFLICT (week_start, user_id) DO NOTHING;

  SELECT group_id INTO v_group FROM public.league_members WHERE week_start = v_week AND user_id = p_uid;
  RETURN v_group;
END$$;

-- ─── 6. RPC: join_week_league() ─────────────────────────────
-- Sólo entra quien ya jugó esta semana (tiene XP desde el lunes 00:00 ART).
CREATE OR REPLACE FUNCTION public.join_week_league()
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid UUID := auth.uid(); v_group UUID;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  IF public._league_week_xp(uid, public.league_week_start()) <= 0 THEN
    RETURN json_build_object('ok', false, 'error', 'not_played');
  END IF;
  v_group := public._league_join(uid);
  RETURN json_build_object('ok', v_group IS NOT NULL, 'group_id', v_group);
END$$;

-- ─── 7. Trigger: la primera XP de la semana te mete en tu grupo ──
CREATE OR REPLACE FUNCTION public.trg_league_autojoin()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.user_id IS NOT NULL AND NEW.amount > 0 AND NOT EXISTS (
       SELECT 1 FROM public.league_members
        WHERE week_start = public.league_week_start() AND user_id = NEW.user_id) THEN
    BEGIN
      PERFORM public._league_join(NEW.user_id);
    EXCEPTION WHEN OTHERS THEN
      -- La liga nunca puede frenar el alta de XP.
      RAISE WARNING '[liga] autojoin falló para %: %', NEW.user_id, SQLERRM;
    END;
  END IF;
  RETURN NEW;
END$$;

DROP TRIGGER IF EXISTS league_autojoin ON public.xp_events;
CREATE TRIGGER league_autojoin
  AFTER INSERT ON public.xp_events
  FOR EACH ROW EXECUTE FUNCTION public.trg_league_autojoin();

-- ─── 8. RPC: get_my_league() ────────────────────────────────
-- Devuelve la división, el grupo con la XP en vivo, la tabla de premios y,
-- si hay, el resultado de una semana cerrada que todavía no viste.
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

-- ─── 9. RPC: marcar el resultado como visto ─────────────────
CREATE OR REPLACE FUNCTION public.mark_league_result_seen(p_week DATE)
RETURNS VOID LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE public.league_members SET result_seen_at = now()
   WHERE user_id = auth.uid() AND week_start = p_week AND final_rank IS NOT NULL AND result_seen_at IS NULL;
$$;

-- ─── 10. Cierre semanal (SÓLO servidor / pg_cron) ───────────
-- Cierra todos los grupos abiertos de semanas ya terminadas (por defecto, todo lo
-- anterior a la semana en curso). Idempotente: un grupo cerrado no se toca más.
-- Reglas:
--   · rank por XP de la semana (empate: entró antes al grupo).
--   · suben los primeros promote_count (salvo Gloria); bajan los últimos
--     demote_count (salvo Potrero). En grupos chicos nadie sube y baja a la vez:
--     sólo baja quien quedó por debajo de max(n − demote, promote).
--   · Fichas: prize_top[rank] o prize_rest. Título exclusivo al 1.° (con XP > 0).
CREATE OR REPLACE FUNCTION public.close_league_week(p_before DATE DEFAULT NULL)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_before DATE := COALESCE(p_before, public.league_week_start());
  g        RECORD;
  m        RECORD;
  d        RECORD;
  v_n      INTEGER;
  v_out    TEXT;
  v_newdiv SMALLINT;
  v_fichas INTEGER;
  v_cos    TEXT;
  v_groups INTEGER := 0;
  v_users  INTEGER := 0;
BEGIN
  FOR g IN
    SELECT * FROM public.league_groups
     WHERE closed_at IS NULL AND week_start < v_before
     ORDER BY week_start, division
     FOR UPDATE SKIP LOCKED
  LOOP
    SELECT * INTO d FROM public.league_divisions WHERE tier = g.division;
    SELECT count(*) INTO v_n FROM public.league_members WHERE group_id = g.id;

    FOR m IN
      SELECT lm.user_id,
             public._league_week_xp(lm.user_id, g.week_start) AS xp,
             row_number() OVER (ORDER BY public._league_week_xp(lm.user_id, g.week_start) DESC, lm.joined_at ASC) AS rk
        FROM public.league_members lm
       WHERE lm.group_id = g.id
    LOOP
      IF m.rk <= d.promote_count AND g.division < 6 AND m.xp > 0 THEN
        v_out := 'up';   v_newdiv := g.division + 1;
      ELSIF g.division > 1 AND m.rk > GREATEST(v_n - d.demote_count, d.promote_count) THEN
        v_out := 'down'; v_newdiv := g.division - 1;
      ELSE
        v_out := 'stay'; v_newdiv := g.division;
      END IF;

      v_fichas := CASE WHEN m.xp <= 0 THEN 0
                       WHEN m.rk <= COALESCE(array_length(d.prize_top, 1), 0) THEN d.prize_top[m.rk]
                       ELSE d.prize_rest END;
      v_cos := CASE WHEN m.rk = 1 AND m.xp > 0 THEN d.champion_cosmetic ELSE NULL END;

      UPDATE public.league_members
         SET final_xp = m.xp, final_rank = m.rk, outcome = v_out, new_division = v_newdiv,
             prize_fichas = v_fichas, prize_cosmetic = v_cos
       WHERE week_start = g.week_start AND user_id = m.user_id;

      INSERT INTO public.user_league (user_id, division, updated_at) VALUES (m.user_id, v_newdiv, now())
        ON CONFLICT (user_id) DO UPDATE SET division = EXCLUDED.division, updated_at = now();

      IF v_fichas > 0 THEN
        PERFORM public.award_fichas(m.user_id, v_fichas, 'league_week',
          json_build_object('week', g.week_start, 'division', g.division, 'rank', m.rk)::jsonb);
      END IF;
      IF v_cos IS NOT NULL THEN
        PERFORM public.grant_cosmetic(m.user_id, v_cos);
      END IF;
      v_users := v_users + 1;
    END LOOP;

    UPDATE public.league_groups SET closed_at = now() WHERE id = g.id;
    v_groups := v_groups + 1;
  END LOOP;

  RETURN json_build_object('ok', true, 'groups', v_groups, 'users', v_users, 'before', v_before);
END$$;

-- ─── 11. Permisos ───────────────────────────────────────────
REVOKE ALL ON FUNCTION public._league_week_xp(UUID, DATE)      FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._league_join(UUID)               FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_league_autojoin()            FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.close_league_week(DATE)          FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.join_week_league()               FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_my_league()                  FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mark_league_result_seen(DATE)    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.join_week_league()            TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_league()               TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_league_result_seen(DATE) TO authenticated;
GRANT EXECUTE ON FUNCTION public.league_week_start(TIMESTAMPTZ) TO authenticated;
GRANT EXECUTE ON FUNCTION public.league_week_ts(DATE)          TO authenticated;

COMMIT;

-- ─── 12. Programar el cierre con pg_cron (correr APARTE, una vez) ──
-- Requiere la extensión pg_cron (Supabase → Database → Extensions → pg_cron).
-- pg_cron usa UTC: lunes 00:05 ART = lunes 03:05 UTC.
--
--   SELECT cron.schedule(
--     'fulvo-cierre-liga-semanal',
--     '5 3 * * 1',
--     $$ SELECT public.close_league_week(); $$
--   );
--
-- Ver / borrar:
--   SELECT * FROM cron.job;
--   SELECT cron.unschedule('fulvo-cierre-liga-semanal');
--
-- Cierre manual (p. ej. para probar en staging):
--   SELECT public.close_league_week();                 -- todo lo anterior a esta semana
--   SELECT public.close_league_week(CURRENT_DATE + 7); -- incluye la semana en curso (¡sólo staging!)

-- ─── ROLLBACK (no correr salvo que quieras sacar la liga) ───
-- BEGIN;
--   SELECT cron.unschedule('fulvo-cierre-liga-semanal');  -- si se programó
--   DROP TRIGGER IF EXISTS league_autojoin ON public.xp_events;
--   DROP FUNCTION IF EXISTS public.trg_league_autojoin();
--   DROP FUNCTION IF EXISTS public.close_league_week(DATE);
--   DROP FUNCTION IF EXISTS public.mark_league_result_seen(DATE);
--   DROP FUNCTION IF EXISTS public.get_my_league();
--   DROP FUNCTION IF EXISTS public.join_week_league();
--   DROP FUNCTION IF EXISTS public._league_join(UUID);
--   DROP FUNCTION IF EXISTS public._league_week_xp(UUID, DATE);
--   DROP FUNCTION IF EXISTS public.league_week_ts(DATE);
--   DROP FUNCTION IF EXISTS public.league_week_start(TIMESTAMPTZ);
--   DROP TABLE IF EXISTS public.league_members;
--   DROP TABLE IF EXISTS public.league_groups;
--   DROP TABLE IF EXISTS public.user_league;
--   DROP TABLE IF EXISTS public.league_divisions;
--   DROP INDEX IF EXISTS public.idx_xp_events_user_created;
--   -- Los títulos title_liga_* quedan si alguien ya los ganó:
--   DELETE FROM public.cosmetics c WHERE c.code LIKE 'title_liga_%'
--     AND NOT EXISTS (SELECT 1 FROM public.user_cosmetics uc WHERE uc.cosmetic_code = c.code);
-- COMMIT;
