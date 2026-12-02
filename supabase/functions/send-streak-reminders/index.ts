// Envía el email "tu racha se corta hoy" a los usuarios que jugaron ayer y
// todavía no jugaron hoy. Pensada para dispararse una vez por día vía pg_cron
// (ver el bloque comentado al final de supabase/streak-reminder.sql).
//
// Secrets necesarios (Project Settings > Edge Functions > Secrets):
//   RESEND_API_KEY      - cuenta en resend.com con un dominio verificado
//   STREAK_EMAIL_FROM    - ej: "Fulvo <hola@tudominio.com>" (debe matchear el dominio de Resend)
//   FRONTEND_URL          - ej: https://fulvo.com.ar (para el botón "Jugar ahora")
//   CRON_SECRET           - OBLIGATORIO (S2): el mismo valor va en el header
//                           x-goaldemy-cron-secret. Sin él la función responde 500.
//   FCM_SERVICE_ACCOUNT   - (opcional) JSON de la cuenta de servicio de Firebase: además
//                           del email, manda push "racha en peligro" a los que tienen la
//                           app con avisos activados (SQL 2026-11-28-push-notificaciones.sql).
// SUPABASE_URL y SUPABASE_SERVICE_ROLE_KEY ya vienen inyectados automáticamente.
import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { sendStreakRiskPushes } from '../_shared/fcm.ts'
import { verifySharedSecret } from '../_shared/signatures.ts'

// La llama sólo el cron (servidor a servidor): sin CORS abierto.
const corsHeaders: Record<string, string> = {}

const escapeHtml = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!))

