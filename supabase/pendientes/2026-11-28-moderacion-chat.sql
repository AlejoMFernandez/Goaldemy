-- ════════════════════════════════════════════════════════════════════
--  2026-11-28 — MODERACIÓN DEL CHAT (Apple 1.2 / Google Play UGC)
-- ════════════════════════════════════════════════════════════════════
--  QUÉ:
--   1) user_blocks: bloquear / desbloquear usuarios.
--      - Un bloqueado no te puede mandar mensajes directos (y vos tampoco a él
--        mientras lo tengas bloqueado).
--      - No ves sus mensajes: ni en DMs ni en el chat global (RLS restrictiva).
--   2) content_reports: reportar un mensaje (DM o chat global) o un usuario,
--      con motivo + texto opcional. El servidor guarda una COPIA del texto del
--      mensaje (los DMs se purgan a las 48 h: sin la copia no habría evidencia).
--   3) Columna hidden en direct_messages y global_chat_messages: un admin
--      oculta un mensaje y deja de verse para todos (salvo admins).
--   4) Filtro de insultos en el servidor (trigger BEFORE INSERT):
--      - Insultos comunes → se tapan con "****".
--      - Odio / amenazas / incitar a lastimarse → se RECHAZA el mensaje
--        (error 'mod_rejected').
--      La lista es la misma que src/services/moderation.js (el cliente avisa
--      antes de mandar). Si cambiás una, cambiá la otra.
--   5) Arregla un hueco viejo: la política "DM update read by recipient"
--      dejaba al destinatario reescribir content/sender_id de los mensajes que
--      recibía. Un trigger BEFORE UPDATE deja cambiar sólo "read".
--   6) RPCs (todas SECURITY DEFINER, search_path = public):
--      usuario:  block_user, unblock_user, get_blocked_users, report_content
--      admin:    admin_list_reports, admin_resolve_report, admin_hide_message
--
--  POR QUÉ: Apple (guideline 1.2) y Google Play (contenido generado por
--      usuarios) exigen, para apps con chat: filtro de contenido, reportar,
--      bloquear y que el desarrollador actúe sobre los reportes.
--
--  DEPENDE DE: nada. Es independiente de los parches 02–10 y del 03.
--      (El 03 ya incluye user_blocks / content_reports en el borrado de
--      cuenta; si se corre antes que este, simplemente las saltea.)
--
--  RIESGO: Bajo-medio.
--   - Las políticas nuevas son RESTRICTIVE: se suman (AND) a las que ya hay,
--     sin depender de cómo se llamen en prod. Si un mensaje no tiene bloqueo
--     ni hidden, todo se ve igual que antes.
--   - El trigger de insert puede rechazar mensajes con odio/amenazas. El
--     cliente actual (sin el front nuevo) mostraría "No se pudo enviar".
--   - Realtime (postgres_changes) respeta RLS de SELECT: los mensajes de un
--     bloqueado tampoco llegan en vivo.
--
--  ROLLBACK: bloque comentado al final.
-- ════════════════════════════════════════════════════════════════════

BEGIN;

-- ─── 0. Helpers ─────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public._mod_is_admin()
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_profiles WHERE id = auth.uid() AND role = 'admin');
$$;
-- Se usa dentro de políticas RLS → el rol que consulta necesita EXECUTE.
-- Sólo dice si VOS sos admin: no filtra nada de otros.
REVOKE ALL ON FUNCTION public._mod_is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._mod_is_admin() TO authenticated, service_role;

-- ─── 1. Bloqueos ────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.user_blocks (
  blocker_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  blocked_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id),
  CONSTRAINT user_blocks_not_self CHECK (blocker_id <> blocked_id)
);
CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked ON public.user_blocks (blocked_id);
ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;

-- Sólo lectura de tus propios bloqueos. Altas y bajas por RPC.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='user_blocks' AND policyname='mod_blocks_select_own') THEN
    CREATE POLICY "mod_blocks_select_own" ON public.user_blocks
      FOR SELECT TO authenticated USING (blocker_id = auth.uid());
  END IF;
