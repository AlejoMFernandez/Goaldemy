// Envía notificaciones push (FCM HTTP v1) a los celus registrados en device_tokens.
// La disparan crons (pg_cron + pg_net) o otras funciones del servidor. NUNCA el cliente.
//
// Body (JSON):
//   { "kind": "chest_ready" }      → sobre del día listo (activos 7 días que hoy no lo abrieron)
//   { "kind": "ranking_passed" }   → te pasaron en el ranking semanal
//   { "kind": "streak_risk" }      → racha en peligro (también lo hace send-streak-reminders)
//   { "kind": "<tipo>", "user_ids": ["uuid", …], "title": "…", "body": "…", "route": "/…" }
//                                  → envío puntual (hooks futuros). Respeta switches y log del día.
//   "dry_run": true                → calcula a quién le llegaría, sin mandar nada.
//
// Secrets (Project Settings > Edge Functions > Secrets):
//   FCM_SERVICE_ACCOUNT  - JSON de la cuenta de servicio de Firebase (ver _shared/fcm.ts)
//   CRON_SECRET          - obligatorio; mismo valor en el header x-goaldemy-cron-secret
// SUPABASE_URL y SUPABASE_SERVICE_ROLE_KEY vienen inyectados.
// SQL: supabase/pendientes/2026-11-28-push-notificaciones.sql
import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { fcmFromEnv, sendMany, streakMessage, firstName, type PushMessage } from '../_shared/fcm.ts'
import { verifySharedSecret } from '../_shared/signatures.ts'

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })

const KINDS = ['streak_risk', 'chest_ready', 'ranking_passed'] as const
type Kind = typeof KINDS[number] | string

serve(async (req) => {
  if (req.method !== 'POST') return json(405, { error: 'Método no permitido' })

  // CRON_SECRET obligatorio: sin secreto configurado → 500, nunca abierta.
  const auth = verifySharedSecret(req.headers.get('x-goaldemy-cron-secret'), Deno.env.get('CRON_SECRET'))
  if (!auth.ok) return auth.reason === 'secret_not_configured'
    ? json(500, { error: 'CRON_SECRET no configurado' })
    : json(401, { error: 'No autorizado' })

  let payload: Record<string, unknown> = {}
  try { payload = await req.json() } catch { /* body vacío */ }
  const kind = String(payload.kind || '') as Kind
  if (!kind || !/^[a-z_]{3,40}$/.test(kind)) return json(400, { error: 'kind inválido' })
  const dryRun = payload.dry_run === true

  const supabase = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!)

  try {
    // 1) A quién y con qué texto
    const msgs = new Map<string, PushMessage>() // user_id → mensaje
    if (Array.isArray(payload.user_ids)) {
      const title = String(payload.title || '').slice(0, 80)
      const body = String(payload.body || '').slice(0, 180)
      const route = String(payload.route || '/')
      if (!title || !body) return json(400, { error: 'title y body son obligatorios en un envío puntual' })
      for (const id of (payload.user_ids as unknown[]).slice(0, 1000)) {
        msgs.set(String(id), { title, body, data: { kind, route: route.startsWith('/') ? route : '/' } })
      }
    } else if (kind === 'streak_risk') {
      const { data, error } = await supabase.rpc('get_streak_risk_push_targets')
      if (error) throw error
      for (const t of data || []) msgs.set(t.user_id, streakMessage(t.display_name, t.daily_streak))
    } else if (kind === 'chest_ready') {
      const { data, error } = await supabase.rpc('get_chest_ready_push_targets')
      if (error) throw error
      for (const t of data || []) {
        msgs.set(t.user_id, {
          title: `📦 ${firstName(t.display_name)}, tu sobre del día está listo`,
          body: 'Abrilo antes de que termine el día: puede traer una pieza nueva.',
          data: { kind, route: '/' },
        })
      }
    } else if (kind === 'ranking_passed') {
      const { data, error } = await supabase.rpc('get_ranking_passed_push_targets')
      if (error) throw error
      for (const t of data || []) {
        msgs.set(t.user_id, {
          title: '⚡ Te pasaron en el ranking',
          body: `Bajaste al puesto ${t.new_rank} de la semana. Jugá una y recuperalo.`,
          data: { kind, route: '/leaderboards' },
        })
      }
    } else {
      return json(400, { error: `kind desconocido: ${kind}` })
    }

    const userIds = [...msgs.keys()]
    if (!userIds.length) return json(200, { ok: true, kind, users: 0, sent: 0 })

    // 2) Tokens (respeta switches de push_preferences y lo ya enviado hoy)
    const { data: tokens, error: tErr } = await supabase.rpc('get_push_tokens', { p_user_ids: userIds, p_kind: kind })
    if (tErr) throw tErr
    const items = (tokens || []).map((t: { user_id: string; token: string }) => ({ token: t.token, msg: msgs.get(t.user_id)!, user: t.user_id }))
    if (dryRun) return json(200, { ok: true, kind, dry_run: true, users: userIds.length, tokens: items.length })

    const fcm = await fcmFromEnv()
    if (!fcm) return json(200, { ok: true, kind, skipped: 'FCM_SERVICE_ACCOUNT no configurado', users: userIds.length })

    const { sent, failed, dead } = await sendMany(fcm, items)

    // 3) Limpieza y log
    if (dead.length) await supabase.from('device_tokens').delete().in('token', dead)
    const reached = [...new Set(items.map((i: { user: string }) => i.user))]
    if (reached.length) await supabase.rpc('mark_push_sent', { p_user_ids: reached, p_kind: kind })

    return json(200, { ok: true, kind, users: userIds.length, tokens: items.length, sent, failed, removed: dead.length })
  } catch (e) {
    console.error('send-push error:', e)
    return json(500, { error: 'Error interno' })
  }
})
