-- ════════════════════════════════════════════════════════════════════
--  2026-11-28 — MONETIZACIÓN: tiendas (RevenueCat), packs de Balones,
--  pack de inicio, Platea suelta, oferta del día, intento extra y
--  anuncios con premio (AdMob SSV).
--  PENDIENTE · NO APLICADO. Probar en staging antes de producción.
-- ════════════════════════════════════════════════════════════════════
--  QUÉ:
--   1) plans: precios nuevos (USD 4,99/39,99 PRO · 9,99/79,99 Legend) +
--      columnas anuales (price_usd_cents_annual, price_ars_annual,
--      stripe_price_id_annual). price_ars = RECOMENDACIÓN, revisar antes.
--   2) subscriptions.provider acepta 'app_store' | 'play_store' | 'revenuecat'.
--   3) iap_products: catálogo de productos de las tiendas (lo que acredita
--      cada uno). Espejo de src/services/iap-catalog.js: mantener en sync.
--   4) iap_webhook_events: idempotencia del webhook de RevenueCat por event id.
--   5) iap_grants: 1 fila por transacción acreditada (doble seguro: aunque
--      llegue el mismo pago con otro event id, no se acredita dos veces).
--   6) user_purchase_flags: compras únicas (pack de inicio).
--   7) platea_passes + user_is_premium(): la Platea suelta habilita la pista
--      Platea del Abono del mes, igual que tener PRO.
--   8) Cosmético "Debut" (frame_debut, sólo del pack de inicio).
--   9) RPCs de cliente: get_starter_pack, get_daily_offer, purchase_daily_offer,
--      get_extra_attempts, buy_extra_attempt, ad_reward_intent, ad_reward_status.
--  10) Funciones de servidor (sólo service_role, para las edge functions):
--      iap_event_begin/finish, iap_grant_product, iap_refund_grant,
--      iap_sync_subscription, iap_expire_subscription, ad_reward_fulfill.
--
--  DEPENDE DE (ya en prod): add_balones, award_fichas, grant_cosmetic,
--      activate_subscription(6 args), app_today(), shop_items, cosmetics,
--      user_wallet, currency_ledger, game_sessions, games, powerup_inventory.
--  NO depende de los parches 2026-11-24-*.
--
--  RIESGO: Bajo. Agrega objetos nuevos; los únicos CREATE OR REPLACE sobre
--      objetos existentes son user_is_premium (mismo resultado + Platea suelta)
--      y el CHECK de subscriptions.provider (amplía valores).
--
--  ROLLBACK: bloque comentado al final del archivo.
-- ════════════════════════════════════════════════════════════════════

BEGIN;

-- ─── 1. PLANES: precios nuevos ──────────────────────────────────────
ALTER TABLE public.plans ADD COLUMN IF NOT EXISTS price_usd_cents_annual INTEGER;
ALTER TABLE public.plans ADD COLUMN IF NOT EXISTS price_ars_annual INTEGER;          -- centavos, igual que price_ars
ALTER TABLE public.plans ADD COLUMN IF NOT EXISTS stripe_price_id_annual TEXT;

-- price_ars (centavos) es la RECOMENDACIÓN regional para el checkout web con
-- Mercado Pago (ver docs/relanzamiento/MONETIZACION.md). Revisalo antes de aplicar.
UPDATE public.plans SET price_usd_cents = 499, price_usd_cents_annual = 3999,
                        price_ars = 499900,  price_ars_annual = 3999900
 WHERE slug = 'pro';
UPDATE public.plans SET price_usd_cents = 999, price_usd_cents_annual = 7999,
                        price_ars = 999900,  price_ars_annual = 7999900
 WHERE slug = 'legend';

-- ─── 2. subscriptions.provider: tiendas ─────────────────────────────
DO $$
DECLARE c RECORD;
BEGIN
  FOR c IN
    SELECT conname FROM pg_constraint
     WHERE conrelid = 'public.subscriptions'::regclass AND contype = 'c'
       AND pg_get_constraintdef(oid) ILIKE '%provider%'
  LOOP
    EXECUTE format('ALTER TABLE public.subscriptions DROP CONSTRAINT %I', c.conname);
  END LOOP;
END $$;
ALTER TABLE public.subscriptions ADD CONSTRAINT subscriptions_provider_check
  CHECK (provider IS NULL OR provider IN ('mercadopago', 'stripe', 'app_store', 'play_store', 'revenuecat'));

-- ─── 3. Catálogo de productos de las tiendas ────────────────────────
CREATE TABLE IF NOT EXISTS public.iap_products (
  product_id    TEXT PRIMARY KEY,          -- id exacto que manda RevenueCat (iOS / Android) o el de la web
  kind          TEXT NOT NULL CHECK (kind IN ('subscription', 'balones', 'starter', 'platea')),
  plan_slug     TEXT REFERENCES public.plans(slug),
  period        TEXT CHECK (period IN ('monthly', 'annual')),
  balones       INTEGER NOT NULL DEFAULT 0,
  fichas        INTEGER NOT NULL DEFAULT 0,
  cosmetic_code TEXT,
  usd_cents     INTEGER NOT NULL,
  price_ars     INTEGER,                   -- centavos, checkout web (Mercado Pago). NULL = no se vende en la web
  active        BOOLEAN NOT NULL DEFAULT true
);
ALTER TABLE public.iap_products ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "IAP products public read" ON public.iap_products;
CREATE POLICY "IAP products public read" ON public.iap_products FOR SELECT USING (active);
REVOKE INSERT, UPDATE, DELETE ON public.iap_products FROM anon, authenticated;

