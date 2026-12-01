// Envía el email "tu racha se corta hoy" a los usuarios que jugaron ayer y
// todavía no jugaron hoy. Pensada para dispararse una vez por día vía pg_cron
// (ver el bloque comentado al final de supabase/streak-reminder.sql).
//
// Secrets necesarios (Project Settings > Edge Functions > Secrets):
//   RESEND_API_KEY      - cuenta en resend.com con un dominio verificado
//   STREAK_EMAIL_FROM    - ej: "Fulvo <hola@tudominio.com>" (debe matchear el dominio de Resend)
//   FRONTEND_URL          - ej: https://fulvo.com.ar (para el botón "Jugar ahora")
//   CRON_SECRET           - string cualquiera; el mismo valor va en el header del cron
//   FCM_SERVICE_ACCOUNT   - (opcional) JSON de la cuenta de servicio de Firebase: además
//                           del email, manda push "racha en peligro" a los que tienen la
//                           app con avisos activados (SQL 2026-11-28-push-notificaciones.sql).
// SUPABASE_URL y SUPABASE_SERVICE_ROLE_KEY ya vienen inyectados automáticamente.
import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { sendStreakRiskPushes } from '../_shared/fcm.ts'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-goaldemy-cron-secret',
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    const cronSecret = Deno.env.get('CRON_SECRET')
    if (cronSecret && req.headers.get('x-goaldemy-cron-secret') !== cronSecret) {
      return new Response(JSON.stringify({ error: 'No autorizado' }), {
        status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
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

    return new Response(JSON.stringify({ ok: true, total: (targets || []).length, sent, failed, push }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  } catch (e) {
    console.error('send-streak-reminders error:', e)
    return new Response(JSON.stringify({ error: e.message || 'Error interno' }), {
      status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
})

async function sendReminderEmail({ resendKey, from, frontendUrl, to, name, streak }: {
  resendKey: string; from: string; frontendUrl: string; to: string; name: string | null; streak: number
}): Promise<boolean> {
  const firstName = (name || 'crack').split(' ')[0]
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
