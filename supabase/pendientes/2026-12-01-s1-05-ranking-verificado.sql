-- ════════════════════════════════════════════════════════════
--  S1-05 · Rankings sólo con XP verificada + reclamo de Reto apagado
-- ════════════════════════════════════════════════════════════
--  Requiere 2026-12-01-s1-01 (columna xp_events.verified).
--
--  1. get_leaderboard / get_friends_leaderboard / get_fanbase_leaderboard
--     suman sólo xp_events.verified = true para el puesto. Así la XP de
--     "bienvenida" (aciertos o grado declarados por el cliente: invitado,
--     reto, carrera) no sirve para trepar en los rankings. El NIVEL que se
--     muestra sigue saliendo de toda la XP (igual que el perfil).
--  2. claim_reto_reward: el cliente ya no la llama (el funnel /reto pasó a
--     claim_guest_game_reward). Se le saca EXECUTE a authenticated para que
--     no quede como canilla de XP/Fichas con aciertos inventados.
--
--  Reversión: volver a correr las definiciones de backup_20261201 / el SQL
--  anterior, y GRANT EXECUTE ON FUNCTION public.claim_reto_reward(int,int,text) TO authenticated;
-- ════════════════════════════════════════════════════════════
BEGIN;

CREATE OR REPLACE FUNCTION public.get_leaderboard(p_period text DEFAULT 'all_time'::text, p_game_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS TABLE(user_id uuid, username text, email text, display_name text, avatar_url text, xp_total bigint, user_level integer, rank bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
    p_limit := least(greatest(coalesce(p_limit, 50), 1), 200);
    p_offset := greatest(coalesce(p_offset, 0), 0);
    return query
    with gfilter as (
        select id, slug from public.games where id = p_game_id
    ),
    filtered as (
        select e.user_id, e.amount, e.created_at
        from public.xp_events e
        left join gfilter gf on true
        where e.verified
            and (
                p_game_id is null
                or e.game_id = p_game_id
                or (e.game_id is null and gf.slug is not null and (e.meta->>'game') = gf.slug)
            )
            and (
                case
                    when lower(p_period) in ('weekly','week') then e.created_at >= date_trunc('week', now())
                    when lower(p_period) in ('monthly','month') then e.created_at >= date_trunc('month', now())
                    else true
                end
            )
    ),
    totals as (
        select f.user_id, sum(f.amount)::bigint as xp_total
        from filtered f
        group by f.user_id
    ),
    all_time_totals as (
        select e.user_id, sum(e.amount)::bigint as xp_global
        from public.xp_events e
        group by e.user_id
    )
    select
        t.user_id,
        null::text as username,
        null::text as email,
        (coalesce(nullif(btrim(p.display_name), ''), 'Jugador'))::text as display_name,
        (p.avatar_url)::text as avatar_url,
        t.xp_total,
        (
          select lt.level from public.level_thresholds lt
          where lt.xp_required <= coalesce(a.xp_global, 0)
          order by lt.level desc
          limit 1
        )::int as user_level,
        dense_rank() over (order by t.xp_total desc) as rank
    from totals t
    left join public.user_profiles p on p.id = t.user_id
    left join all_time_totals a on a.user_id = t.user_id
    order by t.xp_total desc, t.user_id
    limit p_limit offset p_offset;
end$function$;

CREATE OR REPLACE FUNCTION public.get_friends_leaderboard(p_period text DEFAULT 'weekly'::text, p_game_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(user_id uuid, display_name text, avatar_url text, xp_total bigint, user_level integer, rank bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  uid uuid := auth.uid();
BEGIN
  IF uid IS NULL THEN
    RETURN;
  END IF;

  RETURN QUERY
  WITH people AS (
    SELECT uid AS id
    UNION
    SELECT CASE WHEN c.user_a = uid THEN c.user_b ELSE c.user_a END
    FROM public.connections c
    WHERE c.status = 'accepted' AND (c.user_a = uid OR c.user_b = uid)
  ),
  gfilter AS (
    SELECT g.id, g.slug FROM public.games g WHERE g.id = p_game_id
  ),
  period_xp AS (
    SELECT e.user_id, SUM(e.amount)::bigint AS xp
    FROM public.xp_events e
    LEFT JOIN gfilter gf ON true
    WHERE e.user_id IN (SELECT id FROM people)
      AND e.verified
      AND (
        p_game_id IS NULL
        OR e.game_id = p_game_id
        OR (e.game_id IS NULL AND gf.slug IS NOT NULL AND (e.meta->>'game') = gf.slug)
      )
      AND (
        CASE
          WHEN lower(p_period) IN ('weekly','week')   THEN e.created_at >= date_trunc('week', now())
          WHEN lower(p_period) IN ('monthly','month') THEN e.created_at >= date_trunc('month', now())
          ELSE true
        END
      )
    GROUP BY e.user_id
  ),
  global_xp AS (
    SELECT e.user_id, SUM(e.amount)::bigint AS xp
    FROM public.xp_events e
    WHERE e.user_id IN (SELECT id FROM people)
    GROUP BY e.user_id
  )
  SELECT
    p.id,
    up.display_name::text,
    up.avatar_url::text,
    COALESCE(px.xp, 0)::bigint,
    (
      SELECT lt.level FROM public.level_thresholds lt
      WHERE lt.xp_required <= COALESCE(gx.xp, 0)
      ORDER BY lt.level DESC LIMIT 1
    )::int,
    dense_rank() OVER (ORDER BY COALESCE(px.xp, 0) DESC)
  FROM people p
  LEFT JOIN public.user_profiles up ON up.id = p.id
  LEFT JOIN period_xp px ON px.user_id = p.id
  LEFT JOIN global_xp gx ON gx.user_id = p.id
  ORDER BY COALESCE(px.xp, 0) DESC, p.id
  LIMIT 200;
END$function$;

CREATE OR REPLACE FUNCTION public.get_fanbase_leaderboard(p_period text DEFAULT 'weekly'::text)
 RETURNS TABLE(team text, member_count bigint, active_count bigint, total_xp bigint)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH period_xp AS (
    SELECT e.user_id, sum(e.amount)::bigint AS xp
    FROM public.xp_events e
    WHERE e.verified
      AND CASE
      WHEN lower(p_period) IN ('weekly','week') THEN e.created_at >= date_trunc('week', now())
      WHEN lower(p_period) IN ('monthly','month') THEN e.created_at >= date_trunc('month', now())
      ELSE true
    END
    GROUP BY e.user_id
  )
  SELECT
    p.favorite_team AS team,
    count(*)::bigint AS member_count,
    count(px.user_id)::bigint AS active_count,
    coalesce(sum(px.xp), 0)::bigint AS total_xp
  FROM public.user_profiles p
  LEFT JOIN period_xp px ON px.user_id = p.id
  WHERE p.favorite_team IS NOT NULL AND btrim(p.favorite_team) <> ''
  GROUP BY p.favorite_team
  ORDER BY total_xp DESC, member_count DESC, team ASC
  LIMIT 50;
$function$;

-- Índice para que el filtro por verified + fecha no recorra toda la tabla.
CREATE INDEX IF NOT EXISTS xp_events_verified_created_idx
  ON public.xp_events (created_at, user_id) WHERE verified;

REVOKE EXECUTE ON FUNCTION public.claim_reto_reward(integer, integer, text) FROM PUBLIC, anon, authenticated;

COMMIT;