serve(async (req) => {
  if (req.method !== 'POST' && req.method !== 'GET') {
    return new Response(JSON.stringify({ error: 'Método no permitido' }), { status: 405, headers: { 'Content-Type': 'application/json' } })
  }

  try {
    // CRON_SECRET obligatorio: sin secreto configurado → 500, nunca abierta.
    const auth = verifySharedSecret(req.headers.get('x-goaldemy-cron-secret'), Deno.env.get('CRON_SECRET'))
    if (!auth.ok) {
      const misconfigured = auth.reason === 'secret_not_configured'
      if (misconfigured) console.error('CRON_SECRET no configurado: send-streak-reminders rechaza todo')
      return new Response(JSON.stringify({ error: misconfigured ? 'CRON_SECRET no configurado' : 'No autorizado' }), {
        status: misconfigured ? 500 : 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    )

    // Push primero (independiente del email; si falta FCM o el SQL, se saltea solo).
    const push = await sendStreakRiskPushes(supabase)

    const resendKey = Deno.env.get('RESEND_API_KEY')
    if (!resendKey) throw new Error('RESEND_API_KEY no configurado')
    const from = Deno.env.get('STREAK_EMAIL_FROM') || 'Fulvo <onboarding@resend.dev>'
    const frontendUrl = Deno.env.get('FRONTEND_URL') || 'https://fulvo.com.ar'

    const { data: targets, error } = await supabase.rpc('get_streak_reminder_targets')
    if (error) throw error

    let sent = 0
    let failed = 0
    const today = new Date().toISOString().slice(0, 10)

    for (const t of targets || []) {
      const ok = await sendReminderEmail({ resendKey, from, frontendUrl, to: t.email, name: t.display_name, streak: t.daily_streak })
      if (ok) {
        sent++
        await supabase.from('streak_reminder_log').insert({ user_id: t.user_id, day_key: today })
      } else {
        failed++
      }
    }

    // Aviso de vencimiento del pase de pago único (SQL 2026-12-02-aviso-vencimiento-pase.sql).
    // Si el SQL no está aplicado todavía, se saltea sin romper el aviso de racha.
    const pass = { total: 0, sent: 0, failed: 0, skipped: false }
    const { data: passTargets, error: passErr } = await supabase.rpc('get_pass_expiry_targets')
    if (passErr) {
      pass.skipped = true
      console.warn('get_pass_expiry_targets no disponible:', passErr.message)
    } else {
      pass.total = (passTargets || []).length
      for (const t of passTargets || []) {
        const ok = await sendPassExpiryEmail({ resendKey, from, frontendUrl, to: t.email, name: t.display_name, planName: t.plan_name || t.plan_slug, periodEnd: t.period_end })
        if (ok) {
          pass.sent++
          await supabase.from('pass_expiry_reminder_log').insert({ user_id: t.user_id, period_end: t.period_end })
        } else {
          pass.failed++
        }
      }
    }

    return new Response(JSON.stringify({ ok: true, total: (targets || []).length, sent, failed, push, pass }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  } catch (e) {
    console.error('send-streak-reminders error:', e)
    return new Response(JSON.stringify({ error: 'Error interno' }), {
      status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
})

async function sendReminderEmail({ resendKey, from, frontendUrl, to, name, streak }: {
  resendKey: string; from: string; frontendUrl: string; to: string; name: string | null; streak: number
}): Promise<boolean> {
  const firstName = escapeHtml((name || 'crack').split(' ')[0])
  const subject = `🔥 Tu racha de ${streak} días se corta hoy`
  const html = `
    <div style="font-family: -apple-system, Segoe UI, Roboto, sans-serif; max-width: 480px; margin: 0 auto; background:#0f172a; color:#e2e8f0; border-radius:16px; overflow:hidden;">
      <div style="padding: 28px 28px 8px;">
        <p style="font-size:13px; letter-spacing:0.06em; text-transform:uppercase; color:#fbbf24; font-weight:700; margin:0 0 12px;">FULVO ⚽</p>
        <h1 style="font-size:22px; margin:0 0 12px; color:#fff;">¡Che ${firstName}, no dejes que se corte!</h1>
        <p style="font-size:15px; line-height:1.6; color:#cbd5e1; margin:0 0 20px;">
          Llevás <strong style="color:#fbbf24;">${streak} días seguidos</strong> jugando en Fulvo.
          Si hoy no jugás al menos un desafío, mañana arrancás de cero.
        </p>
        <a href="${frontendUrl}/play/points" style="display:inline-block; background:linear-gradient(90deg,#f59e0b,#d97706); color:#0f172a; font-weight:800; text-decoration:none; padding:12px 24px; border-radius:12px; font-size:14px;">
          Jugar ahora y mantener la racha
        </a>
        <p style="font-size:12px; color:#64748b; margin:28px 0 0;">
          Recibiste este email porque tenés una racha activa en Fulvo.
        </p>
      </div>
    </div>
  `.trim()

  const res = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Authorization': `Bearer ${resendKey}`,
    },
    body: JSON.stringify({ from, to, subject, html }),
  })
  if (!res.ok) {
    console.error('resend error:', await res.text())
    return false
  }
  return true
}

async function sendPassExpiryEmail({ resendKey, from, frontendUrl, to, name, planName, periodEnd }: {
  resendKey: string; from: string; frontendUrl: string; to: string; name: string | null; planName: string; periodEnd: string
}): Promise<boolean> {
  const firstName = escapeHtml((name || 'crack').split(' ')[0])
  const plan = escapeHtml(String(planName || 'tu pase'))
  const end = new Date(periodEnd)
  const days = Math.max(1, Math.ceil((end.getTime() - Date.now()) / 86_400_000))
  const fecha = end.toLocaleDateString('es-AR', { day: 'numeric', month: 'long', timeZone: 'America/Argentina/Buenos_Aires' })
  const cuando = days <= 1 ? 'mañana' : `en ${days} días`
  const subject = `⏳ Tu pase ${plan} termina ${cuando}`
  const html = `
    <div style="font-family: -apple-system, Segoe UI, Roboto, sans-serif; max-width: 480px; margin: 0 auto; background:#0f172a; color:#e2e8f0; border-radius:16px; overflow:hidden;">
      <div style="padding: 28px 28px 8px;">
        <p style="font-size:13px; letter-spacing:0.06em; text-transform:uppercase; color:#34d399; font-weight:700; margin:0 0 12px;">FULVO ⚽</p>
        <h1 style="font-size:22px; margin:0 0 12px; color:#fff;">${firstName}, tu pase termina ${cuando}</h1>
        <p style="font-size:15px; line-height:1.6; color:#cbd5e1; margin:0 0 20px;">
          Tu <strong style="color:#34d399;">${plan}</strong> está activo hasta el <strong>${escapeHtml(fecha)}</strong>.
          Como lo pagaste una vez, no se renueva solo: si querés seguir con los beneficios, renovalo antes de esa fecha y se suma al tiempo que te queda.
        </p>
        <a href="${frontendUrl}/pricing" style="display:inline-block; background:linear-gradient(90deg,#10b981,#059669); color:#0f172a; font-weight:800; text-decoration:none; padding:12px 24px; border-radius:12px; font-size:14px;">
          Renovar mi pase
        </a>
        <p style="font-size:12px; color:#64748b; margin:28px 0 0;">
          Si no renovás, tu cuenta vuelve al plan gratis y tu nivel y tus logros quedan como están.
        </p>
      </div>
    </div>
  `.trim()

  const res = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'Authorization': `Bearer ${resendKey}` },
    body: JSON.stringify({ from, to, subject, html }),
  })
  if (!res.ok) {
    console.error('resend error (pase):', await res.text())
    return false
  }
  return true
}
