-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — S2 PAGOS: REEMBOLSOS, CONTRACARGOS Y CONCILIACIÓN
-- ════════════════════════════════════════════════════════════════════
--  QUÉ:
--   0. Backup de las definiciones que se reemplazan (iap_refund_grant) en
--      backup_20261201.s2_pagos_functions.
--   1. payment_account_flags: cuentas marcadas por pagos (contracargo, deuda
--      de Balones ya gastados al reembolsar). Sólo servidor / admin.
--   2. payment_reconcile_log: diferencias que encuentra la conciliación diaria
--      (edge function reconcile-subscriptions). Sólo servidor / admin.
--   3. iap_revoke_grant(tx, reason): revierte un consumible (Balones, Fichas,
--      cosmético del pack de inicio, Platea). Idempotente por transacción.
--      iap_refund_grant(tx) mantiene su firma y ahora delega acá.
--   4. payment_revoke_subscription(provider, provider_id, reason): quita el plan
--      YA (reembolso total o contracargo), sin respetar lo "pagado".
--   5. payment_flag_account / payment_resolve_flag / payment_has_open_chargeback.
--
--  DECISIÓN — Balones ya gastados: NO se deja saldo negativo (el cliente y
--   varias funciones asumen saldo >= 0). Se descuenta lo que haya y la
--   diferencia queda como deuda en payment_account_flags (kind 'refund_debt',
--   details.balones_missing), para revisión manual desde el admin. El flag
--   'starter_pack' NO se borra: un pack de inicio reembolsado no se puede
--   volver a comprar (evita el ciclo comprar → gastar → reembolsar).
--
--  RIESGO: Bajo. Agrega tablas/funciones nuevas y reemplaza iap_refund_grant
--   (misma firma, mismo JSON de salida + campos nuevos). El payment-webhook
--   viejo sigue andando con este SQL; el nuevo degrada si falta (ver
--   docs/seguridad/S2-pagos.md).
--
--  Requiere: 2026-11-24-09-webhook-idempotencia.sql, 2026-11-28-monetizacion.sql
--   y el esquema backup_20261201 (S0).
--
--  ROLLBACK (comentado al final).
-- ════════════════════════════════════════════════════════════════════

BEGIN;

-- ─── 0. Backup ──────────────────────────────────────────────────────
CREATE SCHEMA IF NOT EXISTS backup_20261201;
REVOKE ALL ON SCHEMA backup_20261201 FROM PUBLIC, anon, authenticated;
CREATE TABLE IF NOT EXISTS backup_20261201.s2_pagos_functions AS
  SELECT p.proname, pg_get_function_identity_arguments(p.oid) AS args, pg_get_functiondef(p.oid) AS def
    FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN ('iap_refund_grant');
ALTER TABLE backup_20261201.s2_pagos_functions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON backup_20261201.s2_pagos_functions FROM PUBLIC, anon, authenticated;

-- ─── 1. Cuentas marcadas por pagos ──────────────────────────────────
CREATE TABLE IF NOT EXISTS public.payment_account_flags (
  id          BIGSERIAL PRIMARY KEY,
  user_id     UUID REFERENCES auth.users(id) ON DELETE CASCADE,
  provider    TEXT NOT NULL,                -- stripe · mercadopago · revenuecat
  ref         TEXT NOT NULL,                -- id de suscripción / transacción
  kind        TEXT NOT NULL CHECK (kind IN ('chargeback', 'refund_debt', 'refund')),
  details     JSONB NOT NULL DEFAULT '{}'::jsonb,
  outcome     TEXT,                         -- won · lost · settled · manual
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  resolved_at TIMESTAMPTZ,
  UNIQUE (provider, ref, kind)
);
CREATE INDEX IF NOT EXISTS idx_payment_flags_user ON public.payment_account_flags(user_id) WHERE resolved_at IS NULL;
ALTER TABLE public.payment_account_flags ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.payment_account_flags FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE public.payment_account_flags_id_seq FROM PUBLIC, anon, authenticated;
-- Sin políticas: sólo service_role (saltea RLS). El admin lo ve por SQL/dashboard.

