-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — S1 · 04 · REFERIDOS, BIENVENIDA DE INVITADO Y CARRERAS
-- ════════════════════════════════════════════════════════════════════
--  DEPENDE DE: 2026-12-01-s1-01-xp-por-partida.sql (game_xp_rules) y de
--  2026-11-24-06 (game_result_reports, claim_guest_game_reward vigente).
--
--  PROBLEMAS (auditoría, hallazgo 9 y "siguientes"):
--   · claim_referral: cada cuenta descartable le daba 150 Fichas al referente
--     en el acto; dos cuentas viejas se podían referir en cruz.
--   · claim_guest_game_reward: hasta 14 juegos × 7 días × (150 XP + 60 F) por
--     cuenta nueva con aciertos inventados.
--   · claim_daily_challenge / claim_progressive: SELECT sin lock y UPDATE sin
--     filtro → N llamadas en paralelo pagaban N veces.
--
--  QUÉ HACE (mismas firmas; respuestas compatibles con el cliente actual):
--   1. Referidos:
--      · El referido tiene que ser una cuenta nueva (≤ 7 días): se cortan los
--        referidos cruzados entre cuentas viejas. Tampoco vale A→B y B→A.
--      · El referido cobra sus 80 Fichas de bienvenida en el acto (como hoy).
--      · Las 150 del REFERENTE quedan pendientes (referral_claims.status =
--        'pending') hasta que el referido juega de verdad: cuenta con ≥ 24 h,
--        ≥ 3 partidas de desafío terminadas en ≥ 2 días distintos. Se liquida
--        solo (trigger sobre game_result_reports, que escribe report_game_result
--        al terminar cada desafío) o en el próximo claim_referral.
--      · Tope por referente: 5 pagos por semana y 50 en total. Lo que pase el
--        tope queda pendiente y se paga cuando haya cupo (próxima partida del
--        referido).
--      · get_referral_stats agrega pending_count (invited_count = todos).
--   2. claim_guest_game_reward: ventana de 72 h desde el alta (antes 7 días),
--      UNA vez por juego en la vida de la cuenta (antes 1 por juego por día),
--      XP con el tope del juego en game_xp_rules, Fichas a la mitad
--      (aciertos × 2 + 10 si fue perfecto, máx. 30). Esa XP no cuenta para
--      liga/eventos (01 la marca verified = false).
--   3. claim_daily_challenge: fila con FOR UPDATE y UPDATE … WHERE claimed =
--      false; si no actualizó, 'already_claimed' y no paga.
--   4. claim_progressive: fila de progreso con FOR UPDATE (la 2.ª llamada
--      espera y ve el progreso ya descontado → 'incomplete').
--   5. REVOKE a anon de estas RPC (antes claim_daily_challenge y
--      claim_progressive eran ejecutables sin login).
--
--  RIESGO: Bajo-medio. El cambio visible: el referente ve sus 150 Fichas
--  cuando su amigo juega 2 días, no al registrarse. El cliente no cambia
--  (claim_referral sigue devolviendo ok + fichas_referred).
--  ROLLBACK: bloque comentado al final.
-- ════════════════════════════════════════════════════════════════════

BEGIN;

-- ─── 1. Referidos ───────────────────────────────────────────────────
ALTER TABLE public.referral_claims ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'paid';
ALTER TABLE public.referral_claims ADD COLUMN IF NOT EXISTS referrer_paid_at TIMESTAMPTZ;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'referral_claims_status_check') THEN
    ALTER TABLE public.referral_claims ADD CONSTRAINT referral_claims_status_check CHECK (status IN ('pending', 'paid'));
  END IF;
END $$;
-- Los ya pagados (antes de S1) quedan 'paid' con la fecha del reclamo.
UPDATE public.referral_claims SET referrer_paid_at = claimed_at WHERE status = 'paid' AND referrer_paid_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_referral_claims_referrer ON public.referral_claims(referrer_id, status, referrer_paid_at);

