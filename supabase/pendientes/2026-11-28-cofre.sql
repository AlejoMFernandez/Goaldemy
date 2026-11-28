-- ============================================================
-- PENDIENTE · NO APLICADO · 2026-11-28 (rama feat/liga-eventos)
-- QUÉ: COFRE CON PROBABILIDADES VISIBLES.
--      Precio: 100 Balones o 2.500 Fichas (brief de precios, tanda 5).
--      Rareza: Común 60 % · Rara 28 % · Épica 10 % · Legendaria 2 %.
--      Garantía: el cofre n.° 30 sin legendaria es legendaria sí o sí.
--      Duplicado (ya tenés la pieza) → se convierte en Fichas:
--        común 150 · rara 400 · épica 1.000 · legendaria 2.500.
-- CÓMO: open_chest(p_currency) hace TODO en el servidor: valida saldo, descuenta
--      (ledger 'chest_open'), sortea con random() de Postgres, elige la pieza,
--      entrega con grant_cosmetic o acredita Fichas, y guarda el registro.
--      get_chest_info() devuelve precios, probabilidades, contador de garantía y
--      tabla de duplicados (lo que muestra "Ver probabilidades").
-- POOL: chest_pool. Se siembra con las piezas de la tienda que NO son PRO
--      (premium_only) ni exclusivas (unlock_level 999). Se edita a mano.
-- SEGURIDAD: tablas con RLS, sin escritura del cliente. El sorteo nunca pasa
--      por el cliente.
-- DEPENDE DE: cosmetics, user_cosmetics, shop_items, user_wallet,
--      currency_ledger, owns_cosmetic, grant_cosmetic, award_fichas.
-- IDEMPOTENTE: IF NOT EXISTS / CREATE OR REPLACE / ON CONFLICT.
-- ROLLBACK: bloque comentado al final.
-- ============================================================

BEGIN;

-- ─── 1. Configuración (una sola fila) ───────────────────────
CREATE TABLE IF NOT EXISTS public.chest_config (
  id             BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
  price_balones  INTEGER NOT NULL DEFAULT 100,
  price_fichas   INTEGER NOT NULL DEFAULT 2500,
  -- Probabilidades en puntos básicos (1 % = 100). Tienen que sumar 10.000.
  odds_common    INTEGER NOT NULL DEFAULT 6000,
  odds_rare      INTEGER NOT NULL DEFAULT 2800,
  odds_epic      INTEGER NOT NULL DEFAULT 1000,
  odds_legendary INTEGER NOT NULL DEFAULT 200,
  pity_at        INTEGER NOT NULL DEFAULT 30,
  dup_common     INTEGER NOT NULL DEFAULT 150,
  dup_rare       INTEGER NOT NULL DEFAULT 400,
  dup_epic       INTEGER NOT NULL DEFAULT 1000,
  dup_legendary  INTEGER NOT NULL DEFAULT 2500,
  active         BOOLEAN NOT NULL DEFAULT true,
  CHECK (odds_common + odds_rare + odds_epic + odds_legendary = 10000)
);
INSERT INTO public.chest_config (id) VALUES (true) ON CONFLICT (id) DO NOTHING;
ALTER TABLE public.chest_config ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Chest config public read" ON public.chest_config;
CREATE POLICY "Chest config public read" ON public.chest_config FOR SELECT USING (true);

-- ─── 2. Pool de piezas ──────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.chest_pool (
  cosmetic_code TEXT PRIMARY KEY REFERENCES public.cosmetics(code) ON DELETE CASCADE,
  active        BOOLEAN NOT NULL DEFAULT true
);
ALTER TABLE public.chest_pool ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Chest pool public read" ON public.chest_pool;
CREATE POLICY "Chest pool public read" ON public.chest_pool FOR SELECT USING (true);

INSERT INTO public.chest_pool (cosmetic_code)
SELECT c.code
  FROM public.cosmetics c
  JOIN public.shop_items s ON s.cosmetic_code = c.code AND s.active
 WHERE c.active AND NOT c.premium_only AND c.unlock_level < 999
ON CONFLICT (cosmetic_code) DO NOTHING;

