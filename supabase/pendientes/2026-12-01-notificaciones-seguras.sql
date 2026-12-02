-- ════════════════════════════════════════════════════════════════════
--  2026-12-01 — S1 · NOTIFICACIONES SÓLO POR RPC (cierra el INSERT abierto)
-- ════════════════════════════════════════════════════════════════════
--  PROBLEMA (auditoría 12/2026, sección b):
--   notifications tiene "INSERT TO public WITH CHECK (auth.uid() IS NOT NULL)":
--   cualquier logueado le crea notificaciones a cualquiera, con from_user y
--   type falsos ("X aceptó tu pedido de amistad", "X te retó"…) → spam y
--   phishing interno.
--
--  QUIÉN INSERTA HOY (revisado todo src/ y supabase/):
--   · src/services/connections.js (cliente):
--       sendRequest     → connection_request  (a user_b, de mí)
--       acceptRequest   → friend_accepted     (a user_a, de user_b = yo)
--                         friend_added        (a mí,     de user_a)
--       disconnectWith  → friend_removed ×2   (a cada uno, de el otro)
--   · send_duel_challenge (SECURITY DEFINER, servidor) → duel_challenge.
--     No pasa por RLS: no cambia.
--
--  QUÉ HACE:
--   0. Backup de políticas y permisos de notifications en backup_20261201.
--   1. RPC SECURITY DEFINER que validan la relación con la tabla connections:
--        notify_connection_request(p_connection_id)  → la solicitud existe,
--            está 'pending' y la mandaste vos (user_a = auth.uid()); no avisa
--            si el destinatario te bloqueó. Una sola vez por solicitud.
--        notify_friend_accepted(p_connection_id)     → existe, 'accepted' y vos
--            sos el que aceptó (user_b = auth.uid()). Una sola vez.
--        remove_connection(p_connection_id)           → vos sos parte; borra la
--            conexión y deja el historial friend_removed a los dos (atómico).
--      Todas con tope: 30 notificaciones por minuto por usuario.
--   2. Se borran TODAS las políticas INSERT de notifications (cualquier nombre)
--      y se revoca INSERT a anon/authenticated. SELECT/UPDATE propios siguen.
--
--  CLIENTE: la rama seguridad/s1-web llama a estas RPC y, si todavía no
--  existen (SQL sin aplicar), cae al insert directo de antes. Un front viejo
--  con el SQL aplicado sólo pierde el aviso (los inserts eran best-effort).
--
--  RIESGO: Bajo. ROLLBACK: bloque comentado al final.
-- ════════════════════════════════════════════════════════════════════

BEGIN;

-- ─── 0. Backup ──────────────────────────────────────────────────────
CREATE SCHEMA IF NOT EXISTS backup_20261201;
REVOKE ALL ON SCHEMA backup_20261201 FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS backup_20261201.s1_notifications_policies AS
  SELECT * FROM pg_policies WHERE schemaname = 'public' AND tablename = 'notifications';
CREATE TABLE IF NOT EXISTS backup_20261201.s1_notifications_grants AS
  SELECT * FROM information_schema.role_table_grants
   WHERE table_schema = 'public' AND table_name = 'notifications'
     AND grantee IN ('anon', 'authenticated', 'PUBLIC');
ALTER TABLE backup_20261201.s1_notifications_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE backup_20261201.s1_notifications_grants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON backup_20261201.s1_notifications_policies FROM PUBLIC, anon, authenticated;
REVOKE ALL ON backup_20261201.s1_notifications_grants FROM PUBLIC, anon, authenticated;

CREATE INDEX IF NOT EXISTS idx_notifications_actor_recent
  ON public.notifications ((payload->>'actor_id'), created_at DESC);

-- ─── 1. Helpers internos ────────────────────────────────────────────
-- ¿Superaste el tope de avisos por minuto? (cuenta los creados por estas RPC)
CREATE OR REPLACE FUNCTION public._notif_rate_ok(p_actor uuid, p_extra int DEFAULT 1)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT (SELECT count(*) FROM public.notifications
           WHERE payload->>'actor_id' = p_actor::text
             AND created_at > now() - interval '1 minute') + p_extra <= 30;
$$;
REVOKE ALL ON FUNCTION public._notif_rate_ok(uuid, int) FROM PUBLIC, anon, authenticated;

-- ¿p_blocker bloqueó a p_blocked? (false si la tabla de moderación no existe)
CREATE OR REPLACE FUNCTION public._notif_blocked(p_blocker uuid, p_blocked uuid)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE b boolean := false;
BEGIN
  IF to_regclass('public.user_blocks') IS NULL THEN RETURN false; END IF;
  EXECUTE 'SELECT EXISTS (SELECT 1 FROM public.user_blocks WHERE blocker_id = $1 AND blocked_id = $2)'
     INTO b USING p_blocker, p_blocked;
  RETURN coalesce(b, false);