-- Liquida (si corresponde) el premio del referente de p_referred. Interna.
CREATE OR REPLACE FUNCTION public._referral_try_settle(p_referred UUID)
RETURNS BOOLEAN LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  MIN_ACCOUNT_AGE   CONSTANT INTERVAL := interval '24 hours';
  MIN_SESSIONS      CONSTANT INTEGER  := 3;
  MIN_DAYS          CONSTANT INTEGER  := 2;
  MAX_PER_WEEK      CONSTANT INTEGER  := 5;
  MAX_LIFETIME      CONSTANT INTEGER  := 50;
  rc        RECORD;
  v_created TIMESTAMPTZ;
  v_sess    INTEGER;
  v_days    INTEGER;
BEGIN
  IF p_referred IS NULL THEN RETURN false; END IF;
  SELECT * INTO rc FROM public.referral_claims WHERE referred_id = p_referred AND status = 'pending' FOR UPDATE;
  IF rc.referred_id IS NULL THEN RETURN false; END IF;

  SELECT created_at INTO v_created FROM auth.users WHERE id = p_referred;
  IF v_created IS NULL OR v_created > now() - MIN_ACCOUNT_AGE THEN RETURN false; END IF;

  SELECT count(*), count(DISTINCT (started_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::date)
    INTO v_sess, v_days
    FROM public.game_sessions
   WHERE user_id = p_referred AND ended_at IS NOT NULL
     AND COALESCE(metadata->>'mode', 'challenge') = 'challenge';
  IF v_sess < MIN_SESSIONS OR v_days < MIN_DAYS THEN RETURN false; END IF;

  -- Cupo del referente (serializado por referente)
  PERFORM pg_advisory_xact_lock(hashtext('ref:' || rc.referrer_id::text));
  IF (SELECT count(*) FROM public.referral_claims
       WHERE referrer_id = rc.referrer_id AND status = 'paid' AND referrer_paid_at >= now() - interval '7 days') >= MAX_PER_WEEK
     OR (SELECT count(*) FROM public.referral_claims
          WHERE referrer_id = rc.referrer_id AND status = 'paid') >= MAX_LIFETIME THEN
    RETURN false;
  END IF;

  UPDATE public.referral_claims SET status = 'paid', referrer_paid_at = now()
   WHERE referred_id = p_referred AND status = 'pending';
  IF rc.fichas_referrer > 0 THEN
    PERFORM public.award_fichas(rc.referrer_id, rc.fichas_referrer, 'referral_bonus',
      json_build_object('referred_id', p_referred)::jsonb);
  END IF;
  RETURN true;
END$$;
REVOKE ALL ON FUNCTION public._referral_try_settle(UUID) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.claim_referral(p_code TEXT)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  REFERRED_MAX_AGE CONSTANT INTERVAL := interval '7 days';
  uid          UUID := auth.uid();
  v_referrer   UUID;
  v_created    TIMESTAMPTZ;
  v_fichas_ref INTEGER := 150; -- Fichas para quien invitó (cuando el referido juega)
  v_fichas_new INTEGER := 80;  -- Fichas de bienvenida para quien se sumó
  v_paid       BOOLEAN;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  IF p_code IS NULL OR btrim(p_code) = '' THEN RETURN json_build_object('ok', false, 'error', 'no_code'); END IF;

  SELECT id INTO v_referrer FROM public.user_profiles WHERE referral_code = upper(btrim(p_code));
  IF v_referrer IS NULL THEN RETURN json_build_object('ok', false, 'error', 'invalid_code'); END IF;
  IF v_referrer = uid THEN RETURN json_build_object('ok', false, 'error', 'self'); END IF;

  -- Sólo cuentas nuevas pueden entrar como referidas.
  SELECT created_at INTO v_created FROM auth.users WHERE id = uid;
  IF v_created IS NULL OR v_created < now() - REFERRED_MAX_AGE THEN
    RETURN json_build_object('ok', false, 'error', 'account_too_old');
  END IF;
  -- Nada de referirse en cruz.
  IF EXISTS (SELECT 1 FROM public.referral_claims WHERE referred_id = v_referrer AND referrer_id = uid) THEN
    RETURN json_build_object('ok', false, 'error', 'mutual');
  END IF;

  BEGIN
    INSERT INTO public.referral_claims (referred_id, referrer_id, fichas_referrer, fichas_referred, status)
      VALUES (uid, v_referrer, v_fichas_ref, v_fichas_new, 'pending');
  EXCEPTION WHEN unique_violation THEN
    RETURN json_build_object('ok', false, 'error', 'already_claimed');
  END;

  UPDATE public.user_profiles SET referred_by = v_referrer WHERE id = uid AND referred_by IS NULL;
  PERFORM public.award_fichas(uid, v_fichas_new, 'referral_welcome', json_build_object('referrer_id', v_referrer)::jsonb);
  v_paid := public._referral_try_settle(uid);

  RETURN json_build_object('ok', true, 'fichas_referrer', v_fichas_ref, 'fichas_referred', v_fichas_new,
                           'referrer_pending', NOT v_paid);
END$$;
REVOKE ALL ON FUNCTION public.claim_referral(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_referral(TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_referral_stats()
RETURNS JSON LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  SELECT json_build_object(
    'referral_code', (SELECT referral_code FROM public.user_profiles WHERE id = auth.uid()),
    'invited_count', (SELECT count(*) FROM public.referral_claims WHERE referrer_id = auth.uid()),
    'pending_count', (SELECT count(*) FROM public.referral_claims WHERE referrer_id = auth.uid() AND status = 'pending')
  );
$$;
REVOKE ALL ON FUNCTION public.get_referral_stats() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_referral_stats() TO authenticated;

-- Cada desafío terminado (report_game_result inserta 1 fila por juego y día)
-- intenta liquidar el referido pendiente de ese jugador. Nunca rompe el reporte.
CREATE OR REPLACE FUNCTION public.tg_referral_settle_on_report()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.referral_claims WHERE referred_id = NEW.user_id AND status = 'pending') THEN
    BEGIN
      PERFORM public._referral_try_settle(NEW.user_id);
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING '[referidos] liquidación falló para %: %', NEW.user_id, SQLERRM;
    END;
  END IF;
  RETURN NEW;
END$$;
REVOKE ALL ON FUNCTION public.tg_referral_settle_on_report() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS referral_settle_on_report ON public.game_result_reports;
CREATE TRIGGER referral_settle_on_report AFTER INSERT ON public.game_result_reports
  FOR EACH ROW EXECUTE FUNCTION public.tg_referral_settle_on_report();

-- ─── 2. Bienvenida de invitado ──────────────────────────────────────
CREATE OR REPLACE FUNCTION public.claim_guest_game_reward(
  p_game_slug TEXT, p_corrects INTEGER, p_total INTEGER, p_max_streak INTEGER, p_day_key TEXT
) RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  GUEST_WINDOW CONSTANT INTERVAL := interval '72 hours';
  uid        UUID := auth.uid();
  v_slug     TEXT := NULLIF(btrim(p_game_slug), '');
  v_cap      INTEGER;
  v_total    INTEGER;
  v_corrects INTEGER;
  v_streak   INTEGER;
  v_perfect  BOOLEAN;
  v_xp       INTEGER;
  v_fichas   INTEGER;
  v_day      TEXT := public.app_today()::text;   -- p_day_key se ignora a propósito
  v_created  TIMESTAMPTZ;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;

  IF v_slug IS NULL OR NOT EXISTS (SELECT 1 FROM public.games WHERE slug = v_slug AND COALESCE(is_active, true)) THEN
    RETURN json_build_object('ok', false, 'error', 'invalid_game');
  END IF;

  SELECT created_at INTO v_created FROM auth.users WHERE id = uid;
  IF v_created IS NULL OR v_created < now() - GUEST_WINDOW THEN
    RETURN json_build_object('ok', false, 'error', 'window_expired');
  END IF;

  -- Una vez por juego en la vida de la cuenta (serializado por usuario).
  PERFORM pg_advisory_xact_lock(hashtext('guest:' || uid::text));
  IF EXISTS (SELECT 1 FROM public.guest_game_claims WHERE user_id = uid AND game_slug = v_slug) THEN
    RETURN json_build_object('ok', false, 'error', 'already_claimed');
  END IF;

  SELECT max_base_xp INTO v_cap FROM public.game_xp_rules WHERE slug = v_slug;
  v_total    := LEAST(GREATEST(COALESCE(p_total, 0), 1), 20);
  v_corrects := LEAST(GREATEST(COALESCE(p_corrects, 0), 0), v_total);
  v_streak   := LEAST(GREATEST(COALESCE(p_max_streak, 0), 0), v_total);
  v_perfect  := v_corrects >= v_total;
  v_xp     := LEAST(v_corrects * 10 + (CASE WHEN v_perfect THEN 50 ELSE 0 END), 150, COALESCE(v_cap, 150));
  v_fichas := LEAST(v_corrects * 2  + (CASE WHEN v_perfect THEN 10 ELSE 0 END), 30);

  BEGIN
    INSERT INTO public.guest_game_claims (user_id, game_slug, day_key, corrects, total, max_streak, xp, fichas)
      VALUES (uid, v_slug, v_day, v_corrects, v_total, v_streak, v_xp, v_fichas);
  EXCEPTION WHEN unique_violation THEN
    RETURN json_build_object('ok', false, 'error', 'already_claimed');
  END;

  PERFORM public.award_xp(v_xp, 'guest_welcome', NULL, NULL,
    json_build_object('game', v_slug, 'day', v_day, 'corrects', v_corrects, 'total', v_total)::jsonb);
  IF v_fichas > 0 THEN
    PERFORM public.award_fichas(uid, v_fichas, 'guest_welcome', json_build_object('game', v_slug, 'day', v_day)::jsonb);
  END IF;
  RETURN json_build_object('ok', true, 'xp', v_xp, 'fichas', v_fichas);
END$$;
REVOKE ALL ON FUNCTION public.claim_guest_game_reward(TEXT, INTEGER, INTEGER, INTEGER, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_guest_game_reward(TEXT, INTEGER, INTEGER, INTEGER, TEXT) TO authenticated;

-- ─── 3. Retos diarios sin cobro doble ───────────────────────────────
CREATE OR REPLACE FUNCTION public.claim_daily_challenge(p_code TEXT)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid UUID := auth.uid();
  rec RECORD;
  cat RECORD;
  v_rows INTEGER;
  v_today DATE := public.app_today();
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;

  SELECT * INTO rec FROM public.user_daily_challenges
    WHERE user_id = uid AND day = v_today AND challenge_code = p_code
    FOR UPDATE;
  IF rec IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;
  IF rec.claimed THEN RETURN json_build_object('ok', false, 'error', 'already_claimed'); END IF;
  IF rec.progress < rec.target THEN RETURN json_build_object('ok', false, 'error', 'incomplete'); END IF;

  SELECT * INTO cat FROM public.daily_challenges WHERE code = p_code;

  UPDATE public.user_daily_challenges SET claimed = true
    WHERE user_id = uid AND day = v_today AND challenge_code = p_code AND claimed = false;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN RETURN json_build_object('ok', false, 'error', 'already_claimed'); END IF;

  IF cat.reward_xp > 0 THEN
    PERFORM public.award_xp(cat.reward_xp, 'daily_challenge', NULL, NULL, json_build_object('code', p_code)::jsonb);
  END IF;
  IF cat.reward_powerup IS NOT NULL AND cat.reward_powerup_qty > 0 THEN
    PERFORM public.grant_powerup(uid, cat.reward_powerup, cat.reward_powerup_qty);
  END IF;

  RETURN json_build_object(
    'ok', true, 'title', cat.title,
    'reward_xp', cat.reward_xp,
    'reward_powerup', cat.reward_powerup,
    'reward_powerup_qty', cat.reward_powerup_qty
  );
END$$;
REVOKE ALL ON FUNCTION public.claim_daily_challenge(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_daily_challenge(TEXT) TO authenticated;

-- ─── 4. Retos progresivos sin cobro doble ───────────────────────────
CREATE OR REPLACE FUNCTION public.claim_progressive(p_code TEXT)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid UUID := auth.uid();
  c RECORD;
  p RECORD;
  v_target INTEGER;
  v_xp INTEGER;
  v_qty INTEGER;
  v_new_tier INTEGER;
  v_new_target INTEGER;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;

  SELECT * INTO c FROM public.progressive_challenges WHERE code = p_code;
  IF c IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;

  -- Lock de la fila: una 2.ª llamada en paralelo espera y ve el progreso ya descontado.
  SELECT * INTO p FROM public.user_progressive_progress WHERE user_id = uid AND code = p_code FOR UPDATE;
  IF p IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;

  v_target := ceil(c.base_target * power(c.target_mult, p.tier - 1))::int;
  IF p.progress < v_target THEN RETURN json_build_object('ok', false, 'error', 'incomplete'); END IF;

  v_xp := c.base_reward_xp * p.tier;
  v_qty := CASE WHEN c.reward_powerup IS NOT NULL AND p.tier % 2 = 0 THEN 1 ELSE 0 END;

  -- Subir de tier primero (con el tier leído bajo lock), después pagar.
  UPDATE public.user_progressive_progress
    SET tier = tier + 1, progress = GREATEST(0, progress - v_target)
    WHERE user_id = uid AND code = p_code AND tier = p.tier;

  IF v_xp > 0 THEN
    PERFORM public.award_xp(v_xp, 'progressive_challenge', NULL, NULL, json_build_object('code', p_code, 'tier', p.tier)::jsonb);
  END IF;
  IF c.reward_powerup IS NOT NULL AND v_qty > 0 THEN
    PERFORM public.grant_powerup(uid, c.reward_powerup, v_qty);
  END IF;

  v_new_tier := p.tier + 1;
  v_new_target := ceil(c.base_target * power(c.target_mult, v_new_tier - 1))::int;

  RETURN json_build_object(
    'ok', true, 'title', c.title, 'xp', v_xp,
    'powerup', c.reward_powerup, 'powerup_qty', v_qty,
    'new_tier', v_new_tier, 'new_target', v_new_target
  );
END$$;
REVOKE ALL ON FUNCTION public.claim_progressive(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_progressive(TEXT) TO authenticated;

COMMIT;

-- ─── Verificación (correr aparte) ──────────────────────────────────
-- Referidos pendientes y por qué:
--   SELECT rc.*, u.created_at FROM public.referral_claims rc JOIN auth.users u ON u.id = rc.referred_id WHERE rc.status = 'pending';
-- Carrera: dos pestañas con rpc('claim_daily_challenge',{p_code}) a la vez → una ok, la otra already_claimed.

-- ─── ROLLBACK ───────────────────────────────────────────────────────
-- BEGIN;
--   DROP TRIGGER IF EXISTS referral_settle_on_report ON public.game_result_reports;
--   DROP FUNCTION IF EXISTS public.tg_referral_settle_on_report();
--   -- claim_referral / get_referral_stats: supabase/referrals.sql
--   -- claim_guest_game_reward: bloque 2 de 2026-11-24-06-reclamos-dia-servidor.sql
--   -- claim_daily_challenge: supabase/mejoras7-pass-timezone.sql
--   -- claim_progressive: supabase/rewards-phase3.sql
--   -- (o backup_20261201.s1_functions.def de cada una)
--   -- Pagar a mano los pendientes si se vuelve atrás:
--   --   SELECT public.award_fichas(referrer_id, fichas_referrer, 'referral_bonus', jsonb_build_object('referred_id', referred_id))
--   --     FROM public.referral_claims WHERE status = 'pending';
--   --   UPDATE public.referral_claims SET status = 'paid', referrer_paid_at = now() WHERE status = 'pending';
--   DROP FUNCTION IF EXISTS public._referral_try_settle(UUID);
-- COMMIT;