-- ─── 2. Log de conciliación ─────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.payment_reconcile_log (
  id                       BIGSERIAL PRIMARY KEY,
  run_id                   UUID NOT NULL,
  provider                 TEXT NOT NULL,
  provider_subscription_id TEXT,
  user_id                  UUID,
  issue                    TEXT NOT NULL,   -- remote_not_active · missing_remote · missing_local · plan_mismatch · period_mismatch · error
  local_status             TEXT,
  remote_status            TEXT,
  local_period_end         TIMESTAMPTZ,
  remote_period_end        TIMESTAMPTZ,
  details                  JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at               TIMESTAMPTZ NOT NULL DEFAULT now(),
  reviewed_at              TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_reconcile_log_open ON public.payment_reconcile_log(created_at DESC) WHERE reviewed_at IS NULL;
ALTER TABLE public.payment_reconcile_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.payment_reconcile_log FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE public.payment_reconcile_log_id_seq FROM PUBLIC, anon, authenticated;

-- ─── 5. Flags ───────────────────────────────────────────────────────
-- Idempotente por (provider, ref, kind): si ya existe, mezcla details y la reabre.
CREATE OR REPLACE FUNCTION public.payment_flag_account(
  p_user_id UUID, p_provider TEXT, p_ref TEXT, p_kind TEXT, p_details JSONB DEFAULT '{}'::jsonb
) RETURNS BIGINT LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_id BIGINT;
BEGIN
  INSERT INTO public.payment_account_flags (user_id, provider, ref, kind, details)
  VALUES (p_user_id, p_provider, p_ref, p_kind, COALESCE(p_details, '{}'::jsonb))
  ON CONFLICT (provider, ref, kind) DO UPDATE
     SET details = public.payment_account_flags.details || EXCLUDED.details,
         user_id = COALESCE(public.payment_account_flags.user_id, EXCLUDED.user_id),
         resolved_at = NULL, outcome = NULL
  RETURNING id INTO v_id;
  RETURN v_id;
END$$;

CREATE OR REPLACE FUNCTION public.payment_resolve_flag(p_provider TEXT, p_ref TEXT, p_kind TEXT, p_outcome TEXT)
RETURNS INTEGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n INTEGER;
BEGIN
  UPDATE public.payment_account_flags
     SET outcome = p_outcome,
         resolved_at = CASE WHEN p_outcome = 'lost' THEN NULL ELSE now() END   -- perdido = queda abierto para revisar
   WHERE provider = p_provider AND ref = p_ref AND kind = p_kind;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END$$;

CREATE OR REPLACE FUNCTION public.payment_has_open_chargeback(p_provider TEXT, p_ref TEXT)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS(SELECT 1 FROM public.payment_account_flags
                 WHERE provider = p_provider AND ref = p_ref AND kind = 'chargeback'
                   AND (resolved_at IS NULL));
$$;

-- ─── 3. Revertir un consumible ──────────────────────────────────────
-- p_reason: 'refund' (reembolso) · 'chargeback' (contracargo) · 'cancelled'.
-- Devuelve { ok, duplicate?, taken, missing, fichas_taken, cosmetic_removed, platea_removed }.
-- Mismo contrato que iap_refund_grant (ok/taken/missing/duplicate/error).
CREATE OR REPLACE FUNCTION public.iap_revoke_grant(p_transaction_id TEXT, p_reason TEXT DEFAULT 'refund')
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  g RECORD;
  v_want INTEGER; v_take INTEGER := 0; v_bal INTEGER;
  v_fwant INTEGER; v_ftake INTEGER := 0; v_fbal INTEGER;
  v_cos TEXT; v_cos_removed BOOLEAN := false; v_platea BOOLEAN := false;
  v_provider TEXT;
BEGIN
  IF p_reason NOT IN ('refund', 'chargeback', 'cancelled') THEN RAISE EXCEPTION 'bad reason %', p_reason; END IF;
  SELECT * INTO g FROM public.iap_grants WHERE transaction_id = p_transaction_id FOR UPDATE;
  IF NOT FOUND THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;
  v_provider := g.source;
  IF g.refunded_at IS NOT NULL THEN
    -- Ya revertido. Un contracargo posterior a un reembolso igual marca la cuenta.
    IF p_reason = 'chargeback' THEN
      PERFORM public.payment_flag_account(g.user_id, v_provider, p_transaction_id, 'chargeback',
        jsonb_build_object('product', g.product_id, 'after_refund', true));
    END IF;
    RETURN json_build_object('ok', true, 'duplicate', true);
  END IF;

  INSERT INTO public.user_wallet (user_id) VALUES (g.user_id) ON CONFLICT (user_id) DO NOTHING;
  SELECT balones, fichas INTO v_bal, v_fbal FROM public.user_wallet WHERE user_id = g.user_id FOR UPDATE;

  -- Balones: lo que haya, sin dejar saldo negativo.
  v_want := COALESCE((g.granted->>'balones')::int, 0);
  IF v_want > 0 THEN
    v_take := LEAST(v_want, GREATEST(COALESCE(v_bal, 0), 0));
    IF v_take > 0 THEN
      UPDATE public.user_wallet SET balones = balones - v_take, updated_at = now() WHERE user_id = g.user_id;
      INSERT INTO public.currency_ledger (user_id, currency, delta, reason, meta)
      VALUES (g.user_id, 'balones', -v_take, 'iap:' || p_reason,
              jsonb_build_object('tx', p_transaction_id, 'wanted', v_want, 'missing', v_want - v_take));
    END IF;
  END IF;

  -- Fichas (pack de inicio): mismo criterio.
  v_fwant := COALESCE((g.granted->>'fichas')::int, 0);
  IF v_fwant > 0 THEN
    v_ftake := LEAST(v_fwant, GREATEST(COALESCE(v_fbal, 0), 0));
    IF v_ftake > 0 THEN
      UPDATE public.user_wallet SET fichas = fichas - v_ftake, updated_at = now() WHERE user_id = g.user_id;
      INSERT INTO public.currency_ledger (user_id, currency, delta, reason, meta)
      VALUES (g.user_id, 'fichas', -v_ftake, 'iap:' || p_reason,
              jsonb_build_object('tx', p_transaction_id, 'wanted', v_fwant, 'missing', v_fwant - v_ftake));
    END IF;
  END IF;

  -- Cosmético exclusivo (frame_debut): se quita y se desequipa, salvo que otra
  -- compra vigente lo haya dado también.
  v_cos := g.granted->>'cosmetic';
  IF v_cos IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM public.iap_grants o
        WHERE o.user_id = g.user_id AND o.transaction_id <> g.transaction_id
          AND o.refunded_at IS NULL AND o.granted->>'cosmetic' = v_cos) THEN
    DELETE FROM public.user_cosmetics WHERE user_id = g.user_id AND cosmetic_code = v_cos;
    v_cos_removed := FOUND;
    UPDATE public.user_profiles SET equipped_frame = NULL WHERE id = g.user_id AND equipped_frame = v_cos;
    UPDATE public.user_profiles SET equipped_title = NULL WHERE id = g.user_id AND equipped_title = v_cos;
  END IF;

  -- Platea del mes que dio esta compra.
  IF g.granted ? 'platea' THEN
    DELETE FROM public.platea_passes WHERE user_id = g.user_id AND month = (g.granted->>'platea')::date;
    v_platea := FOUND;
  END IF;

  UPDATE public.iap_grants
     SET refunded_at = now(),
         granted = granted || jsonb_build_object(
           'refund_reason', p_reason, 'refund_taken', v_take, 'refund_missing', v_want - v_take,
           'refund_fichas_taken', v_ftake, 'refund_fichas_missing', v_fwant - v_ftake,
           'refund_cosmetic_removed', v_cos_removed, 'refund_platea_removed', v_platea)
   WHERE transaction_id = p_transaction_id;

  -- Deuda (ya los gastó) o contracargo: se marca la cuenta.
  IF v_want - v_take > 0 OR v_fwant - v_ftake > 0 THEN
    PERFORM public.payment_flag_account(g.user_id, v_provider, p_transaction_id, 'refund_debt',
      jsonb_build_object('product', g.product_id, 'reason', p_reason,
                         'balones_missing', v_want - v_take, 'fichas_missing', v_fwant - v_ftake));
  END IF;
  IF p_reason = 'chargeback' THEN
    PERFORM public.payment_flag_account(g.user_id, v_provider, p_transaction_id, 'chargeback',
      jsonb_build_object('product', g.product_id));
  END IF;

  RETURN json_build_object('ok', true, 'taken', v_take, 'missing', v_want - v_take,
    'fichas_taken', v_ftake, 'fichas_missing', v_fwant - v_ftake,
    'cosmetic_removed', v_cos_removed, 'platea_removed', v_platea);
