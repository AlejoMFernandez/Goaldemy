-- ════════════════════════════════════════════════════════════
--  S1-06 · get_user_rank (posición global de UN usuario)
-- ════════════════════════════════════════════════════════════
--  El cliente (services/xp.js getUserRank, Landing y Perfil) la llama, pero
--  nunca se había aplicado en producción: caía al fallback que baja el top
--  100 entero para buscar una fila. Mismo criterio que get_leaderboard
--  (sólo XP verificada, ver s1-05). Expone lo mismo que ya es público en el
--  ranking (puesto y XP total). Requiere s1-01 (xp_events.verified).
-- ════════════════════════════════════════════════════════════
BEGIN;

CREATE OR REPLACE FUNCTION public.get_user_rank(p_user_id uuid DEFAULT NULL)
RETURNS TABLE (rank bigint, xp_total bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_user_id uuid := COALESCE(p_user_id, auth.uid());
BEGIN
  IF v_user_id IS NULL THEN RETURN; END IF;
  RETURN QUERY
  WITH totals AS (
    SELECT e.user_id, SUM(e.amount)::bigint AS xp_total
    FROM public.xp_events e
    WHERE e.verified
    GROUP BY e.user_id
  ),
  ranked AS (
    SELECT t.user_id, t.xp_total, dense_rank() OVER (ORDER BY t.xp_total DESC) AS rnk
    FROM totals t
  )
  SELECT r.rnk, r.xp_total FROM ranked r WHERE r.user_id = v_user_id;
END$$;

REVOKE ALL ON FUNCTION public.get_user_rank(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_user_rank(uuid) TO authenticated;

COMMIT;
