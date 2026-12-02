-- ════════════════════════════════════════════════════════════
--  AVISO DE VENCIMIENTO DEL PASE (pago único de Mercado Pago)
-- ════════════════════════════════════════════════════════════
--  El pase pagado una vez (provider_subscription_id 'pass:<id>') no se renueva
--  solo. 3 días antes de que termine mandamos un email con el link para volver
--  a pagarlo. Lo envía send-streak-reminders (mismo cron diario), así no hace
--  falta otro cron ni otra función.
--  Idempotente.
-- ════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.pass_expiry_reminder_log (
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  period_end TIMESTAMPTZ NOT NULL,
  sent_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, period_end)
);
ALTER TABLE public.pass_expiry_reminder_log ENABLE ROW LEVEL SECURITY;
-- Sin políticas: sólo service_role.

-- Pases activos que vencen en las próximas 72 h y que todavía no se avisaron
-- para ESE vencimiento (si vuelve a pagar, el period_end cambia y se avisa de nuevo).
CREATE OR REPLACE FUNCTION public.get_pass_expiry_targets()
RETURNS TABLE (user_id UUID, email TEXT, display_name TEXT, plan_slug TEXT, plan_name TEXT, period_end TIMESTAMPTZ)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT s.user_id, u.email::text, p.display_name, s.plan_slug, pl.name, s.current_period_end
  FROM public.subscriptions s
  JOIN auth.users u ON u.id = s.user_id
  LEFT JOIN public.user_profiles p ON p.id = s.user_id
  LEFT JOIN public.plans pl ON pl.slug = s.plan_slug
  WHERE s.status = 'active'
    AND s.provider_subscription_id LIKE 'pass:%'
    AND s.current_period_end > now()
    AND s.current_period_end <= now() + interval '72 hours'
    AND u.email IS NOT NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.pass_expiry_reminder_log l
      WHERE l.user_id = s.user_id AND l.period_end = s.current_period_end
    );
$$;

REVOKE ALL ON FUNCTION public.get_pass_expiry_targets() FROM PUBLIC, authenticated, anon;
GRANT EXECUTE ON FUNCTION public.get_pass_expiry_targets() TO service_role;