INSERT INTO public.iap_products (product_id, kind, plan_slug, period, balones, fichas, cosmetic_code, usd_cents, price_ars) VALUES
  -- Suscripciones · iOS (un producto por período)
  ('fulvo_pro_mensual',      'subscription', 'pro',    'monthly', 0, 0, NULL,  499, NULL),
  ('fulvo_pro_anual',        'subscription', 'pro',    'annual',  0, 0, NULL, 3999, NULL),
  ('fulvo_legend_mensual',   'subscription', 'legend', 'monthly', 0, 0, NULL,  999, NULL),
  ('fulvo_legend_anual',     'subscription', 'legend', 'annual',  0, 0, NULL, 7999, NULL),
  -- Suscripciones · Google Play (suscripción + plan base, como lo manda RevenueCat)
  ('fulvo_pro:mensual',      'subscription', 'pro',    'monthly', 0, 0, NULL,  499, NULL),
  ('fulvo_pro:anual',        'subscription', 'pro',    'annual',  0, 0, NULL, 3999, NULL),
  ('fulvo_legend:mensual',   'subscription', 'legend', 'monthly', 0, 0, NULL,  999, NULL),
  ('fulvo_legend:anual',     'subscription', 'legend', 'annual',  0, 0, NULL, 7999, NULL),
  ('fulvo_pro',              'subscription', 'pro',    NULL,      0, 0, NULL,  499, NULL),
  ('fulvo_legend',           'subscription', 'legend', NULL,      0, 0, NULL,  999, NULL),
  -- Consumibles (mismo id en iOS, Android y web)
  ('fulvo_balones_80',       'balones', NULL, NULL,   80,    0, NULL,          99,   99900),
  ('fulvo_balones_500',      'balones', NULL, NULL,  500,    0, NULL,         499,  499900),
  ('fulvo_balones_1200',     'balones', NULL, NULL, 1200,    0, NULL,         999,  999900),
  ('fulvo_balones_2500',     'balones', NULL, NULL, 2500,    0, NULL,        1999, 1999900),
  ('fulvo_balones_6500',     'balones', NULL, NULL, 6500,    0, NULL,        4999, 4999900),
  ('fulvo_pack_inicio',      'starter', NULL, NULL,  300, 3000, 'frame_debut', 199,  199900),
  ('fulvo_platea_mes',       'platea',  NULL, NULL,    0,    0, NULL,         299,  299900)
ON CONFLICT (product_id) DO UPDATE SET
  kind = EXCLUDED.kind, plan_slug = EXCLUDED.plan_slug, period = EXCLUDED.period,
  balones = EXCLUDED.balones, fichas = EXCLUDED.fichas, cosmetic_code = EXCLUDED.cosmetic_code,
  usd_cents = EXCLUDED.usd_cents, price_ars = EXCLUDED.price_ars;

-- ─── 4. Idempotencia del webhook de RevenueCat ──────────────────────
CREATE TABLE IF NOT EXISTS public.iap_webhook_events (
  event_id     TEXT PRIMARY KEY,
  event_type   TEXT,
  app_user_id  TEXT,
  status       TEXT NOT NULL DEFAULT 'processing' CHECK (status IN ('processing', 'done', 'failed', 'ignored')),
  attempts     INTEGER NOT NULL DEFAULT 1,
  last_error   TEXT,
  payload      JSONB,
  received_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  processed_at TIMESTAMPTZ
);
ALTER TABLE public.iap_webhook_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.iap_webhook_events FROM anon, authenticated;

-- 'new' (procesar) · 'duplicate' (ya hecho) · 'in_progress' (otro worker, < 5 min)
CREATE OR REPLACE FUNCTION public.iap_event_begin(p_event_id TEXT, p_type TEXT, p_app_user_id TEXT, p_payload JSONB)
RETURNS TEXT LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE r RECORD;
BEGIN
  INSERT INTO public.iap_webhook_events (event_id, event_type, app_user_id, payload)
  VALUES (p_event_id, p_type, p_app_user_id, p_payload)
  ON CONFLICT (event_id) DO NOTHING;
  IF FOUND THEN RETURN 'new'; END IF;

  SELECT * INTO r FROM public.iap_webhook_events WHERE event_id = p_event_id FOR UPDATE;
  IF r.status IN ('done', 'ignored') THEN RETURN 'duplicate'; END IF;
  IF r.status = 'processing' AND r.updated_at > now() - interval '5 minutes' THEN RETURN 'in_progress'; END IF;
  UPDATE public.iap_webhook_events SET status = 'processing', attempts = attempts + 1, updated_at = now()
   WHERE event_id = p_event_id;
  RETURN 'new';
END$$;

CREATE OR REPLACE FUNCTION public.iap_event_finish(p_event_id TEXT, p_status TEXT, p_error TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE public.iap_webhook_events
     SET status = CASE WHEN p_status IN ('done', 'failed', 'ignored') THEN p_status ELSE 'failed' END,
         last_error = CASE WHEN p_status = 'failed' THEN left(p_error, 2000) ELSE p_error END,
         processed_at = CASE WHEN p_status IN ('done', 'ignored') THEN now() ELSE processed_at END,
         updated_at = now()
   WHERE event_id = p_event_id;
$$;

-- ─── 5/6/7. Acreditaciones, compras únicas, Platea suelta ───────────
CREATE TABLE IF NOT EXISTS public.iap_grants (
  transaction_id TEXT PRIMARY KEY,         -- 'rc:<store tx id>' · 'mp:<payment id>'
  user_id        UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  product_id     TEXT NOT NULL,
  source         TEXT NOT NULL CHECK (source IN ('revenuecat', 'mercadopago')),
  granted        JSONB NOT NULL DEFAULT '{}'::jsonb,
  refunded_at    TIMESTAMPTZ,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_iap_grants_user ON public.iap_grants(user_id, created_at DESC);
ALTER TABLE public.iap_grants ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "IAP grants read own" ON public.iap_grants;
CREATE POLICY "IAP grants read own" ON public.iap_grants FOR SELECT TO authenticated USING (user_id = auth.uid());
REVOKE INSERT, UPDATE, DELETE ON public.iap_grants FROM anon, authenticated;

CREATE TABLE IF NOT EXISTS public.user_purchase_flags (
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  flag       TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, flag)
);
ALTER TABLE public.user_purchase_flags ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Purchase flags read own" ON public.user_purchase_flags;
CREATE POLICY "Purchase flags read own" ON public.user_purchase_flags FOR SELECT TO authenticated USING (user_id = auth.uid());
REVOKE INSERT, UPDATE, DELETE ON public.user_purchase_flags FROM anon, authenticated;

CREATE TABLE IF NOT EXISTS public.platea_passes (
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  month      DATE NOT NULL,                -- primer día del mes (hora ART)
  source     TEXT NOT NULL DEFAULT 'iap',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, month)
);
ALTER TABLE public.platea_passes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Platea read own" ON public.platea_passes;
CREATE POLICY "Platea read own" ON public.platea_passes FOR SELECT TO authenticated USING (user_id = auth.uid());
REVOKE INSERT, UPDATE, DELETE ON public.platea_passes FROM anon, authenticated;