-- ─── 3. Estado de garantía por usuario + registro ───────────
CREATE TABLE IF NOT EXISTS public.user_chest_state (
  user_id         UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  opened          INTEGER NOT NULL DEFAULT 0,
  since_legendary INTEGER NOT NULL DEFAULT 0,   -- cofres abiertos desde la última legendaria
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.user_chest_state ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Chest state read own" ON public.user_chest_state;
CREATE POLICY "Chest state read own" ON public.user_chest_state FOR SELECT USING (auth.uid() = user_id);

CREATE TABLE IF NOT EXISTS public.chest_openings (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  currency      TEXT NOT NULL CHECK (currency IN ('fichas','balones')),
  price         INTEGER NOT NULL,
  roll          INTEGER,                 -- 0..9999 (NULL si fue por garantía)
  rarity        TEXT NOT NULL,
  pity          BOOLEAN NOT NULL DEFAULT false,
  cosmetic_code TEXT,
  duplicate     BOOLEAN NOT NULL DEFAULT false,
  fichas_refund INTEGER NOT NULL DEFAULT 0,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_chest_openings_user ON public.chest_openings(user_id, created_at DESC);
ALTER TABLE public.chest_openings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Chest openings read own" ON public.chest_openings;
CREATE POLICY "Chest openings read own" ON public.chest_openings FOR SELECT USING (auth.uid() = user_id);

-- ─── 4. RPC: get_chest_info() ───────────────────────────────
CREATE OR REPLACE FUNCTION public.get_chest_info()
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid UUID := auth.uid(); cfg RECORD; v_since INTEGER; v_pool JSON;
BEGIN
  SELECT * INTO cfg FROM public.chest_config WHERE id;
  IF cfg IS NULL OR NOT cfg.active THEN RETURN json_build_object('active', false); END IF;
  SELECT since_legendary INTO v_since FROM public.user_chest_state WHERE user_id = uid;
  SELECT json_object_agg(r, n) INTO v_pool FROM (
    SELECT c.rarity AS r, count(*) AS n FROM public.chest_pool p JOIN public.cosmetics c ON c.code = p.cosmetic_code
     WHERE p.active AND c.active GROUP BY c.rarity) t;
  RETURN json_build_object(
    'active', true,
    'price', json_build_object('balones', cfg.price_balones, 'fichas', cfg.price_fichas),
    'odds', json_build_object('common', cfg.odds_common / 100.0, 'rare', cfg.odds_rare / 100.0,
                              'epic', cfg.odds_epic / 100.0, 'legendary', cfg.odds_legendary / 100.0),
    'duplicate_fichas', json_build_object('common', cfg.dup_common, 'rare', cfg.dup_rare,
                                          'epic', cfg.dup_epic, 'legendary', cfg.dup_legendary),
    'pity_at', cfg.pity_at,
    'since_legendary', COALESCE(v_since, 0),
    'pool', COALESCE(v_pool, '{}'::json)
  );
END$$;

-- ─── 5. RPC: open_chest(p_currency) ─────────────────────────
CREATE OR REPLACE FUNCTION public.open_chest(p_currency TEXT)
RETURNS JSON LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid     UUID := auth.uid();
  cfg     RECORD;
  v_price INTEGER;
  v_bal   INTEGER;
  v_since INTEGER;
  v_roll  INTEGER;
  v_pity  BOOLEAN := false;
  v_rar   TEXT;
  c       RECORD;
  v_dup   BOOLEAN := false;
  v_ref   INTEGER := 0;
  v_w     RECORD;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  IF p_currency NOT IN ('fichas','balones') THEN RETURN json_build_object('ok', false, 'error', 'bad_currency'); END IF;
  SELECT * INTO cfg FROM public.chest_config WHERE id;
  IF cfg IS NULL OR NOT cfg.active THEN RETURN json_build_object('ok', false, 'error', 'inactive'); END IF;
  v_price := CASE WHEN p_currency = 'fichas' THEN cfg.price_fichas ELSE cfg.price_balones END;

  -- Saldo (bloqueado para descontar atómico, igual que purchase_shop_item).
  INSERT INTO public.user_wallet (user_id) VALUES (uid) ON CONFLICT (user_id) DO NOTHING;
  SELECT CASE WHEN p_currency = 'fichas' THEN fichas ELSE balones END INTO v_bal
    FROM public.user_wallet WHERE user_id = uid FOR UPDATE;
  IF v_bal < v_price THEN
    RETURN json_build_object('ok', false, 'error', 'insufficient', 'balance', v_bal, 'price', v_price);
  END IF;

  -- Garantía (bloqueada: dos aperturas a la vez no pisan el contador).
  INSERT INTO public.user_chest_state (user_id) VALUES (uid) ON CONFLICT (user_id) DO NOTHING;
  SELECT since_legendary INTO v_since FROM public.user_chest_state WHERE user_id = uid FOR UPDATE;
  v_since := v_since + 1;

  IF v_since >= cfg.pity_at THEN
    v_rar := 'legendary'; v_pity := true; v_roll := NULL;
  ELSE
    v_roll := floor(random() * 10000)::int;   -- 0..9999
    v_rar := CASE
      WHEN v_roll < cfg.odds_legendary                                   THEN 'legendary'
      WHEN v_roll < cfg.odds_legendary + cfg.odds_epic                   THEN 'epic'
      WHEN v_roll < cfg.odds_legendary + cfg.odds_epic + cfg.odds_rare   THEN 'rare'
      ELSE 'common' END;
  END IF;

  -- Pieza al azar de esa rareza (uniforme dentro de la rareza).
  SELECT co.* INTO c
    FROM public.chest_pool p JOIN public.cosmetics co ON co.code = p.cosmetic_code
   WHERE p.active AND co.active AND co.rarity = v_rar
   ORDER BY random() LIMIT 1;

  IF c IS NULL OR public.owns_cosmetic(uid, c.code) THEN
    -- Duplicado (o rareza sin piezas en el pool): Fichas.
    v_dup := true;
    v_ref := CASE v_rar WHEN 'legendary' THEN cfg.dup_legendary WHEN 'epic' THEN cfg.dup_epic
                        WHEN 'rare' THEN cfg.dup_rare ELSE cfg.dup_common END;
  END IF;

  -- Cobro.
  IF p_currency = 'fichas' THEN
    UPDATE public.user_wallet SET fichas = fichas - v_price, updated_at = now() WHERE user_id = uid;
  ELSE
    UPDATE public.user_wallet SET balones = balones - v_price, updated_at = now() WHERE user_id = uid;
  END IF;
  INSERT INTO public.currency_ledger (user_id, currency, delta, reason, meta)
    VALUES (uid, p_currency, -v_price, 'chest_open',
            json_build_object('rarity', v_rar, 'pity', v_pity, 'cosmetic', c.code)::jsonb);

  -- Entrega.
  IF v_dup THEN
    PERFORM public.award_fichas(uid, v_ref, 'chest_duplicate', json_build_object('rarity', v_rar, 'cosmetic', c.code)::jsonb);
  ELSE
    PERFORM public.grant_cosmetic(uid, c.code);
  END IF;

  UPDATE public.user_chest_state
     SET opened = opened + 1,
         since_legendary = CASE WHEN v_rar = 'legendary' THEN 0 ELSE v_since END,
         updated_at = now()
   WHERE user_id = uid;

  INSERT INTO public.chest_openings (user_id, currency, price, roll, rarity, pity, cosmetic_code, duplicate, fichas_refund)
  VALUES (uid, p_currency, v_price, v_roll, v_rar, v_pity, c.code, v_dup, v_ref);

  SELECT fichas, balones INTO v_w FROM public.user_wallet WHERE user_id = uid;

  RETURN json_build_object(
    'ok', true,
    'rarity', v_rar,
    'pity', v_pity,
    'duplicate', v_dup,
    'fichas_refund', v_ref,
    'cosmetic', CASE WHEN c.code IS NULL THEN NULL ELSE
      json_build_object('code', c.code, 'type', c.type, 'name', c.name, 'rarity', c.rarity, 'style_key', c.style_key) END,
    'since_legendary', CASE WHEN v_rar = 'legendary' THEN 0 ELSE v_since END,
    'pity_at', cfg.pity_at,
    'wallet', json_build_object('fichas', v_w.fichas, 'balones', v_w.balones)
  );
END$$;

-- ─── 6. Permisos ────────────────────────────────────────────
REVOKE ALL ON FUNCTION public.get_chest_info()   FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.open_chest(TEXT)   FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_chest_info() TO authenticated;
GRANT EXECUTE ON FUNCTION public.open_chest(TEXT) TO authenticated;

COMMIT;

-- ─── Controles útiles ───────────────────────────────────────
-- Distribución real de los últimos 30 días (tiene que parecerse a 60/28/10/2):
--   SELECT rarity, count(*), round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS pct
--     FROM public.chest_openings WHERE created_at > now() - interval '30 days' AND NOT pity GROUP BY 1;
-- Apagar el cofre sin tocar el front:  UPDATE public.chest_config SET active = false;

-- ─── ROLLBACK ───────────────────────────────────────────────
-- BEGIN;
--   DROP FUNCTION IF EXISTS public.open_chest(TEXT);
--   DROP FUNCTION IF EXISTS public.get_chest_info();
--   DROP TABLE IF EXISTS public.chest_openings;
--   DROP TABLE IF EXISTS public.user_chest_state;
--   DROP TABLE IF EXISTS public.chest_pool;
--   DROP TABLE IF EXISTS public.chest_config;
-- COMMIT;
-- (Las piezas ya entregadas quedan en user_cosmetics; los movimientos en currency_ledger.)