END $$;
REVOKE ALL ON public.user_blocks FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.user_blocks FROM authenticated;
GRANT SELECT ON public.user_blocks TO authenticated;

-- ¿Hay bloqueo entre a y b (en cualquier dirección)? Interna (triggers/RPC).
CREATE OR REPLACE FUNCTION public._mod_blocked_between(a UUID, b UUID)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_blocks
    WHERE (blocker_id = a AND blocked_id = b) OR (blocker_id = b AND blocked_id = a)
  );
$$;
REVOKE ALL ON FUNCTION public._mod_blocked_between(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._mod_blocked_between(UUID, UUID) TO service_role;

CREATE OR REPLACE FUNCTION public.block_user(p_user_id UUID)
RETURNS JSON
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid UUID := auth.uid();
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  IF p_user_id IS NULL OR p_user_id = uid THEN RETURN json_build_object('ok', false, 'error', 'invalid'); END IF;
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = p_user_id) THEN
    RETURN json_build_object('ok', false, 'error', 'not_found');
  END IF;
  IF (SELECT count(*) FROM public.user_blocks WHERE blocker_id = uid) >= 500 THEN
    RETURN json_build_object('ok', false, 'error', 'limit');
  END IF;
  INSERT INTO public.user_blocks (blocker_id, blocked_id) VALUES (uid, p_user_id)
  ON CONFLICT DO NOTHING;
  RETURN json_build_object('ok', true);