-- Mismo resultado que antes (PRO/Legend activos) + Platea suelta del mes en curso.
-- Sólo la usan las funciones del Abono (pista Platea): get_monthly_pass, claim_pass_tier…
CREATE OR REPLACE FUNCTION public.user_is_premium(p_user_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS(
    SELECT 1 FROM public.subscriptions
     WHERE user_id = p_user_id AND status = 'active'
       AND plan_slug IN ('pro', 'legend')
       AND (current_period_end IS NULL OR current_period_end > now())
  ) OR EXISTS(
    SELECT 1 FROM public.platea_passes
     WHERE user_id = p_user_id AND month = date_trunc('month', public.app_today())::date
  );
$$;

-- ─── 8. Cosmético exclusivo del pack de inicio ──────────────────────
-- unlock_level 999 sin logro = nunca se desbloquea solo: sólo lo da el pack.
INSERT INTO public.cosmetics (code, type, name, rarity, style_key, unlock_level, premium_only, sort_order)
VALUES ('frame_debut', 'frame', 'Debut', 'epic', 'debut', 999, false, 120)
ON CONFLICT (code) DO NOTHING;
DELETE FROM public.shop_items WHERE cosmetic_code = 'frame_debut';   -- nunca a la venta suelto

-- ─── 9. Acreditar un producto pagado (servidor) ─────────────────────
-- Idempotente por transacción. Devuelve { ok, duplicate?, kind, granted }.
CREATE OR REPLACE FUNCTION public.iap_grant_product(
  p_uid UUID, p_product_id TEXT, p_transaction_id TEXT, p_source TEXT, p_meta JSONB DEFAULT '{}'::jsonb
) RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  pr      RECORD;
  v_month DATE := date_trunc('month', public.app_today())::date;
  v_given JSONB := '{}'::jsonb;
  v_meta  JSONB := COALESCE(p_meta, '{}'::jsonb) || jsonb_build_object('product', p_product_id, 'tx', p_transaction_id);
BEGIN
  IF p_uid IS NULL OR p_transaction_id IS NULL OR p_transaction_id = '' THEN
    RETURN json_build_object('ok', false, 'error', 'bad_args');
  END IF;
  SELECT * INTO pr FROM public.iap_products WHERE product_id = p_product_id;
  IF pr IS NULL THEN RETURN json_build_object('ok', false, 'error', 'unknown_product'); END IF;
  IF pr.kind = 'subscription' THEN RETURN json_build_object('ok', false, 'error', 'not_consumable'); END IF;

  INSERT INTO public.iap_grants (transaction_id, user_id, product_id, source)
  VALUES (p_transaction_id, p_uid, p_product_id, p_source)
  ON CONFLICT (transaction_id) DO NOTHING;
  IF NOT FOUND THEN RETURN json_build_object('ok', true, 'duplicate', true, 'kind', pr.kind); END IF;

  IF pr.balones > 0 THEN
    PERFORM public.add_balones(p_uid, pr.balones, 'iap:' || pr.kind, v_meta);
    v_given := v_given || jsonb_build_object('balones', pr.balones);
  END IF;
  IF pr.fichas > 0 THEN
    PERFORM public.award_fichas(p_uid, pr.fichas, 'iap:' || pr.kind, v_meta);
    v_given := v_given || jsonb_build_object('fichas', pr.fichas);
  END IF;
  IF pr.cosmetic_code IS NOT NULL THEN
    PERFORM public.grant_cosmetic(p_uid, pr.cosmetic_code);
    v_given := v_given || jsonb_build_object('cosmetic', pr.cosmetic_code);
  END IF;
  IF pr.kind = 'starter' THEN
    -- La plata ya entró: aunque fuera una 2.ª compra (no debería, la UI lo oculta), se acredita igual.
    INSERT INTO public.user_purchase_flags (user_id, flag) VALUES (p_uid, 'starter_pack') ON CONFLICT DO NOTHING;
  END IF;
  IF pr.kind = 'platea' THEN
    -- Si ya tenía la Platea de este mes, queda comprada la del mes que viene.
    INSERT INTO public.platea_passes (user_id, month, source) VALUES (p_uid, v_month, p_source)
      ON CONFLICT DO NOTHING;
    IF NOT FOUND THEN
      INSERT INTO public.platea_passes (user_id, month, source) VALUES (p_uid, (v_month + interval '1 month')::date, p_source)
        ON CONFLICT DO NOTHING;
      v_given := v_given || jsonb_build_object('platea', (v_month + interval '1 month')::date);
    ELSE
      v_given := v_given || jsonb_build_object('platea', v_month);
    END IF;
  END IF;

  UPDATE public.iap_grants SET granted = v_given WHERE transaction_id = p_transaction_id;
  RETURN json_build_object('ok', true, 'kind', pr.kind, 'granted', v_given);
END$$;

-- Reembolso de un consumible: descuenta lo que se pueda (nunca deja saldo negativo)
-- y deja la diferencia anotada para revisión manual.
CREATE OR REPLACE FUNCTION public.iap_refund_grant(p_transaction_id TEXT)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE g RECORD; v_want INTEGER; v_bal INTEGER; v_take INTEGER;
BEGIN
  SELECT * INTO g FROM public.iap_grants WHERE transaction_id = p_transaction_id FOR UPDATE;
  IF g IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;
  IF g.refunded_at IS NOT NULL THEN RETURN json_build_object('ok', true, 'duplicate', true); END IF;
  v_want := COALESCE((g.granted->>'balones')::int, 0);
  v_take := 0;
  IF v_want > 0 THEN
    INSERT INTO public.user_wallet (user_id) VALUES (g.user_id) ON CONFLICT (user_id) DO NOTHING;
    SELECT balones INTO v_bal FROM public.user_wallet WHERE user_id = g.user_id FOR UPDATE;
    v_take := LEAST(v_want, GREATEST(COALESCE(v_bal, 0), 0));
    IF v_take > 0 THEN
      UPDATE public.user_wallet SET balones = balones - v_take, updated_at = now() WHERE user_id = g.user_id;
      INSERT INTO public.currency_ledger (user_id, currency, delta, reason, meta)
      VALUES (g.user_id, 'balones', -v_take, 'iap:refund',
              jsonb_build_object('tx', p_transaction_id, 'wanted', v_want, 'missing', v_want - v_take));
    END IF;
  END IF;
  IF g.granted ? 'platea' THEN
    DELETE FROM public.platea_passes WHERE user_id = g.user_id AND month = (g.granted->>'platea')::date;
  END IF;
  UPDATE public.iap_grants SET refunded_at = now(),
         granted = granted || jsonb_build_object('refund_taken', v_take, 'refund_missing', v_want - v_take)
   WHERE transaction_id = p_transaction_id;
  RETURN json_build_object('ok', true, 'taken', v_take, 'missing', v_want - v_take);
END$$;

-- ─── Suscripciones desde las tiendas ────────────────────────────────
-- Alta / renovación / cambio de plan. Si es el mismo plan y el mismo id de la
-- tienda, sólo extiende el período (no resetea ayudas); si no, activate_subscription.
CREATE OR REPLACE FUNCTION public.iap_sync_subscription(
  p_uid UUID, p_plan_slug TEXT, p_provider TEXT, p_provider_id TEXT,
  p_period_start TIMESTAMPTZ, p_period_end TIMESTAMPTZ
) RETURNS TEXT LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE s RECORD;
BEGIN
  IF p_plan_slug NOT IN ('pro', 'legend') THEN RAISE EXCEPTION 'bad plan %', p_plan_slug; END IF;
  SELECT * INTO s FROM public.subscriptions WHERE user_id = p_uid FOR UPDATE;
  IF s IS NOT NULL AND s.plan_slug = p_plan_slug AND s.provider_subscription_id = p_provider_id AND s.status = 'active' THEN
    UPDATE public.subscriptions
       SET current_period_start = COALESCE(p_period_start, current_period_start),
           current_period_end = GREATEST(COALESCE(current_period_end, p_period_end), p_period_end),
           provider = p_provider, updated_at = now()
     WHERE user_id = p_uid;
    RETURN 'renewed';
  END IF;
  PERFORM public.activate_subscription(p_uid, p_plan_slug, p_provider, p_provider_id,
                                       COALESCE(p_period_start, now()), p_period_end);
  RETURN 'activated';
END$$;

-- Vencimiento / reembolso: sólo toca la fila si es la MISMA suscripción de la
-- tienda (no pisa una suscripción web más nueva).
CREATE OR REPLACE FUNCTION public.iap_expire_subscription(p_uid UUID, p_provider_id TEXT, p_status TEXT DEFAULT 'expired')
RETURNS INTEGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n INTEGER;
BEGIN
  IF p_status NOT IN ('expired', 'cancelled', 'past_due') THEN RAISE EXCEPTION 'bad status %', p_status; END IF;
  UPDATE public.subscriptions SET status = p_status, updated_at = now()
   WHERE user_id = p_uid AND provider_subscription_id = p_provider_id
     AND provider IN ('app_store', 'play_store', 'revenuecat');
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END$$;

-- ─── 9b. Pack de inicio (cliente) ───────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_starter_pack()
RETURNS JSON LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE uid UUID := auth.uid(); v_created TIMESTAMPTZ; v_bought BOOLEAN; v_ends TIMESTAMPTZ;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('available', false, 'reason', 'auth'); END IF;
  SELECT created_at INTO v_created FROM public.user_profiles WHERE id = uid;
  IF v_created IS NULL THEN SELECT created_at INTO v_created FROM auth.users WHERE id = uid; END IF;
  v_ends := COALESCE(v_created, now()) + interval '72 hours';
  v_bought := EXISTS(SELECT 1 FROM public.user_purchase_flags WHERE user_id = uid AND flag = 'starter_pack');
  RETURN json_build_object(
    'available', (NOT v_bought) AND now() < v_ends,
    'purchased', v_bought,
    'ends_at', v_ends,
    'product_id', 'fulvo_pack_inicio'
  );
END$$;

-- ─── 10. Oferta del día (35 % off, misma pieza para todos) ──────────
CREATE OR REPLACE FUNCTION public._daily_offer_item(p_day DATE)
RETURNS UUID LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT s.id FROM public.shop_items s
    JOIN public.cosmetics c ON c.code = s.cosmetic_code
   WHERE s.active AND c.active
   ORDER BY md5(s.id::text || ':' || p_day::text)
   LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public._offer_price(p_price INTEGER)
RETURNS INTEGER LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_price IS NULL THEN NULL ELSE GREATEST(1, round(p_price * 0.65)::int) END;
$$;

CREATE OR REPLACE FUNCTION public.get_daily_offer()
RETURNS JSON LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE uid UUID := auth.uid(); v_day DATE := public.app_today(); v_id UUID; r JSON;
BEGIN
  v_id := public._daily_offer_item(v_day);
  IF v_id IS NULL THEN RETURN NULL; END IF;
  SELECT json_build_object(
    'id', s.id, 'cosmetic_code', s.cosmetic_code, 'type', c.type, 'name', c.name, 'rarity', c.rarity,
    'style_key', c.style_key, 'premium_only', c.premium_only, 'featured', s.featured,
    'price_fichas', s.price_fichas, 'price_balones', s.price_balones,
    'offer_fichas', public._offer_price(s.price_fichas), 'offer_balones', public._offer_price(s.price_balones),
    'discount', 35, 'day', v_day,
    'ends_at', ((v_day + 1)::timestamp AT TIME ZONE 'America/Argentina/Buenos_Aires'),
    'owned', EXISTS(SELECT 1 FROM public.user_cosmetics uc WHERE uc.user_id = uid AND uc.cosmetic_code = s.cosmetic_code)
  ) INTO r
  FROM public.shop_items s JOIN public.cosmetics c ON c.code = s.cosmetic_code
  WHERE s.id = v_id;
  RETURN r;
END$$;

-- El cliente NO manda precio: se recalcula acá con la pieza del día del servidor.
CREATE OR REPLACE FUNCTION public.purchase_daily_offer(p_currency TEXT)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid UUID := auth.uid(); v_day DATE := public.app_today(); it RECORD; price INTEGER; bal INTEGER;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  IF p_currency NOT IN ('fichas', 'balones') THEN RETURN json_build_object('ok', false, 'error', 'bad_currency'); END IF;
  SELECT * INTO it FROM public.shop_items WHERE id = public._daily_offer_item(v_day);
  IF it IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;
  IF EXISTS(SELECT 1 FROM public.user_cosmetics WHERE user_id = uid AND cosmetic_code = it.cosmetic_code) THEN
    RETURN json_build_object('ok', false, 'error', 'already_owned');
  END IF;
  price := public._offer_price(CASE WHEN p_currency = 'fichas' THEN it.price_fichas ELSE it.price_balones END);
  IF price IS NULL THEN RETURN json_build_object('ok', false, 'error', 'currency_not_accepted'); END IF;

  INSERT INTO public.user_wallet (user_id) VALUES (uid) ON CONFLICT (user_id) DO NOTHING;
  SELECT CASE WHEN p_currency = 'fichas' THEN fichas ELSE balones END INTO bal
    FROM public.user_wallet WHERE user_id = uid FOR UPDATE;
  IF bal < price THEN RETURN json_build_object('ok', false, 'error', 'insufficient', 'balance', bal, 'price', price); END IF;

  IF p_currency = 'fichas' THEN
    UPDATE public.user_wallet SET fichas = fichas - price, updated_at = now() WHERE user_id = uid;
  ELSE
    UPDATE public.user_wallet SET balones = balones - price, updated_at = now() WHERE user_id = uid;
  END IF;
  INSERT INTO public.currency_ledger (user_id, currency, delta, reason, meta)
  VALUES (uid, p_currency, -price, 'daily_offer',
          jsonb_build_object('item', it.id, 'cosmetic', it.cosmetic_code, 'day', v_day, 'discount', 35));
  PERFORM public.grant_cosmetic(uid, it.cosmetic_code);
  RETURN json_build_object('ok', true, 'cosmetic', it.cosmetic_code, 'currency', p_currency, 'spent', price);
END$$;

-- ─── 11. Intento extra / revancha ───────────────────────────────────
--  extra    = perdiste el desafío del día → 10 Balones
--  revancha = ya lo ganaste y lo querés volver a jugar → 20 Balones
--  Tope 3 por día (todos los juegos, cualquier fuente). PRO: 1 gratis/día · Legend: 3.
--  El TIPO lo decide el servidor (último resultado de hoy), no el cliente.
CREATE TABLE IF NOT EXISTS public.extra_attempts (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  game_id    UUID NOT NULL REFERENCES public.games(id) ON DELETE CASCADE,
  day        DATE NOT NULL,
  kind       TEXT NOT NULL CHECK (kind IN ('extra', 'revancha')),
  source     TEXT NOT NULL CHECK (source IN ('balones', 'plan', 'ad')),
  cost       INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_extra_attempts_user_day ON public.extra_attempts(user_id, day);
ALTER TABLE public.extra_attempts ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Extra attempts read own" ON public.extra_attempts;
CREATE POLICY "Extra attempts read own" ON public.extra_attempts FOR SELECT TO authenticated USING (user_id = auth.uid());
REVOKE INSERT, UPDATE, DELETE ON public.extra_attempts FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public._plan_slug_of(p_uid UUID)
RETURNS TEXT LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT COALESCE((
    SELECT plan_slug FROM public.subscriptions
     WHERE user_id = p_uid AND status = 'active' AND plan_slug IN ('pro', 'legend')
       AND (current_period_end IS NULL OR current_period_end > now())
     LIMIT 1), 'free');
$$;

CREATE OR REPLACE FUNCTION public._day_start(p_day DATE)
RETURNS TIMESTAMPTZ LANGUAGE sql IMMUTABLE AS $$
  SELECT (p_day::timestamp AT TIME ZONE 'America/Argentina/Buenos_Aires');
$$;

-- Partidas de desafío permitidas hoy para un juego (1 + extras). Para que el
-- trigger de game_sessions (parche 07) pueda usarlo en vez de su tope fijo.
CREATE OR REPLACE FUNCTION public.challenge_attempts_allowed(p_uid UUID, p_game_id UUID)
RETURNS INTEGER LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT 1 + (SELECT count(*)::int FROM public.extra_attempts
               WHERE user_id = p_uid AND game_id = p_game_id AND day = public.app_today());
$$;

-- Estado del día y precio que correspondería para un juego (p_game_id opcional).
CREATE OR REPLACE FUNCTION public.get_extra_attempts(p_game_id UUID DEFAULT NULL)
RETURNS JSON LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid UUID := auth.uid(); v_day DATE := public.app_today(); v_plan TEXT;
  v_free INTEGER; v_used INTEGER; v_free_used INTEGER; v_by JSON; v_last TEXT; v_kind TEXT;
  v_sessions INTEGER; v_allowed INTEGER;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  v_plan := public._plan_slug_of(uid);
  v_free := CASE v_plan WHEN 'legend' THEN 3 WHEN 'pro' THEN 1 ELSE 0 END;
  SELECT count(*), count(*) FILTER (WHERE source = 'plan') INTO v_used, v_free_used
    FROM public.extra_attempts WHERE user_id = uid AND day = v_day;
  SELECT COALESCE(json_object_agg(game_id, n), '{}'::json) INTO v_by
    FROM (SELECT game_id, count(*) n FROM public.extra_attempts WHERE user_id = uid AND day = v_day GROUP BY game_id) t;
  IF p_game_id IS NOT NULL THEN
    SELECT metadata->>'result' INTO v_last FROM public.game_sessions
     WHERE user_id = uid AND game_id = p_game_id AND started_at >= public._day_start(v_day)
       AND metadata->>'mode' = 'challenge' AND ended_at IS NOT NULL
     ORDER BY started_at DESC LIMIT 1;
    v_kind := CASE WHEN v_last = 'win' THEN 'revancha' ELSE 'extra' END;
    SELECT count(*) INTO v_sessions FROM public.game_sessions
     WHERE user_id = uid AND game_id = p_game_id AND started_at >= public._day_start(v_day)
       AND metadata->>'mode' = 'challenge';
    v_allowed := public.challenge_attempts_allowed(uid, p_game_id);
  END IF;
  RETURN json_build_object(
    'ok', true, 'day', v_day, 'plan', v_plan, 'cap', 3, 'used', v_used, 'left', GREATEST(0, 3 - v_used),
    'free_total', v_free, 'free_left', GREATEST(0, LEAST(v_free - v_free_used, 3 - v_used)),
    'prices', json_build_object('extra', 10, 'revancha', 20), 'by_game', v_by,
    'kind', v_kind, 'price', CASE v_kind WHEN 'revancha' THEN 20 WHEN 'extra' THEN 10 END,
    'pending', CASE WHEN p_game_id IS NULL THEN NULL ELSE GREATEST(0, v_allowed - v_sessions) END
  );
END$$;

-- Núcleo compartido por Balones / plan / anuncio. Bloquea al usuario para
-- que dos compras simultáneas no pasen el tope.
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
  v_price := CASE v_kind WHEN 'revancha' THEN 20 ELSE 10 END;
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

CREATE OR REPLACE FUNCTION public.buy_extra_attempt(p_game_id UUID, p_kind TEXT DEFAULT NULL)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  IF p_kind IS NOT NULL AND p_kind NOT IN ('extra', 'revancha') THEN
    RETURN json_build_object('ok', false, 'error', 'bad_kind');
  END IF;
  RETURN public._grant_extra_attempt(auth.uid(), p_game_id, 'balones', p_kind);
END$$;

-- ─── 12. Anuncios con premio (AdMob SSV) ────────────────────────────
--  Flujo: el cliente pide un "intent" (valida elegibilidad y topes, devuelve un
--  nonce de un solo uso) → muestra el anuncio con customData = nonce → AdMob
--  llama a la edge function admob-ssv (firma verificada) → ad_reward_fulfill
--  acredita → el cliente consulta ad_reward_status(nonce).
--  Tipos y topes:
--    extra_attempt  (ref = game_id)    · cuenta en el tope de 3 intentos extra/día
--    double_reward  (ref = session_id) · 1 por partida, 5 por día
--    streak_save    (ref = NULL)       · 1 por semana (lunes a domingo, ART)
--  PRO/Legend nunca ven anuncios: el intent se rechaza.
CREATE TABLE IF NOT EXISTS public.ad_rewards (
  nonce          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  kind           TEXT NOT NULL CHECK (kind IN ('extra_attempt', 'double_reward', 'streak_save')),
  ref            UUID,
  day            DATE NOT NULL,
  status         TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'granted', 'rejected', 'expired')),
  result         JSONB,
  transaction_id TEXT UNIQUE,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  fulfilled_at   TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_ad_rewards_user_day ON public.ad_rewards(user_id, day, kind);
CREATE UNIQUE INDEX IF NOT EXISTS uq_ad_rewards_double_once ON public.ad_rewards(ref) WHERE kind = 'double_reward' AND status = 'granted';
ALTER TABLE public.ad_rewards ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Ad rewards read own" ON public.ad_rewards;
CREATE POLICY "Ad rewards read own" ON public.ad_rewards FOR SELECT TO authenticated USING (user_id = auth.uid());
REVOKE INSERT, UPDATE, DELETE ON public.ad_rewards FROM anon, authenticated;

-- Valida que la partida sea del usuario, de hoy, terminada, y calcula el premio a duplicar.
CREATE OR REPLACE FUNCTION public._double_reward_amounts(p_uid UUID, p_session UUID)
RETURNS JSON LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE s RECORD; v_xp INTEGER;
BEGIN
  SELECT * INTO s FROM public.game_sessions WHERE id = p_session AND user_id = p_uid;
  IF s IS NULL OR s.ended_at IS NULL THEN RETURN json_build_object('ok', false, 'error', 'bad_session'); END IF;
  IF s.started_at < public._day_start(public.app_today()) THEN RETURN json_build_object('ok', false, 'error', 'old_session'); END IF;
  SELECT COALESCE(sum(amount), 0) INTO v_xp FROM public.xp_events
   WHERE user_id = p_uid AND session_id = p_session AND reason NOT IN ('ad_double', 'level_up_bonus');
  v_xp := LEAST(GREATEST(v_xp, COALESCE(s.xp_earned, 0)), 300);          -- tope: 300 XP extra
  RETURN json_build_object('ok', true, 'xp', v_xp, 'fichas', CASE WHEN s.metadata->>'result' = 'win' THEN 10 ELSE 0 END,
                           'game_id', s.game_id);
END$$;

CREATE OR REPLACE FUNCTION public._ad_eligibility(p_uid UUID, p_kind TEXT, p_ref UUID)
RETURNS JSON LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_day DATE := public.app_today(); v_week DATE; n INTEGER; v_amt JSON; p RECORD; v_need INTEGER; v_prot INTEGER;
BEGIN
  IF public._plan_slug_of(p_uid) <> 'free' THEN RETURN json_build_object('ok', false, 'error', 'premium_no_ads'); END IF;
  IF p_kind = 'extra_attempt' THEN
    IF p_ref IS NULL OR NOT EXISTS(SELECT 1 FROM public.games WHERE id = p_ref) THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;
    SELECT count(*) INTO n FROM public.extra_attempts WHERE user_id = p_uid AND day = v_day;
    IF n >= 3 THEN RETURN json_build_object('ok', false, 'error', 'daily_cap'); END IF;
    SELECT count(*) INTO n FROM public.game_sessions
     WHERE user_id = p_uid AND game_id = p_ref AND started_at >= public._day_start(v_day)
       AND metadata->>'mode' = 'challenge';
    IF n < public.challenge_attempts_allowed(p_uid, p_ref) THEN RETURN json_build_object('ok', false, 'error', 'unused_attempt'); END IF;
  ELSIF p_kind = 'double_reward' THEN
    v_amt := public._double_reward_amounts(p_uid, p_ref);
    IF NOT (v_amt->>'ok')::boolean THEN RETURN v_amt; END IF;
    IF EXISTS(SELECT 1 FROM public.ad_rewards WHERE kind = 'double_reward' AND ref = p_ref AND status = 'granted') THEN
      RETURN json_build_object('ok', false, 'error', 'already_doubled');
    END IF;
    SELECT count(*) INTO n FROM public.ad_rewards WHERE user_id = p_uid AND day = v_day AND kind = 'double_reward' AND status = 'granted';
    IF n >= 5 THEN RETURN json_build_object('ok', false, 'error', 'daily_cap'); END IF;
  ELSIF p_kind = 'streak_save' THEN
    v_week := v_day - ((EXTRACT(ISODOW FROM v_day)::int) - 1);
    IF EXISTS(SELECT 1 FROM public.ad_rewards WHERE user_id = p_uid AND kind = 'streak_save' AND status = 'granted' AND day >= v_week) THEN
      RETURN json_build_object('ok', false, 'error', 'weekly_cap');
    END IF;
    SELECT daily_streak, last_activity_date INTO p FROM public.user_profiles WHERE id = p_uid;
    IF COALESCE(p.daily_streak, 0) <= 0 OR p.last_activity_date IS NULL OR p.last_activity_date >= v_day THEN
      RETURN json_build_object('ok', false, 'error', 'not_at_risk');
    END IF;
    -- Días que faltó (sin contar hoy). El protector cubre hasta 3 (parche 08).
    v_need := GREATEST(1, (v_day - p.last_activity_date) - 1);
    IF v_need > 3 THEN RETURN json_build_object('ok', false, 'error', 'too_late'); END IF;
    SELECT COALESCE(streak_protector, 0) INTO v_prot FROM public.powerup_inventory WHERE user_id = p_uid;
    IF COALESCE(v_prot, 0) >= v_need THEN RETURN json_build_object('ok', false, 'error', 'already_protected'); END IF;
    IF v_need - COALESCE(v_prot, 0) > 1 THEN RETURN json_build_object('ok', false, 'error', 'too_late'); END IF;
  ELSE
    RETURN json_build_object('ok', false, 'error', 'bad_kind');
  END IF;
  RETURN json_build_object('ok', true);
END$$;

CREATE OR REPLACE FUNCTION public.ad_reward_intent(p_kind TEXT, p_ref UUID DEFAULT NULL)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid UUID := auth.uid(); e JSON; v_nonce UUID; n INTEGER;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  e := public._ad_eligibility(uid, p_kind, p_ref);
  IF NOT (e->>'ok')::boolean THEN RETURN e; END IF;
  -- Freno anti-abuso: máx. 20 intents por día.
  SELECT count(*) INTO n FROM public.ad_rewards WHERE user_id = uid AND day = public.app_today();
  IF n >= 20 THEN RETURN json_build_object('ok', false, 'error', 'too_many'); END IF;
  INSERT INTO public.ad_rewards (user_id, kind, ref, day) VALUES (uid, p_kind, p_ref, public.app_today())
  RETURNING nonce INTO v_nonce;
  RETURN json_build_object('ok', true, 'nonce', v_nonce);
END$$;

CREATE OR REPLACE FUNCTION public.ad_reward_status(p_nonce UUID)
RETURNS JSON LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT COALESCE(
    (SELECT json_build_object('ok', true, 'status', status, 'kind', kind, 'result', result)
       FROM public.ad_rewards WHERE nonce = p_nonce AND user_id = auth.uid()),
    json_build_object('ok', false, 'error', 'not_found'));
$$;

-- Lo llama SOLO la edge function admob-ssv, después de verificar la firma de Google.
CREATE OR REPLACE FUNCTION public.ad_reward_fulfill(p_nonce UUID, p_user_id UUID, p_transaction_id TEXT)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE r RECORD; e JSON; v_res JSON; v_amt JSON;
BEGIN
  SELECT * INTO r FROM public.ad_rewards WHERE nonce = p_nonce FOR UPDATE;
  IF r IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;
  IF r.status <> 'pending' THEN RETURN json_build_object('ok', true, 'duplicate', true, 'status', r.status); END IF;
  IF p_user_id IS NOT NULL AND p_user_id <> r.user_id THEN
    UPDATE public.ad_rewards SET status = 'rejected', result = '{"error":"user_mismatch"}', fulfilled_at = now() WHERE nonce = p_nonce;
    RETURN json_build_object('ok', false, 'error', 'user_mismatch');
  END IF;
  IF r.created_at < now() - interval '2 hours' THEN
    UPDATE public.ad_rewards SET status = 'expired', fulfilled_at = now() WHERE nonce = p_nonce;
    RETURN json_build_object('ok', false, 'error', 'expired');
  END IF;

  e := public._ad_eligibility(r.user_id, r.kind, r.ref);      -- re-chequeo: los topes pudieron cambiar
  IF NOT (e->>'ok')::boolean THEN
    UPDATE public.ad_rewards SET status = 'rejected', result = e::jsonb, transaction_id = p_transaction_id, fulfilled_at = now() WHERE nonce = p_nonce;
    RETURN e;
  END IF;

  IF r.kind = 'extra_attempt' THEN
    v_res := public._grant_extra_attempt(r.user_id, r.ref, 'ad', NULL);
  ELSIF r.kind = 'double_reward' THEN
    v_amt := public._double_reward_amounts(r.user_id, r.ref);
    IF (v_amt->>'xp')::int > 0 THEN
      INSERT INTO public.xp_events (user_id, game_id, amount, reason, session_id, meta)
      VALUES (r.user_id, (v_amt->>'game_id')::uuid, (v_amt->>'xp')::int, 'ad_double', r.ref, jsonb_build_object('source', 'ad'));
    END IF;
    IF (v_amt->>'fichas')::int > 0 THEN
      PERFORM public.award_fichas(r.user_id, (v_amt->>'fichas')::int, 'ad_double', jsonb_build_object('session', r.ref));
    END IF;
    v_res := json_build_object('ok', true, 'xp', (v_amt->>'xp')::int, 'fichas', (v_amt->>'fichas')::int);
  ELSE -- streak_save: 1 protector de racha (el parche 08 lo consume al volver a jugar)
    INSERT INTO public.powerup_inventory (user_id) VALUES (r.user_id) ON CONFLICT DO NOTHING;
    UPDATE public.powerup_inventory SET streak_protector = streak_protector + 1 WHERE user_id = r.user_id;
    v_res := json_build_object('ok', true, 'protector', 1);
  END IF;

  UPDATE public.ad_rewards
     SET status = CASE WHEN (v_res->>'ok')::boolean THEN 'granted' ELSE 'rejected' END,
         result = v_res::jsonb, transaction_id = p_transaction_id, fulfilled_at = now()
   WHERE nonce = p_nonce;
  RETURN v_res;
END$$;

-- ─── 13. Permisos ───────────────────────────────────────────────────
DO $$
DECLARE f TEXT;
BEGIN
  -- Internas / de servidor: nadie desde el cliente.
  FOREACH f IN ARRAY ARRAY[
    'public.iap_event_begin(text, text, text, jsonb)',
    'public.iap_event_finish(text, text, text)',
    'public.iap_grant_product(uuid, text, text, text, jsonb)',
    'public.iap_refund_grant(text)',
    'public.iap_sync_subscription(uuid, text, text, text, timestamptz, timestamptz)',
    'public.iap_expire_subscription(uuid, text, text)',
    'public.ad_reward_fulfill(uuid, uuid, text)',
    'public._grant_extra_attempt(uuid, uuid, text, text)',
    'public._ad_eligibility(uuid, text, uuid)',
    'public._double_reward_amounts(uuid, uuid)',
    'public._daily_offer_item(date)',
    'public._plan_slug_of(uuid)',
    'public.challenge_attempts_allowed(uuid, uuid)'
  ] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
  -- user_is_premium la usan funciones SECURITY DEFINER: no hace falta exponerla.
  EXECUTE 'REVOKE ALL ON FUNCTION public.user_is_premium(uuid) FROM PUBLIC, anon, authenticated';
  -- RPCs de cliente.
  FOREACH f IN ARRAY ARRAY[
    'public.get_starter_pack()',
    'public.get_daily_offer()',
    'public.purchase_daily_offer(text)',
    'public.get_extra_attempts(uuid)',
    'public.buy_extra_attempt(uuid, text)',
    'public.ad_reward_intent(text, uuid)',
    'public.ad_reward_status(uuid)'
  ] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;

COMMIT;

-- ════════════════════════════════════════════════════════════════════
--  ROLLBACK (correr a mano si hace falta; borra datos de compras: exportalos antes)
-- ════════════════════════════════════════════════════════════════════
-- BEGIN;
-- DROP FUNCTION IF EXISTS public.ad_reward_fulfill(uuid, uuid, text);
-- DROP FUNCTION IF EXISTS public.ad_reward_status(uuid);
-- DROP FUNCTION IF EXISTS public.ad_reward_intent(text, uuid);
-- DROP FUNCTION IF EXISTS public._ad_eligibility(uuid, text, uuid);
-- DROP FUNCTION IF EXISTS public._double_reward_amounts(uuid, uuid);
-- DROP FUNCTION IF EXISTS public.buy_extra_attempt(uuid, text);
-- DROP FUNCTION IF EXISTS public._grant_extra_attempt(uuid, uuid, text, text);
-- DROP FUNCTION IF EXISTS public.get_extra_attempts(uuid);
-- DROP FUNCTION IF EXISTS public.challenge_attempts_allowed(uuid, uuid);
-- DROP FUNCTION IF EXISTS public._day_start(date);
-- DROP FUNCTION IF EXISTS public._plan_slug_of(uuid);
-- DROP FUNCTION IF EXISTS public.purchase_daily_offer(text);
-- DROP FUNCTION IF EXISTS public.get_daily_offer();
-- DROP FUNCTION IF EXISTS public._offer_price(integer);
-- DROP FUNCTION IF EXISTS public._daily_offer_item(date);
-- DROP FUNCTION IF EXISTS public.get_starter_pack();
-- DROP FUNCTION IF EXISTS public.iap_expire_subscription(uuid, text, text);
-- DROP FUNCTION IF EXISTS public.iap_sync_subscription(uuid, text, text, text, timestamptz, timestamptz);
-- DROP FUNCTION IF EXISTS public.iap_refund_grant(text);
-- DROP FUNCTION IF EXISTS public.iap_grant_product(uuid, text, text, text, jsonb);
-- DROP FUNCTION IF EXISTS public.iap_event_finish(text, text, text);
-- DROP FUNCTION IF EXISTS public.iap_event_begin(text, text, text, jsonb);
-- CREATE OR REPLACE FUNCTION public.user_is_premium(p_user_id UUID)
-- RETURNS BOOLEAN LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
--   SELECT EXISTS(SELECT 1 FROM public.subscriptions WHERE user_id = p_user_id AND status = 'active'
--     AND plan_slug IN ('pro','legend') AND (current_period_end IS NULL OR current_period_end > now()));
-- $$;
-- DROP TABLE IF EXISTS public.ad_rewards;
-- DROP TABLE IF EXISTS public.extra_attempts;
-- DROP TABLE IF EXISTS public.platea_passes;
-- DROP TABLE IF EXISTS public.user_purchase_flags;
-- DROP TABLE IF EXISTS public.iap_grants;
-- DROP TABLE IF EXISTS public.iap_webhook_events;
-- DROP TABLE IF EXISTS public.iap_products;
-- DELETE FROM public.cosmetics WHERE code = 'frame_debut'
--   AND NOT EXISTS (SELECT 1 FROM public.user_cosmetics uc WHERE uc.cosmetic_code = 'frame_debut');
-- ALTER TABLE public.subscriptions DROP CONSTRAINT IF EXISTS subscriptions_provider_check;
-- ALTER TABLE public.subscriptions ADD CONSTRAINT subscriptions_provider_check
--   CHECK (provider IN ('mercadopago','stripe', NULL));   -- ojo: falla si ya hay filas de tiendas
-- -- plans: las columnas *_annual pueden quedar; para volver precios: ver backup_20261126.plans
-- COMMIT;