END$$;
REVOKE ALL ON FUNCTION public._notif_blocked(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- ─── 2. RPC para el cliente ─────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.notify_connection_request(p_connection_id uuid)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid uuid := auth.uid();
  c record;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_authenticated'); END IF;
  SELECT id, user_a, user_b, status INTO c FROM public.connections WHERE id = p_connection_id;
  IF NOT FOUND OR c.user_a <> uid OR c.status <> 'pending' THEN
    RETURN json_build_object('ok', false, 'error', 'invalid_connection');
  END IF;
  IF public._notif_blocked(c.user_b, uid) THEN
    RETURN json_build_object('ok', true, 'skipped', 'blocked');
  END IF;
  IF EXISTS (SELECT 1 FROM public.notifications
              WHERE type = 'connection_request' AND to_user = c.user_b
                AND payload->>'connection_id' = c.id::text) THEN
    RETURN json_build_object('ok', true, 'skipped', 'duplicate');
  END IF;
  IF NOT public._notif_rate_ok(uid) THEN
    RETURN json_build_object('ok', false, 'error', 'rate_limited');
  END IF;
  INSERT INTO public.notifications (type, to_user, from_user, payload)
  VALUES ('connection_request', c.user_b, uid,
          jsonb_build_object('connection_id', c.id, 'actor_id', uid));
  RETURN json_build_object('ok', true);
END$$;

CREATE OR REPLACE FUNCTION public.notify_friend_accepted(p_connection_id uuid)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid uuid := auth.uid();
  c record;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_authenticated'); END IF;
  SELECT id, user_a, user_b, status INTO c FROM public.connections WHERE id = p_connection_id;
  IF NOT FOUND OR c.user_b <> uid OR c.status <> 'accepted' THEN
    RETURN json_build_object('ok', false, 'error', 'invalid_connection');
  END IF;
  IF EXISTS (SELECT 1 FROM public.notifications
              WHERE type = 'friend_accepted' AND to_user = c.user_a
                AND payload->>'connection_id' = c.id::text) THEN
    RETURN json_build_object('ok', true, 'skipped', 'duplicate');
  END IF;
  IF NOT public._notif_rate_ok(uid, 2) THEN
    RETURN json_build_object('ok', false, 'error', 'rate_limited');
  END IF;
  -- Al que pidió: "X aceptó tu pedido". Al que aceptó: historial "agregaste a X".
  INSERT INTO public.notifications (type, to_user, from_user, payload) VALUES
    ('friend_accepted', c.user_a, c.user_b, jsonb_build_object('connection_id', c.id, 'actor_id', uid)),
    ('friend_added',    c.user_b, c.user_a, jsonb_build_object('connection_id', c.id, 'actor_id', uid));
  RETURN json_build_object('ok', true);
END$$;

CREATE OR REPLACE FUNCTION public.remove_connection(p_connection_id uuid)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  uid uuid := auth.uid();
  c record;
BEGIN
  IF uid IS NULL THEN RETURN json_build_object('ok', false, 'error', 'not_authenticated'); END IF;
  DELETE FROM public.connections
   WHERE id = p_connection_id AND (user_a = uid OR user_b = uid)
  RETURNING id, user_a, user_b, status INTO c;
  IF NOT FOUND THEN RETURN json_build_object('ok', true, 'skipped', 'not_found'); END IF;
  -- El borrado vale igual aunque se pase el tope; sólo se omite el historial.
  IF public._notif_rate_ok(uid, 2) THEN
    INSERT INTO public.notifications (type, to_user, from_user, payload) VALUES
      ('friend_removed', c.user_a, c.user_b, jsonb_build_object('connection_id', c.id, 'initiator_id', uid, 'actor_id', uid)),
      ('friend_removed', c.user_b, c.user_a, jsonb_build_object('connection_id', c.id, 'initiator_id', uid, 'actor_id', uid));
  END IF;
  RETURN json_build_object('ok', true);
END$$;

REVOKE ALL ON FUNCTION public.notify_connection_request(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.notify_friend_accepted(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.remove_connection(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.notify_connection_request(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.notify_friend_accepted(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.remove_connection(uuid) TO authenticated;

-- ─── 3. Cerrar el INSERT directo ────────────────────────────────────
DO $$
DECLARE pol record;
BEGIN
  FOR pol IN SELECT policyname FROM pg_policies
              WHERE schemaname = 'public' AND tablename = 'notifications' AND cmd IN ('INSERT', 'ALL') LOOP
    EXECUTE format('DROP POLICY %I ON public.notifications', pol.policyname);
  END LOOP;
END $$;
REVOKE INSERT, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.notifications FROM anon, authenticated;
REVOKE ALL ON public.notifications FROM anon;

-- Si había una política ALL (no la hay en prod, pero por las dudas) se
-- reponen las de lectura y "marcar leída" propias.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='notifications' AND cmd='SELECT') THEN
    CREATE POLICY "Read own notifications" ON public.notifications
      FOR SELECT TO authenticated USING (to_user = auth.uid());
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='notifications' AND cmd='UPDATE') THEN
    CREATE POLICY "Mark own read" ON public.notifications
      FOR UPDATE TO authenticated USING (to_user = auth.uid()) WITH CHECK (to_user = auth.uid());
  END IF;
END $$;
GRANT SELECT, UPDATE ON public.notifications TO authenticated;

COMMIT;

-- ─── Verificación ───────────────────────────────────────────────────
--   SELECT policyname, cmd, roles, with_check FROM pg_policies WHERE tablename = 'notifications';
--   -- ninguna INSERT. Como usuario logueado:
--   --   insert into notifications(type,to_user,from_user) values ('x', '<otro>', '<otro>')  → permission denied

-- ─── ROLLBACK ───────────────────────────────────────────────────────
-- BEGIN;
--   GRANT INSERT ON public.notifications TO authenticated;
--   CREATE POLICY "Insert to own/others" ON public.notifications
--     FOR INSERT TO authenticated WITH CHECK (to_user = auth.uid() OR from_user = auth.uid());
--   -- (la de prod era más abierta, ver backup_20261201.s1_notifications_policies)
--   -- Las RPC pueden quedar: el cliente las usa si existen.
-- COMMIT;