END$$;
REVOKE ALL ON FUNCTION public.block_user(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.block_user(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.unblock_user(p_user_id UUID)
RETURNS JSON
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid UUID := auth.uid();
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  DELETE FROM public.user_blocks WHERE blocker_id = uid AND blocked_id = p_user_id;
  RETURN json_build_object('ok', true);
END$$;
REVOKE ALL ON FUNCTION public.unblock_user(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.unblock_user(UUID) TO authenticated;

-- Lista para Ajustes → Usuarios bloqueados (con nombre y avatar públicos).
CREATE OR REPLACE FUNCTION public.get_blocked_users()
RETURNS TABLE (user_id UUID, display_name TEXT, avatar_url TEXT, blocked_at TIMESTAMPTZ)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT b.blocked_id, p.display_name, p.avatar_url, b.created_at
  FROM public.user_blocks b
  LEFT JOIN public.user_profiles p ON p.id = b.blocked_id
  WHERE b.blocker_id = auth.uid()
  ORDER BY b.created_at DESC;
$$;
REVOKE ALL ON FUNCTION public.get_blocked_users() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_blocked_users() TO authenticated;

-- ─── 2. Columna hidden ──────────────────────────────────────────────
ALTER TABLE public.direct_messages      ADD COLUMN IF NOT EXISTS hidden BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE public.global_chat_messages ADD COLUMN IF NOT EXISTS hidden BOOLEAN NOT NULL DEFAULT false;

-- ─── 3. Filtro de insultos ──────────────────────────────────────────
-- Arma un regex tolerante a mayúsculas, tildes, leet (4→a, 3→e, 1→i, 0→o,
-- 5→s, @→a, $→s) y letras estiradas ("pelotuuudo"). Los espacios de una
-- frase aceptan cualquier separador.
CREATE OR REPLACE FUNCTION public._mod_word_regex(p_word TEXT)
RETURNS TEXT
LANGUAGE plpgsql IMMUTABLE SET search_path = public AS $$
DECLARE
  v_out TEXT := '';
  ch TEXT;
  i INT;
BEGIN
  FOR i IN 1..char_length(p_word) LOOP
    ch := substr(p_word, i, 1);
    v_out := v_out || CASE ch
      WHEN 'a' THEN '[aáà4@]+'
      WHEN 'e' THEN '[eéè3]+'
      WHEN 'i' THEN '[iíì1!]+'
      WHEN 'o' THEN '[oóò0]+'
      WHEN 'u' THEN '[uúü]+'
      WHEN 's' THEN '[s5$]+'
      WHEN 'c' THEN '[ck]+'
      WHEN ' ' THEN '[^[:alnum:]]+'
      ELSE ch || '+'
    END;
  END LOOP;
  RETURN '(?<![[:alnum:]])' || v_out || '(?![[:alnum:]])';
END$$;
REVOKE ALL ON FUNCTION public._mod_word_regex(TEXT) FROM PUBLIC, anon, authenticated;

-- Devuelve { action: 'ok' | 'mask' | 'reject', text: <texto tapado> }.
-- MANTENER IGUAL a MASK_WORDS / REJECT_WORDS de src/services/moderation.js.
CREATE OR REPLACE FUNCTION public._mod_filter_text(p_text TEXT)
RETURNS JSONB
LANGUAGE plpgsql IMMUTABLE SET search_path = public AS $$
DECLARE
  reject_words TEXT[] := ARRAY[
    'matate', 'suicidate', 'ahorcate', 'tirate de un puente', 'ojala te mueras', 'ojala te muera',
    'te voy a matar', 'te voy a cagar a tiros', 'te voy a buscar', 'se donde vivis',
    'negro de mierda', 'negros de mierda', 'judio de mierda', 'judios de mierda',
    'bolita de mierda', 'paragua de mierda', 'peruca de mierda', 'sidoso', 'sidosa',
    'heil hitler', 'sieg heil'
  ];
  mask_words TEXT[] := ARRAY[
    'hijo de puta', 'hija de puta', 'hijos de puta', 'hdp', 'la concha de tu madre', 'la concha de tu hermana',
    'concha de tu madre', 'ctm', 'lcdtm', 'conchudo', 'conchuda', 'pelotudo', 'pelotuda', 'pelotudos', 'pelotudas',
    'forro', 'forra', 'forros', 'forras', 'mogolico', 'mogolica', 'mogolicos', 'trolo', 'trola', 'trolos',
    'maricon', 'maricones', 'puto', 'puta', 'putos', 'putas', 'putita', 'chupala', 'chupame la pija', 'chupame',
    'pija', 'verga', 'garcha', 'culiado', 'culiao', 'culeado', 'cornudo', 'cornuda', 'mierda', 'imbecil',
    'imbeciles', 'tarado', 'tarada', 'retrasado', 'retrasada', 'sorete', 'soretes', 'cagon', 'cagona'
  ];
  w TEXT;
  v TEXT := coalesce(p_text, '');
  v_action TEXT := 'ok';
BEGIN
  FOREACH w IN ARRAY reject_words LOOP
    IF v ~* public._mod_word_regex(w) THEN
      RETURN jsonb_build_object('action', 'reject', 'text', v);
    END IF;
  END LOOP;
  FOREACH w IN ARRAY mask_words LOOP
    IF v ~* public._mod_word_regex(w) THEN
      v := regexp_replace(v, public._mod_word_regex(w), '****', 'gi');
      v_action := 'mask';
    END IF;
  END LOOP;
  RETURN jsonb_build_object('action', v_action, 'text', v);
END$$;
REVOKE ALL ON FUNCTION public._mod_filter_text(TEXT) FROM PUBLIC, anon, authenticated;

-- ─── 4. Triggers de mensajes directos ───────────────────────────────
CREATE OR REPLACE FUNCTION public._mod_dm_before_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE f JSONB;
BEGIN
  IF public._mod_blocked_between(NEW.sender_id, NEW.recipient_id) THEN
    RAISE EXCEPTION 'mod_blocked' USING ERRCODE = 'P0001',
      HINT = 'No podés mandarle mensajes a este usuario.';
  END IF;
  f := public._mod_filter_text(NEW.content);
  IF f->>'action' = 'reject' THEN
    RAISE EXCEPTION 'mod_rejected' USING ERRCODE = 'P0001',
      HINT = 'Tu mensaje rompe las reglas de convivencia.';
  END IF;
  NEW.content := f->>'text';
  NEW.hidden := false;
  RETURN NEW;
END$$;
REVOKE ALL ON FUNCTION public._mod_dm_before_insert() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_mod_dm_before_insert ON public.direct_messages;
CREATE TRIGGER trg_mod_dm_before_insert
  BEFORE INSERT ON public.direct_messages
  FOR EACH ROW EXECUTE FUNCTION public._mod_dm_before_insert();

-- El destinatario sólo puede marcar como leído. Admin / service_role / SQL
-- Editor pueden cambiar hidden (y el resto).
CREATE OR REPLACE FUNCTION public._mod_dm_before_update()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_claims TEXT := current_setting('request.jwt.claims', true);
BEGIN
  IF v_claims IS NULL OR v_claims = '' OR (v_claims::json->>'role') = 'service_role' OR public._mod_is_admin() THEN
    RETURN NEW;
  END IF;
  NEW.content      := OLD.content;
  NEW.sender_id    := OLD.sender_id;
  NEW.recipient_id := OLD.recipient_id;
  NEW.created_at   := OLD.created_at;
  NEW.hidden       := OLD.hidden;
  RETURN NEW;
END$$;
REVOKE ALL ON FUNCTION public._mod_dm_before_update() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_mod_dm_before_update ON public.direct_messages;
CREATE TRIGGER trg_mod_dm_before_update
  BEFORE UPDATE ON public.direct_messages
  FOR EACH ROW EXECUTE FUNCTION public._mod_dm_before_update();

-- Lectura: no ves mensajes ocultos ni los de alguien que bloqueaste.
-- RESTRICTIVE = se suma con AND a "DM select own" (o como se llame en prod).
DROP POLICY IF EXISTS "mod_dm_select_visible" ON public.direct_messages;
CREATE POLICY "mod_dm_select_visible" ON public.direct_messages
  AS RESTRICTIVE FOR SELECT TO authenticated
  USING (
    public._mod_is_admin()
    OR (
      NOT hidden
      AND (sender_id = auth.uid()
           OR NOT EXISTS (SELECT 1 FROM public.user_blocks b
                          WHERE b.blocker_id = auth.uid() AND b.blocked_id = direct_messages.sender_id))
    )
  );

-- ─── 5. Chat global ─────────────────────────────────────────────────
-- (Hoy la app no tiene pantalla de chat global; la tabla existe en prod.
--  Queda moderada por si se reactiva.)
CREATE OR REPLACE FUNCTION public._mod_global_before_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE f JSONB;
BEGIN
  f := public._mod_filter_text(NEW.content);
  IF f->>'action' = 'reject' THEN
    RAISE EXCEPTION 'mod_rejected' USING ERRCODE = 'P0001',
      HINT = 'Tu mensaje rompe las reglas de convivencia.';
  END IF;
  NEW.content := f->>'text';
  NEW.hidden := false;
  RETURN NEW;
END$$;
REVOKE ALL ON FUNCTION public._mod_global_before_insert() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_mod_global_before_insert ON public.global_chat_messages;
CREATE TRIGGER trg_mod_global_before_insert
  BEFORE INSERT ON public.global_chat_messages
  FOR EACH ROW EXECUTE FUNCTION public._mod_global_before_insert();

DROP POLICY IF EXISTS "mod_global_select_visible" ON public.global_chat_messages;
CREATE POLICY "mod_global_select_visible" ON public.global_chat_messages
  AS RESTRICTIVE FOR SELECT TO authenticated
  USING (
    public._mod_is_admin()
    OR (
      NOT hidden
      AND (sender_id = auth.uid()
           OR NOT EXISTS (SELECT 1 FROM public.user_blocks b
                          WHERE b.blocker_id = auth.uid() AND b.blocked_id = global_chat_messages.sender_id))
    )
  );

-- ─── 6. Reportes ────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.content_reports (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_id      UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  reported_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  source           TEXT NOT NULL CHECK (source IN ('dm', 'global_chat', 'profile')),
  message_id       UUID,
  message_snapshot TEXT,
  message_sent_at  TIMESTAMPTZ,
  reason           TEXT NOT NULL CHECK (reason IN ('insultos', 'acoso', 'odio', 'sexual', 'spam', 'trampas', 'suplantacion', 'otro')),
  details          TEXT CHECK (details IS NULL OR char_length(details) <= 500),
  status           TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved', 'dismissed')),
  admin_note       TEXT,
  resolved_by      UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  resolved_at      TIMESTAMPTZ,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_content_reports_status ON public.content_reports (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_content_reports_reported ON public.content_reports (reported_user_id);
-- Un mismo usuario no reporta dos veces el mismo mensaje.
CREATE UNIQUE INDEX IF NOT EXISTS uq_content_reports_reporter_msg
  ON public.content_reports (reporter_id, source, message_id) WHERE message_id IS NOT NULL;
ALTER TABLE public.content_reports ENABLE ROW LEVEL SECURITY;
-- Sin políticas: nadie lee/escribe directo. Todo por RPC.
REVOKE ALL ON public.content_reports FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.report_content(
  p_source TEXT, p_reported_user_id UUID, p_message_id UUID, p_reason TEXT, p_details TEXT DEFAULT NULL
)
RETURNS JSON
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid UUID := auth.uid();
  v_target UUID := p_reported_user_id;
  v_snap TEXT;
  v_sent TIMESTAMPTZ;
  v_id UUID;
  v_reporters INT;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'auth'); END IF;
  IF p_source NOT IN ('dm', 'global_chat', 'profile') THEN RETURN json_build_object('ok', false, 'error', 'invalid'); END IF;
  IF p_reason NOT IN ('insultos', 'acoso', 'odio', 'sexual', 'spam', 'trampas', 'suplantacion', 'otro') THEN
    RETURN json_build_object('ok', false, 'error', 'invalid');
  END IF;
  -- Tope anti-spam de reportes
  IF (SELECT count(*) FROM public.content_reports WHERE reporter_id = uid AND created_at > now() - interval '1 day') >= 30 THEN
    RETURN json_build_object('ok', false, 'error', 'rate_limited');
  END IF;

  IF p_message_id IS NOT NULL AND p_source = 'dm' THEN
    -- Sólo podés reportar un DM que te mandaron a vos. El texto lo copia el servidor.
    SELECT m.sender_id, m.content, m.created_at INTO v_target, v_snap, v_sent
    FROM public.direct_messages m
    WHERE m.id = p_message_id AND m.recipient_id = uid;
    IF NOT FOUND THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;
  ELSIF p_message_id IS NOT NULL AND p_source = 'global_chat' THEN
    SELECT m.sender_id, m.content, m.created_at INTO v_target, v_snap, v_sent
    FROM public.global_chat_messages m WHERE m.id = p_message_id;
    IF NOT FOUND THEN RETURN json_build_object('ok', false, 'error', 'not_found'); END IF;
  END IF;

  IF v_target IS NULL OR v_target = uid THEN RETURN json_build_object('ok', false, 'error', 'invalid'); END IF;

  INSERT INTO public.content_reports (reporter_id, reported_user_id, source, message_id, message_snapshot, message_sent_at, reason, details)
  VALUES (uid, v_target, p_source, p_message_id, left(v_snap, 4000), v_sent, p_reason, nullif(left(btrim(coalesce(p_details, '')), 500), ''))
  ON CONFLICT DO NOTHING
  RETURNING id INTO v_id;

  -- Chat global: con 3 reportes distintos el mensaje se oculta solo hasta que un admin lo revise.
  IF p_source = 'global_chat' AND p_message_id IS NOT NULL THEN
    SELECT count(DISTINCT reporter_id) INTO v_reporters FROM public.content_reports
    WHERE source = 'global_chat' AND message_id = p_message_id AND status = 'open';
    IF v_reporters >= 3 THEN
      UPDATE public.global_chat_messages SET hidden = true WHERE id = p_message_id;
    END IF;
  END IF;

  RETURN json_build_object('ok', true, 'id', v_id, 'duplicate', v_id IS NULL);
END$$;
REVOKE ALL ON FUNCTION public.report_content(TEXT, UUID, UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.report_content(TEXT, UUID, UUID, TEXT, TEXT) TO authenticated;

-- ─── 7. Admin ───────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.admin_list_reports(p_status TEXT DEFAULT 'open', p_limit INT DEFAULT 200)
RETURNS TABLE (
  id UUID, created_at TIMESTAMPTZ, source TEXT, reason TEXT, details TEXT, status TEXT, admin_note TEXT,
  message_id UUID, message_snapshot TEXT, message_sent_at TIMESTAMPTZ, message_hidden BOOLEAN, message_exists BOOLEAN,
  reporter_id UUID, reporter_name TEXT, reported_user_id UUID, reported_name TEXT, reported_open_count INT,
  resolved_at TIMESTAMPTZ
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
#variable_conflict use_column
BEGIN
  IF NOT public._mod_is_admin() THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT r.id, r.created_at, r.source, r.reason, r.details, r.status, r.admin_note,
         r.message_id, r.message_snapshot, r.message_sent_at,
         COALESCE(dm.hidden, gc.hidden, false) AS message_hidden,
         (dm.id IS NOT NULL OR gc.id IS NOT NULL) AS message_exists,
         r.reporter_id, rp.display_name, r.reported_user_id, tp.display_name,
         (SELECT count(*)::INT FROM public.content_reports x WHERE x.reported_user_id = r.reported_user_id AND x.status = 'open'),
         r.resolved_at
  FROM public.content_reports r
  LEFT JOIN public.user_profiles rp ON rp.id = r.reporter_id
  LEFT JOIN public.user_profiles tp ON tp.id = r.reported_user_id
  LEFT JOIN public.direct_messages dm ON r.source = 'dm' AND dm.id = r.message_id
  LEFT JOIN public.global_chat_messages gc ON r.source = 'global_chat' AND gc.id = r.message_id
  WHERE p_status IS NULL OR p_status = 'all' OR r.status = p_status
  ORDER BY (r.status = 'open') DESC, r.created_at DESC
  LIMIT GREATEST(1, LEAST(coalesce(p_limit, 200), 500));
END$$;
REVOKE ALL ON FUNCTION public.admin_list_reports(TEXT, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_reports(TEXT, INT) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_resolve_report(p_report_id UUID, p_status TEXT, p_note TEXT DEFAULT NULL)
RETURNS JSON
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public._mod_is_admin() THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE = '42501'; END IF;
  IF p_status NOT IN ('open', 'resolved', 'dismissed') THEN RETURN json_build_object('ok', false, 'error', 'invalid'); END IF;
  UPDATE public.content_reports
     SET status = p_status,
         admin_note = COALESCE(nullif(left(btrim(coalesce(p_note, '')), 500), ''), admin_note),
         resolved_by = CASE WHEN p_status = 'open' THEN NULL ELSE auth.uid() END,
         resolved_at = CASE WHEN p_status = 'open' THEN NULL ELSE now() END
   WHERE id = p_report_id;
  RETURN json_build_object('ok', FOUND);
END$$;
REVOKE ALL ON FUNCTION public.admin_resolve_report(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_resolve_report(UUID, TEXT, TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_hide_message(p_source TEXT, p_message_id UUID, p_hidden BOOLEAN DEFAULT true)
RETURNS JSON
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public._mod_is_admin() THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE = '42501'; END IF;
  IF p_source = 'dm' THEN
    UPDATE public.direct_messages SET hidden = coalesce(p_hidden, true) WHERE id = p_message_id;
  ELSIF p_source = 'global_chat' THEN
    UPDATE public.global_chat_messages SET hidden = coalesce(p_hidden, true) WHERE id = p_message_id;
  ELSE
    RETURN json_build_object('ok', false, 'error', 'invalid');
  END IF;
  RETURN json_build_object('ok', FOUND);
END$$;
REVOKE ALL ON FUNCTION public.admin_hide_message(TEXT, UUID, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_hide_message(TEXT, UUID, BOOLEAN) TO authenticated;

-- ─── 8. Retención: reportes resueltos/descartados se borran al año ──
-- (Lo promete /borrar-cuenta y la Política de privacidad.)
CREATE OR REPLACE FUNCTION public._purge_old_content_reports()
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n INTEGER;
BEGIN
  DELETE FROM public.content_reports
  WHERE created_at < now() - interval '1 year' AND status <> 'open';
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END$$;
REVOKE ALL ON FUNCTION public._purge_old_content_reports() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._purge_old_content_reports() TO service_role;

COMMIT;

-- ─── Opcional: pg_cron (el proyecto ya lo usa para los DMs) ─────────
-- SELECT cron.schedule('purge-old-content-reports', '17 5 * * *', $$SELECT public._purge_old_content_reports()$$);

-- ─── Verificación (correr aparte, con un usuario de prueba) ─────────
-- SELECT public._mod_filter_text('sos un pelotuuudo');           -- {"action":"mask","text":"sos un ****"}
-- SELECT public._mod_filter_text('qué golazo, boludo');          -- {"action":"ok", ...}  (boludo NO se tapa)
-- SELECT public._mod_filter_text('matate');                      -- {"action":"reject", ...}
-- SELECT public._mod_filter_text('computadora disputa');         -- ok (no matchea "puta" dentro de otra palabra)
-- SELECT policyname, permissive FROM pg_policies WHERE tablename IN ('direct_messages','global_chat_messages','user_blocks');

-- ─── ROLLBACK ───────────────────────────────────────────────────────
-- BEGIN;
--   DROP POLICY IF EXISTS "mod_dm_select_visible" ON public.direct_messages;
--   DROP POLICY IF EXISTS "mod_global_select_visible" ON public.global_chat_messages;
--   DROP TRIGGER IF EXISTS trg_mod_dm_before_insert ON public.direct_messages;
--   DROP TRIGGER IF EXISTS trg_mod_dm_before_update ON public.direct_messages;
--   DROP TRIGGER IF EXISTS trg_mod_global_before_insert ON public.global_chat_messages;
--   SELECT cron.unschedule('purge-old-content-reports');  -- si lo programaste
--   DROP FUNCTION IF EXISTS public._purge_old_content_reports();
--   DROP FUNCTION IF EXISTS public.admin_hide_message(TEXT, UUID, BOOLEAN);
--   DROP FUNCTION IF EXISTS public.admin_resolve_report(UUID, TEXT, TEXT);
--   DROP FUNCTION IF EXISTS public.admin_list_reports(TEXT, INT);
--   DROP FUNCTION IF EXISTS public.report_content(TEXT, UUID, UUID, TEXT, TEXT);
--   DROP FUNCTION IF EXISTS public.get_blocked_users();
--   DROP FUNCTION IF EXISTS public.unblock_user(UUID);
--   DROP FUNCTION IF EXISTS public.block_user(UUID);
--   DROP FUNCTION IF EXISTS public._mod_global_before_insert();
--   DROP FUNCTION IF EXISTS public._mod_dm_before_update();
--   DROP FUNCTION IF EXISTS public._mod_dm_before_insert();
--   DROP FUNCTION IF EXISTS public._mod_filter_text(TEXT);
--   DROP FUNCTION IF EXISTS public._mod_word_regex(TEXT);
--   DROP FUNCTION IF EXISTS public._mod_blocked_between(UUID, UUID);
--   -- Ojo: borra los reportes y bloqueos guardados.
--   DROP TABLE IF EXISTS public.content_reports;
--   DROP TABLE IF EXISTS public.user_blocks;
--   DROP FUNCTION IF EXISTS public._mod_is_admin();
--   ALTER TABLE public.direct_messages DROP COLUMN IF EXISTS hidden;
--   ALTER TABLE public.global_chat_messages DROP COLUMN IF EXISTS hidden;
-- COMMIT;
