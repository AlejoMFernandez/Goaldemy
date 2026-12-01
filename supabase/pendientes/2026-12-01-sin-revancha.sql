-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — SIN REVANCHA PAGA
-- ════════════════════════════════════════════════════════════════════
--  QUÉ: _grant_extra_attempt deja de vender la "revancha" (volver a jugar un
--      desafío que ya ganaste por 20 Balones). Si el último intento de hoy fue
--      ganado devuelve {ok:false, error:'already_won'}. El intento extra
--      después de perder (10 Balones / gratis del plan / anuncio) sigue igual.
--  POR QUÉ: decisión de Alejo (01/12/2026): "es raro".
--  RIESGO: Bajo. Misma firma. El cliente nuevo ya no ofrece la revancha.
--  ROLLBACK: volver a correr el bloque _grant_extra_attempt de
--      2026-11-28-monetizacion.sql.
-- ════════════════════════════════════════════════════════════════════
BEGIN;
CREATE OR REPLACE FUNCTION public._grant_extra_attempt(p_uid UUID, p_game_id UUID, p_source TEXT, p_expected_kind TEXT)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_day DATE := public.app_today(); v_plan TEXT; v_free INTEGER; v_used INTEGER; v_free_used INTEGER;
  v_last TEXT; v_kind TEXT; v_price INTEGER; v_sessions INTEGER; v_src TEXT := p_source; v_cost INTEGER := 0; bal INTEGER;
BEGIN
  IF NOT EXISTS(SELECT 1 FROM public.games WHERE id = p_game_id) THEN
    RETURN json_build_object('ok', false, 'error', 'not_found');
  END IF;
  INSERT INTO public.user_wallet (user_id) VALUES (p_uid) ON CONFLICT (user_id) DO NOTHING;
  SELECT balones INTO bal FROM public.user_wallet WHERE user_id = p_uid FOR UPDATE;   -- serializa por usuario

  SELECT count(*), count(*) FILTER (WHERE source = 'plan') INTO v_used, v_free_used
    FROM public.extra_attempts WHERE user_id = p_uid AND day = v_day;
  IF v_used >= 3 THEN RETURN json_build_object('ok', false, 'error', 'daily_cap', 'used', v_used); END IF;

  -- Tiene que haber usado todos los intentos que ya tenía para ese juego hoy.
  SELECT count(*) INTO v_sessions FROM public.game_sessions
   WHERE user_id = p_uid AND game_id = p_game_id AND started_at >= public._day_start(v_day)
     AND metadata->>'mode' = 'challenge';
  IF v_sessions < public.challenge_attempts_allowed(p_uid, p_game_id) THEN
    RETURN json_build_object('ok', false, 'error', 'unused_attempt');
  END IF;

  SELECT metadata->>'result' INTO v_last FROM public.game_sessions
   WHERE user_id = p_uid AND game_id = p_game_id AND started_at >= public._day_start(v_day)
     AND metadata->>'mode' = 'challenge' AND ended_at IS NOT NULL
   ORDER BY started_at DESC LIMIT 1;
  v_kind := CASE WHEN v_last = 'win' THEN 'revancha' ELSE 'extra' END;
  -- Sin revancha (01/12/2026): si el último intento de hoy fue ganado, no se vende otro.
  IF v_kind = 'revancha' THEN
    RETURN json_build_object('ok', false, 'error', 'already_won', 'kind', v_kind);
  END IF;
  v_price := 10;
  IF p_expected_kind IS NOT NULL AND p_expected_kind <> v_kind THEN
    RETURN json_build_object('ok', false, 'error', 'price_changed', 'kind', v_kind, 'price', v_price);
  END IF;

  IF v_src = 'balones' THEN
    v_plan := public._plan_slug_of(p_uid);
    v_free := CASE v_plan WHEN 'legend' THEN 3 WHEN 'pro' THEN 1 ELSE 0 END;
    IF v_free_used < v_free THEN
      v_src := 'plan';                                   -- el gratis del plan va primero
    ELSE
      IF COALESCE(bal, 0) < v_price THEN
        RETURN json_build_object('ok', false, 'error', 'insufficient', 'balance', COALESCE(bal, 0), 'price', v_price, 'kind', v_kind);
      END IF;
      v_cost := v_price;
      UPDATE public.user_wallet SET balones = balones - v_price, updated_at = now() WHERE user_id = p_uid;
      INSERT INTO public.currency_ledger (user_id, currency, delta, reason, meta)
      VALUES (p_uid, 'balones', -v_price, 'extra_attempt', jsonb_build_object('game', p_game_id, 'kind', v_kind, 'day', v_day));
    END IF;
  END IF;

  INSERT INTO public.extra_attempts (user_id, game_id, day, kind, source, cost)
  VALUES (p_uid, p_game_id, v_day, v_kind, v_src, v_cost);
  RETURN json_build_object('ok', true, 'kind', v_kind, 'source', v_src, 'spent', v_cost,
                           'balones', COALESCE(bal, 0) - v_cost, 'used', v_used + 1, 'left', 3 - (v_used + 1));
END$$;
COMMIT;