END$$;

-- Misma firma que antes (la usan payment-webhook y revenuecat-webhook ya deployados).
CREATE OR REPLACE FUNCTION public.iap_refund_grant(p_transaction_id TEXT)
RETURNS JSON LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  SELECT public.iap_revoke_grant(p_transaction_id, 'refund');
$$;

-- ─── 4. Quitar el plan ya (reembolso total / contracargo) ───────────
-- Pasa a 'expired' y corta el período en now(). Idempotente. Si p_reason =
-- 'chargeback' marca la cuenta. Devuelve { rows, user_id }.
CREATE OR REPLACE FUNCTION public.payment_revoke_subscription(
  p_provider TEXT, p_provider_id TEXT, p_reason TEXT, p_details JSONB DEFAULT '{}'::jsonb
) RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE s RECORD; n INTEGER := 0; v_found BOOLEAN;
BEGIN
  IF p_reason NOT IN ('refund', 'chargeback') THEN RAISE EXCEPTION 'bad reason %', p_reason; END IF;
  SELECT * INTO s FROM public.subscriptions
   WHERE provider = p_provider AND provider_subscription_id = p_provider_id FOR UPDATE;
  v_found := FOUND;
  IF v_found THEN
    UPDATE public.subscriptions
       SET status = 'expired',
           current_period_end = LEAST(COALESCE(current_period_end, now()), now()),
           updated_at = now()
     WHERE id = s.id AND (status <> 'expired' OR current_period_end IS NULL OR current_period_end > now());
    GET DIAGNOSTICS n = ROW_COUNT;
  END IF;
  PERFORM public.payment_flag_account(s.user_id, p_provider, p_provider_id,
    CASE WHEN p_reason = 'chargeback' THEN 'chargeback' ELSE 'refund' END,
    COALESCE(p_details, '{}'::jsonb) || jsonb_build_object('plan', s.plan_slug, 'found', v_found));
  IF p_reason = 'refund' THEN
    -- Un reembolso no es una falta: queda registrado pero cerrado.
    UPDATE public.payment_account_flags SET resolved_at = now(), outcome = 'manual'
     WHERE provider = p_provider AND ref = p_provider_id AND kind = 'refund';
  END IF;
  RETURN json_build_object('rows', n, 'user_id', s.user_id, 'found', v_found);
