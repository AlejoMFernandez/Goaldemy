-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — S1 · 01 · XP DE JUEGO SÓLO CONTRA UNA PARTIDA REAL
-- ════════════════════════════════════════════════════════════════════
--  PROBLEMA (auditoría dic-2026, sección d, hallazgos 2 y 7):
--   · award_game_xp(slug, monto) y award_xp('correct_answer', monto) le creen
--     el monto al cliente: 5.000 XP/día sin jugar, y hasta 305.000 insertando
--     sesiones vacías por REST (el tope diario crecía con las sesiones).
--   · game_sessions: el trigger de 2026-11-24-07 sólo pone un tope fijo de 10
--     sesiones por juego y día; el límite real "1 desafío + intentos extra"
--     (challenge_attempts_allowed) no se aplica en el servidor.
--
--  QUÉ HACE:
--   0. Backup de las funciones que reemplaza en backup_20261201.s1_functions.
--   1. game_xp_rules: tabla de configuración por juego (XP base máxima por
--      partida y duración mínima plausible). Valores sacados del cliente
--      (src/services/games.js, time-bonus.js y cada src/pages/games/*), ver
--      docs/seguridad/S1-economia.md.
--   2. game_session_xp_claims: 1 cobro de XP por partida (PK session_id).
--   3. xp_events.verified (default true): false = XP que no sale de una
--      partida validada ni de un cálculo del servidor. Los eventos semanales y
--      la liga cuentan sólo verified (ver 02). Un trigger marca como no
--      verificadas las bienvenidas con aciertos declarados (guest/reto/carrera).
--   4. _award_session_xp(): núcleo. Sólo acredita contra una game_sessions
--      PROPIA, de modo desafío, empezada hace menos de 3 h, con duración mínima
--      del juego y que no cobró antes. Monto: min(pedido, tope del juego) ×
--      multiplicador del plan (leído de la base). Tope diario: 8.000 base × mult.
--   5. RPC nueva claim_session_xp(session_id, base, meta): la usa el cliente
--      nuevo DESPUÉS de cerrar la partida (exige ended_at).
--      Las firmas viejas siguen andando (clientes viejos / app nativa sin
--      actualizar): award_game_xp y award_xp('correct_answer') buscan solas la
--      última partida sin cobrar de ese juego (aceptan una abierta, porque el
--      cliente viejo cobra antes de cerrar) y le aplican las mismas reglas.
--      Sin partida → 0 XP.
--   6. tg_game_sessions_guard (reemplaza al de 07):
--      INSERT del cliente: modo siempre 'challenge'; no más partidas de las
--        permitidas hoy (1 + intentos extra comprados, challenge_attempts_allowed),
--        serializado por (usuario, juego) para que dos INSERT en paralelo no pasen.
--      UPDATE del cliente: id, user_id, game_id, started_at, metadata.mode y
--        metadata.difficulty inmutables; ended_at = now(); terminada = congelada
--        (sólo se acepta metadata.xpView, como antes); cerrar una partida
--        después de 6 h de empezada la deja como derrota.
--
--  CLIENTE: la rama seguridad/s1-economia llama claim_session_xp después de
--  completeChallengeSession y cae a la ruta vieja si la RPC no existe. Se puede
--  deployar antes o después de este SQL. Los clientes viejos siguen cobrando
--  (por la ruta de compatibilidad) mientras jueguen partidas reales.
--
--  RIESGO: Medio.
--   · Un juego nuevo sin fila en game_xp_rules usa el tope por defecto (400 base).
--   · Si un juego legítimo superara su tope, se recorta: los topes tienen ~15 %
--     de margen sobre el máximo teórico en Difícil.
--   · Si el INSERT de la partida falla por el límite, el juego no arranca (igual
--     que hoy con el tope de 10): el cliente ya muestra "ya usaste tus intentos".
--  IDEMPOTENTE: IF NOT EXISTS / CREATE OR REPLACE / ON CONFLICT.
--  ROLLBACK: bloque comentado al final.
-- ════════════════════════════════════════════════════════════════════

BEGIN;

-- ─── 0. Backup ──────────────────────────────────────────────────────
CREATE SCHEMA IF NOT EXISTS backup_20261201;
REVOKE ALL ON SCHEMA backup_20261201 FROM PUBLIC, anon, authenticated;
CREATE TABLE IF NOT EXISTS backup_20261201.s1_functions AS
  SELECT p.proname, pg_get_function_identity_arguments(p.oid) AS args, pg_get_functiondef(p.oid) AS def, now() AS saved_at
    FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN (
       -- 01
       '_award_game_xp_checked', 'award_game_xp', 'award_xp_client', 'tg_game_sessions_guard',
       -- 02
       '_event_points', 'get_active_event', '_league_week_xp', 'get_my_league',
       -- 03
       'unlock_achievement',
       -- 04
       'claim_referral', 'get_referral_stats', 'claim_guest_game_reward', 'claim_daily_challenge', 'claim_progressive'
     );
ALTER TABLE backup_20261201.s1_functions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON backup_20261201.s1_functions FROM PUBLIC, anon, authenticated;

-- ─── 1. Configuración por juego ─────────────────────────────────────
-- max_base_xp: XP BASE (sin multiplicador del plan) máxima de UNA partida, con
--   ~15 % de margen sobre el máximo teórico en Difícil.
-- min_seconds: duración mínima plausible de una partida que da XP (desde que se
--   crea la sesión, que es antes del pitazo inicial). Baja a propósito: sólo
--   frena el "crear y cobrar" automático, no a un jugador rápido.
CREATE TABLE IF NOT EXISTS public.game_xp_rules (
  slug        TEXT PRIMARY KEY,
  max_base_xp INTEGER NOT NULL CHECK (max_base_xp >= 0),
  min_seconds INTEGER NOT NULL DEFAULT 5 CHECK (min_seconds >= 0),
  clock       BOOLEAN NOT NULL DEFAULT false,   -- contrarreloj (CLOCK_GAMES de achievement-rules.js)
  active      BOOLEAN NOT NULL DEFAULT true,    -- cuenta como "juego activo" para los logros de "todos los juegos"
  note        TEXT,
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.game_xp_rules ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "game_xp_rules read" ON public.game_xp_rules;
CREATE POLICY "game_xp_rules read" ON public.game_xp_rules FOR SELECT TO authenticated USING (true);
REVOKE ALL ON public.game_xp_rules FROM anon, authenticated;
GRANT SELECT ON public.game_xp_rules TO authenticated;

INSERT INTO public.game_xp_rules (slug, max_base_xp, min_seconds, clock, note) VALUES
  ('guess-player',    1000, 8, true,  'Difícil: 10 × 30 × 2 (foto borrosa) + ¡Basta! 10 × 30 = 900'),
  ('nationality',      700, 8, true,  'Difícil: 10 × 30 + ¡Basta! 10 × 30 = 600'),
  ('player-position',  700, 8, true,  'Difícil: 10 × 30 + ¡Basta! 10 × 30 = 600'),
  ('shirt-number',     700, 8, true,  'Difícil: 10 × 30 + ¡Basta! 10 × 30 = 600'),
  ('stat-challenge',   700, 8, true,  'Difícil: 10 × 30 + ¡Basta! 10 × 30 = 600'),
  ('who-is',           350, 2, false, 'Difícil: 1 acierto × 300'),
  ('value-order',      350, 2, false, 'Difícil: 7/7 → 300'),
  ('age-order',        350, 2, false, 'Difícil: 7/7 → 300'),
  ('height-order',     350, 2, false, 'Difícil: 7/7 → 300'),
  ('football-wordle',  350, 3, false, 'Difícil: 300 al acertar'),
  ('higher-or-lower',  850, 6, false, 'Difícil: cadena 16 × 30 + 250 = 730'),
  ('connections',      650, 6, false, 'Difícil: 4 grupos × 75 + 250 = 550'),
  ('football-grid',    850, 10, false, 'Difícil: 9 celdas × 50 + 300 = 750'),
  ('once-ideal',       350, 10, false, 'Difícil: 300 al completar')
ON CONFLICT (slug) DO NOTHING;

-- ─── 2. Un cobro por partida ────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.game_session_xp_claims (
  session_id UUID PRIMARY KEY REFERENCES public.game_sessions(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  game_id    UUID,
  requested  INTEGER NOT NULL,          -- lo que pidió el cliente (base)
  base_xp    INTEGER NOT NULL,          -- base aceptada (con tope del juego)
  amount     INTEGER NOT NULL,          -- acreditada (× multiplicador, con tope diario)
  mult       NUMERIC NOT NULL DEFAULT 1,
  path       TEXT NOT NULL,             -- 'session' (cliente nuevo) | 'legacy'
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_gsxc_user_created ON public.game_session_xp_claims(user_id, created_at);
ALTER TABLE public.game_session_xp_claims ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "game_session_xp_claims read own" ON public.game_session_xp_claims;
CREATE POLICY "game_session_xp_claims read own" ON public.game_session_xp_claims
  FOR SELECT TO authenticated USING (user_id = auth.uid());
REVOKE ALL ON public.game_session_xp_claims FROM anon, authenticated;
GRANT SELECT ON public.game_session_xp_claims TO authenticated;

CREATE INDEX IF NOT EXISTS idx_game_sessions_user_game_started ON public.game_sessions(user_id, game_id, started_at DESC);

-- ─── 3. xp_events.verified ──────────────────────────────────────────
-- DEFAULT true: lo histórico y todo lo que acredita el servidor queda verificado.
ALTER TABLE public.xp_events ADD COLUMN IF NOT EXISTS verified BOOLEAN NOT NULL DEFAULT true;
COMMENT ON COLUMN public.xp_events.verified IS
  'false = XP no respaldada por una partida validada ni calculada por el servidor (aciertos declarados). No cuenta para eventos semanales ni liga. Moderación: UPDATE xp_events SET verified=false para sacar XP tramposa de los tableros.';

-- Bienvenidas con aciertos/grado declarados por el cliente: se acreditan
-- (acotadas en sus RPC), pero no cuentan para tableros competitivos.
CREATE OR REPLACE FUNCTION public.tg_xp_events_verified()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.reason IN ('guest_welcome', 'reto_welcome', 'career_mode') THEN
    NEW.verified := false;
  END IF;
  RETURN NEW;
END$$;
REVOKE ALL ON FUNCTION public.tg_xp_events_verified() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS xp_events_verified ON public.xp_events;
CREATE TRIGGER xp_events_verified BEFORE INSERT ON public.xp_events
  FOR EACH ROW EXECUTE FUNCTION public.tg_xp_events_verified();

-- ─── 4. Núcleo: XP contra una partida ───────────────────────────────
-- p_session_id NULL  → ruta de compatibilidad: última partida sin cobrar de
--                      p_game_id (hace falta el juego).
-- p_already_boosted  → el monto viene multiplicado (award_xp del cliente viejo).
-- p_require_ended    → true en la ruta nueva (cobra después de cerrar).
CREATE OR REPLACE FUNCTION public._award_session_xp(
  p_uid UUID, p_session_id UUID, p_game_id UUID, p_amount INTEGER,
  p_already_boosted BOOLEAN, p_require_ended BOOLEAN, p_meta JSONB
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  -- ── CONSTANTES (ajustables; documentadas en docs/seguridad/S1-economia.md) ──
  DAILY_BASE_CAP    CONSTANT INTEGER  := 8000;              -- XP base de partidas por día (ART)
  CLAIM_WINDOW      CONSTANT INTERVAL := interval '3 hours'; -- cobrar dentro de las 3 h de empezada
  DEFAULT_MAX_BASE  CONSTANT INTEGER  := 400;               -- juego sin fila en game_xp_rules
  DEFAULT_MIN_SECS  CONSTANT INTEGER  := 5;
  -- ──────────────────────────────────────────────────────────────────────────
  s           RECORD;
  r           RECORD;
  v_mult      NUMERIC := 1.0;
  v_req       INTEGER;
  v_base      INTEGER;
  v_amount    INTEGER;
  v_cap_day   INTEGER;
  v_used      BIGINT;
  v_elapsed   NUMERIC;
  v_path      TEXT := CASE WHEN p_session_id IS NULL THEN 'legacy' ELSE 'session' END;
  v_day_start TIMESTAMPTZ := (public.app_today()::timestamp AT TIME ZONE 'America/Argentina/Buenos_Aires');
  v_ev        public.xp_events;
BEGIN
  IF p_uid IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'auth'); END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN RETURN jsonb_build_object('ok', false, 'error', 'zero'); END IF;
  IF p_session_id IS NULL AND p_game_id IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'no_session'); END IF;

  -- Serializa por usuario (mismo lock que la versión anterior).
  PERFORM pg_advisory_xact_lock(hashtext('xp:' || p_uid::text));

  -- Partida
  IF p_session_id IS NOT NULL THEN
    SELECT gs.* INTO s FROM public.game_sessions gs
     WHERE gs.id = p_session_id AND gs.user_id = p_uid;
  ELSIF p_game_id IS NOT NULL THEN
    SELECT gs.* INTO s FROM public.game_sessions gs
     WHERE gs.user_id = p_uid AND gs.game_id = p_game_id
       AND gs.started_at >= now() - CLAIM_WINDOW
       AND COALESCE(gs.metadata->>'mode', 'challenge') = 'challenge'
       AND NOT EXISTS (SELECT 1 FROM public.game_session_xp_claims c WHERE c.session_id = gs.id)
     ORDER BY gs.started_at DESC
     LIMIT 1;
  END IF;
  IF s.id IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'no_session'); END IF;
  IF p_game_id IS NOT NULL AND s.game_id <> p_game_id THEN
    RETURN jsonb_build_object('ok', false, 'error', 'wrong_game');
  END IF;
  IF COALESCE(s.metadata->>'mode', 'challenge') <> 'challenge' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'not_challenge');
  END IF;
  IF s.started_at < now() - CLAIM_WINDOW THEN
    RETURN jsonb_build_object('ok', false, 'error', 'expired');
  END IF;
  IF p_require_ended AND s.ended_at IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'not_ended');
  END IF;
  IF EXISTS (SELECT 1 FROM public.game_session_xp_claims c WHERE c.session_id = s.id) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'already_claimed');
  END IF;

  -- Reglas del juego
  SELECT x.max_base_xp, x.min_seconds INTO r
    FROM public.games g JOIN public.game_xp_rules x ON x.slug = g.slug
   WHERE g.id = s.game_id;
  v_elapsed := EXTRACT(EPOCH FROM (COALESCE(s.ended_at, now()) - s.started_at));
  IF v_elapsed < COALESCE(r.min_seconds, DEFAULT_MIN_SECS) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'too_fast');
  END IF;

  -- Multiplicador del plan, leído de la base (no del cliente)
  SELECT COALESCE(pl.xp_multiplier, 1.0) INTO v_mult
    FROM public.subscriptions su JOIN public.plans pl ON pl.slug = su.plan_slug
   WHERE su.user_id = p_uid AND su.status = 'active'
     AND (su.current_period_end IS NULL OR su.current_period_end > now())
   LIMIT 1;
  v_mult := LEAST(GREATEST(COALESCE(v_mult, 1.0), 1.0), 3.0);

  v_req  := CASE WHEN p_already_boosted THEN floor(p_amount / v_mult)::int ELSE p_amount END;
  v_base := LEAST(v_req, COALESCE(r.max_base_xp, DEFAULT_MAX_BASE));
  v_amount := round(v_base * v_mult)::int;

  -- Tope diario (XP de partidas acreditada hoy)
  v_cap_day := round(DAILY_BASE_CAP * v_mult)::int;
  SELECT COALESCE(sum(amount), 0) INTO v_used FROM public.xp_events
   WHERE user_id = p_uid AND reason = 'correct_answer' AND created_at >= v_day_start;
  v_amount := LEAST(v_amount, GREATEST(0, v_cap_day - v_used)::int);

  -- El cobro queda registrado aunque el tope diario lo deje en 0 (1 por partida).
  INSERT INTO public.game_session_xp_claims (session_id, user_id, game_id, requested, base_xp, amount, mult, path)
  VALUES (s.id, p_uid, s.game_id, v_req, v_base, v_amount, v_mult, v_path);

  IF v_amount <= 0 THEN
    RETURN jsonb_build_object('ok', true, 'xp', 0, 'capped', 'daily');
  END IF;

  INSERT INTO public.xp_events (user_id, game_id, amount, reason, session_id, meta, verified)
  VALUES (p_uid, s.game_id, v_amount, 'correct_answer', s.id,
          COALESCE(p_meta, '{}'::jsonb) || jsonb_build_object('source', 'client', 'path', v_path,
            'requested', v_req, 'base', v_base, 'mult', v_mult),
          true)
  RETURNING * INTO v_ev;

  RETURN jsonb_build_object('ok', true, 'xp', v_amount, 'base', v_base, 'mult', v_mult,
                            'capped', CASE WHEN v_base < v_req THEN 'game' WHEN round(v_base * v_mult)::int > v_amount THEN 'daily' END,
                            'event_id', v_ev.id);
END$$;
REVOKE ALL ON FUNCTION public._award_session_xp(UUID, UUID, UUID, INTEGER, BOOLEAN, BOOLEAN, JSONB) FROM PUBLIC, anon, authenticated;

-- Firma vieja (la usan award_xp_client y award_game_xp de 04): ahora pasa por el núcleo.
CREATE OR REPLACE FUNCTION public._award_game_xp_checked(
  p_uid UUID, p_amount INTEGER, p_already_boosted BOOLEAN,
  p_game_id UUID, p_session_id UUID, p_meta JSONB
) RETURNS public.xp_events
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_res JSONB;
  v_ev  public.xp_events;
BEGIN
  v_res := public._award_session_xp(p_uid, p_session_id, p_game_id, p_amount, p_already_boosted, false, p_meta);
  IF (v_res->>'event_id') IS NOT NULL THEN
    SELECT * INTO v_ev FROM public.xp_events WHERE id = (v_res->>'event_id')::uuid;
  END IF;
  RETURN v_ev;   -- NULL si no acreditó (mismo contrato que antes)
END$$;
REVOKE ALL ON FUNCTION public._award_game_xp_checked(UUID, INTEGER, BOOLEAN, UUID, UUID, JSONB) FROM PUBLIC, anon, authenticated;

-- ─── 5. RPCs del cliente ────────────────────────────────────────────
-- Nueva: cobrar la XP de una partida ya cerrada. p_base_amount = XP base (sin plan).
CREATE OR REPLACE FUNCTION public.claim_session_xp(p_session_id UUID, p_base_amount INTEGER, p_meta JSONB DEFAULT '{}'::jsonb)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid UUID := auth.uid();
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  IF p_session_id IS NULL THEN RETURN json_build_object('ok', false, 'error', 'no_session'); END IF;
  RETURN public._award_session_xp(uid, p_session_id, NULL, GREATEST(0, COALESCE(p_base_amount, 0)), false, true,
           COALESCE(p_meta, '{}'::jsonb))::json;
END$$;
REVOKE ALL ON FUNCTION public.claim_session_xp(UUID, INTEGER, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_session_xp(UUID, INTEGER, JSONB) TO authenticated;

-- Vieja (VITE_SERVER_ECONOMY=1): misma firma y respuesta. Si meta trae
-- session_id lo usa; si no, busca la última partida sin cobrar del juego.
CREATE OR REPLACE FUNCTION public.award_game_xp(p_game_slug TEXT, p_base_amount INTEGER, p_meta JSONB DEFAULT '{}'::jsonb)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid   UUID := auth.uid();
  v_gid UUID;
  v_sid UUID;
  v_res JSONB;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  SELECT id INTO v_gid FROM public.games WHERE slug = p_game_slug;
  IF v_gid IS NULL THEN RETURN json_build_object('ok', true, 'xp', 0); END IF;
  IF COALESCE(p_meta->>'session_id', '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    v_sid := (p_meta->>'session_id')::uuid;
  END IF;
  v_res := public._award_session_xp(uid, v_sid, v_gid, p_base_amount, false, false,
             COALESCE(p_meta, '{}'::jsonb) || jsonb_build_object('game', p_game_slug));
  RETURN json_build_object('ok', true, 'xp', COALESCE((v_res->>'xp')::int, 0));
END$$;
REVOKE ALL ON FUNCTION public.award_game_xp(TEXT, INTEGER, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.award_game_xp(TEXT, INTEGER, JSONB) TO authenticated;

-- award_xp desde el cliente (misma firma que 04). Igual que antes salvo que
-- 'correct_answer' ahora exige partida (la pasada o la última sin cobrar).
CREATE OR REPLACE FUNCTION public.award_xp_client(
  p_amount int,
  p_reason text default 'correct_answer',
  p_game_id uuid default null,
  p_session_id uuid default null,
  p_meta jsonb default '{}'::jsonb
) RETURNS void   -- en prod es void (ver 2026-11-24-04); no cambiar el tipo
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid UUID := auth.uid();
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF p_reason = 'correct_answer' THEN
    PERFORM public._award_game_xp_checked(uid, p_amount, true, p_game_id, p_session_id, p_meta);
    RETURN;
  ELSIF p_reason = 'level_up_bonus' THEN
    PERFORM public._grant_level_up_bonuses(uid);   -- el monto del cliente se ignora
    RETURN;
  END IF;
  RAISE EXCEPTION 'XP reason not allowed from client: %', p_reason USING ERRCODE = '42501';
END$$;
REVOKE ALL ON FUNCTION public.award_xp_client(int, text, uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.award_xp_client(int, text, uuid, uuid, jsonb) TO authenticated;

-- ─── 6. game_sessions: intentos permitidos y columnas inmutables ────
-- Chequeo del INSERT (SECURITY DEFINER: challenge_attempts_allowed no es
-- ejecutable por authenticated). Sólo mira al usuario logueado.
CREATE OR REPLACE FUNCTION public._session_insert_check(p_game_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  MAX_SESSIONS_PER_GAME_DAY CONSTANT INTEGER := 10;   -- techo absoluto (como en 07)
  uid       UUID := auth.uid();
  v_allowed INTEGER;
  v_count   INTEGER;
BEGIN
  IF uid IS NULL OR p_game_id IS NULL THEN RETURN; END IF;
  -- Dos INSERT en paralelo del mismo juego no pueden pasar los dos.
  PERFORM pg_advisory_xact_lock(hashtext('gs:' || uid::text || ':' || p_game_id::text));
  SELECT count(*) INTO v_count FROM public.game_sessions
   WHERE user_id = uid AND game_id = p_game_id
     AND started_at >= public._day_start(public.app_today())
     AND COALESCE(metadata->>'mode', 'challenge') = 'challenge';
  v_allowed := LEAST(public.challenge_attempts_allowed(uid, p_game_id), MAX_SESSIONS_PER_GAME_DAY);
  IF v_count >= v_allowed THEN
    RAISE EXCEPTION 'Ya usaste tus intentos de hoy en este juego' USING ERRCODE = '54000';
  END IF;
END$$;
REVOKE ALL ON FUNCTION public._session_insert_check(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._session_insert_check(UUID) TO authenticated;

-- SECURITY INVOKER a propósito: current_user dice si escribe el cliente.
CREATE OR REPLACE FUNCTION public.tg_game_sessions_guard()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  LATE_CLOSE CONSTANT INTERVAL := interval '6 hours';
BEGIN
  IF current_user NOT IN ('anon', 'authenticated') THEN
    RETURN NEW;   -- servidor / service_role / SQL Editor: sin restricciones
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.started_at  := now();
    NEW.ended_at    := NULL;
    NEW.score_final := NULL;
    NEW.xp_earned   := 0;
    NEW.metadata    := COALESCE(NEW.metadata, '{}'::jsonb) || jsonb_build_object('mode', 'challenge');
    PERFORM public._session_insert_check(NEW.game_id);
    RETURN NEW;
  END IF;

  -- UPDATE
  NEW.id         := OLD.id;
  NEW.user_id    := OLD.user_id;
  NEW.game_id    := OLD.game_id;
  NEW.started_at := OLD.started_at;
  NEW.metadata   := COALESCE(NEW.metadata, '{}'::jsonb);
  IF OLD.metadata ? 'mode' THEN
    NEW.metadata := jsonb_set(NEW.metadata, '{mode}', OLD.metadata->'mode');
  END IF;
  IF OLD.metadata ? 'difficulty' THEN
    NEW.metadata := jsonb_set(NEW.metadata, '{difficulty}', OLD.metadata->'difficulty');
  END IF;

  IF OLD.ended_at IS NOT NULL THEN
    -- Ya terminada: congelada. Sólo se acepta metadata.xpView.
    NEW.ended_at    := OLD.ended_at;
    NEW.score_final := OLD.score_final;
    NEW.xp_earned   := OLD.xp_earned;
    NEW.metadata    := CASE WHEN NEW.metadata ? 'xpView'
                            THEN OLD.metadata || jsonb_build_object('xpView', NEW.metadata->'xpView')
                            ELSE OLD.metadata END;
  ELSIF NEW.ended_at IS NOT NULL THEN
    NEW.ended_at := now();   -- hora del servidor
    -- Una partida que se cierra horas después no puede quedar como victoria.
    IF now() - OLD.started_at > LATE_CLOSE THEN
      NEW.metadata := NEW.metadata || jsonb_build_object('result', 'loss', 'lateClose', true);
    END IF;
  END IF;

  RETURN NEW;
END$$;

DROP TRIGGER IF EXISTS game_sessions_guard ON public.game_sessions;
CREATE TRIGGER game_sessions_guard
  BEFORE INSERT OR UPDATE ON public.game_sessions
  FOR EACH ROW EXECUTE FUNCTION public.tg_game_sessions_guard();

COMMIT;

-- ─── Verificación (correr aparte, logueado como un usuario de prueba) ─
--   rpc('award_game_xp',{p_game_slug:'guess-player',p_base_amount:5000})      → {ok:true, xp:0} sin partida
--   from('game_sessions').insert({user_id:yo, game_id:G}) ×2 el mismo día     → el 2.º: error 54000
--   rpc('claim_session_xp',{p_session_id:S, p_base_amount:99999}) con S abierta → {ok:false,error:'not_ended'}
--   …con S cerrada (≥ min_seconds)                                            → xp = max_base_xp × mult
--   …otra vez                                                                 → {ok:false,error:'already_claimed'}
-- SELECT slug, max_base_xp, min_seconds FROM game_xp_rules ORDER BY slug;

-- ─── ROLLBACK ───────────────────────────────────────────────────────
-- BEGIN;
--   -- Funciones: re-ejecutar backup_20261201.s1_functions.def de
--   --   _award_game_xp_checked, award_game_xp, award_xp_client y tg_game_sessions_guard.
--   DROP FUNCTION IF EXISTS public.claim_session_xp(UUID, INTEGER, JSONB);
--   DROP FUNCTION IF EXISTS public._award_session_xp(UUID, UUID, UUID, INTEGER, BOOLEAN, BOOLEAN, JSONB);
--   DROP FUNCTION IF EXISTS public._session_insert_check(UUID);   -- después de restaurar el trigger viejo
--   DROP TRIGGER IF EXISTS xp_events_verified ON public.xp_events;
--   DROP FUNCTION IF EXISTS public.tg_xp_events_verified();
--   -- Pueden quedar (no molestan): game_xp_rules, game_session_xp_claims, xp_events.verified.
-- COMMIT;