END$$;

-- ─── Permisos: todo sólo servidor ───────────────────────────────────
DO $$
DECLARE f TEXT;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'public.payment_flag_account(uuid, text, text, text, jsonb)',
    'public.payment_resolve_flag(text, text, text, text)',
    'public.payment_has_open_chargeback(text, text)',
    'public.iap_revoke_grant(text, text)',
    'public.iap_refund_grant(text)',
    'public.payment_revoke_subscription(text, text, text, jsonb)'
  ] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END $$;
GRANT SELECT, INSERT, UPDATE ON public.payment_account_flags, public.payment_reconcile_log TO service_role;
GRANT USAGE ON SEQUENCE public.payment_account_flags_id_seq, public.payment_reconcile_log_id_seq TO service_role;

COMMIT;

-- ─── Conciliación diaria (pg_cron + pg_net), NO se activa sola ─────
-- Requiere deployar supabase/functions/reconcile-subscriptions (--no-verify-jwt)
-- y el secret CRON_SECRET. Reemplazá <proyecto> y <CRON_SECRET> al activarlo
-- (el secreto NO va al repo; guardalo en Vault: vault.decrypted_secrets).
--
-- SELECT cron.schedule('reconcile-subscriptions', '17 9 * * *', $cron$
--   SELECT net.http_post(
--     url := 'https://<proyecto>.supabase.co/functions/v1/reconcile-subscriptions',
--     headers := jsonb_build_object('Content-Type', 'application/json',
--       'x-goaldemy-cron-secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cron_secret')),
--     body := '{}'::jsonb);
-- $cron$);
-- Para sacarlo: SELECT cron.unschedule('reconcile-subscriptions');

-- ════════════════════════════════════════════════════════════════════
--  ROLLBACK
-- ════════════════════════════════════════════════════════════════════
-- BEGIN;
-- -- iap_refund_grant vuelve a la definición anterior:
-- DO $$ DECLARE d TEXT; BEGIN
--   SELECT def INTO d FROM backup_20261201.s2_pagos_functions WHERE proname = 'iap_refund_grant';
--   IF d IS NOT NULL THEN EXECUTE d; END IF;
-- END $$;
-- REVOKE ALL ON FUNCTION public.iap_refund_grant(text) FROM PUBLIC, anon, authenticated;
-- GRANT EXECUTE ON FUNCTION public.iap_refund_grant(text) TO service_role;
-- DROP FUNCTION IF EXISTS public.payment_revoke_subscription(text, text, text, jsonb);
-- DROP FUNCTION IF EXISTS public.iap_revoke_grant(text, text);
-- DROP FUNCTION IF EXISTS public.payment_has_open_chargeback(text, text);
-- DROP FUNCTION IF EXISTS public.payment_resolve_flag(text, text, text, text);
-- DROP FUNCTION IF EXISTS public.payment_flag_account(uuid, text, text, text, jsonb);
-- -- Las tablas tienen historial: borralas sólo si estás seguro.
-- -- DROP TABLE IF EXISTS public.payment_reconcile_log;
-- -- DROP TABLE IF EXISTS public.payment_account_flags;
-- COMMIT;
