#!/usr/bin/env node
// Pruebas de seguridad SIN LOGIN contra la API de Supabase (solo lecturas).
//
//   node scripts/security-tests.mjs
//
// Usa la clave PUBLICABLE (la misma que viaja en la app, no es secreta).
// Falla (exit 1) si alguien sin sesión puede leer datos privados:
//   · email / role / referred_by / referral_code / last_activity_date /
//     direct_messages_sent_count de user_profiles
//   · la vista vieja v_user_profiles
//   · emails en el RPC público get_leaderboard
//   · logros de usuarios (user_achievements)
//   · ids de proveedor de pago en plans
//
// Con ADMIN_TEST_EMAIL + ADMIN_TEST_PASSWORD (en .env.local o el entorno) además
// inicia sesión como admin y verifica que get_users_admin devuelva 200 con una lista
// (regresión del 42702 "column reference id is ambiguous" de dic-2026).
//
// Variables opcionales: SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY (por defecto, las de prod).
// Si la red no llega a Supabase, sale con 2 (no "pasa" en silencio).

const URL_BASE = (process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL || 'https://pihoijedkkapkilylavn.supabase.co').replace(/\/$/, '')
const KEY = process.env.SUPABASE_PUBLISHABLE_KEY || process.env.VITE_SUPABASE_ANON_KEY || 'sb_publishable_cUwYdSgZsU_R3wHzHQi7mA_-pDF8iOt'

const headers = { apikey: KEY, 'Content-Type': 'application/json', Accept: 'application/json' }
const PRIVATE_PROFILE_COLS = ['email', 'role', 'referred_by', 'referral_code', 'last_activity_date', 'direct_messages_sent_count']

let failures = 0
let networkErrors = 0
let lastStatus = null
const ok = (name, detail = '') => console.log(`  ${lastStatus === 0 ? '?' : '✓'} ${name}${detail ? ` — ${detail}` : ''}`)
const fail = (name, detail = '') => { failures++; console.log(`  ✗ ${name}${detail ? ` — ${detail}` : ''}`) }

async function call(path, init = {}) {
  try {
    lastStatus = null
    const res = await fetch(`${URL_BASE}${path}`, { ...init, headers: { ...headers, ...(init.headers || {}) } })
    let body = null
    const text = await res.text()
    try { body = text ? JSON.parse(text) : null } catch { body = text }
    lastStatus = res.status
    return { status: res.status, body }
  } catch (e) {
    networkErrors++
    lastStatus = 0
    return { status: 0, body: String(e?.message || e) }
  }
}

const rows = (r) => (r.status >= 200 && r.status < 300 && Array.isArray(r.body) ? r.body : [])
const leaked = (list, cols) => list.some(row => cols.some(c => row && row[c] !== undefined && row[c] !== null))

async function main() {
  console.log(`Pruebas de seguridad sin login contra ${URL_BASE}\n`)

  // 1) Cada columna privada pedida explícitamente: tiene que dar error de permiso o venir vacía.
  for (const col of PRIVATE_PROFILE_COLS) {
    const r = await call(`/rest/v1/user_profiles?select=id,${col}&limit=5`)
    const list = rows(r)
    if (list.length && leaked(list, [col])) fail(`user_profiles.${col}`, `se lee sin login (${list.length} filas)`)
    else ok(`user_profiles.${col}`, r.status === 0 ? 'sin red' : `HTTP ${r.status}`)
  }

  // 2) select=* no puede traer ninguna columna privada.
  {
    const r = await call('/rest/v1/user_profiles?select=*&limit=5')
    const list = rows(r)
    if (leaked(list, PRIVATE_PROFILE_COLS)) fail('user_profiles select=*', 'devuelve columnas privadas')
    else ok('user_profiles select=*', `HTTP ${r.status}`)
  }

  // 3) Vista vieja con email.
  {
    const r = await call('/rest/v1/v_user_profiles?select=user_id,email&limit=5')
    const list = rows(r)
    if (leaked(list, ['email'])) fail('v_user_profiles', 'expone email')
    else ok('v_user_profiles', `HTTP ${r.status}`)
  }

  // 4) Ranking público sin mails.
  {
    const r = await call('/rest/v1/rpc/get_leaderboard', { method: 'POST', body: JSON.stringify({ p_limit: 50 }) })
    const list = rows(r)
    if (leaked(list, ['email'])) fail('rpc get_leaderboard', 'devuelve email')
    else if (list.some(x => typeof x?.display_name === 'string' && x.display_name.includes('@'))) fail('rpc get_leaderboard', 'display_name con forma de mail')
    else ok('rpc get_leaderboard', `HTTP ${r.status}, ${list.length} filas sin email`)
  }

  // 5) Logros de usuarios: sólo con sesión.
  {
    const r = await call('/rest/v1/user_achievements?select=user_id&limit=5')
    const list = rows(r)
    if (list.length) fail('user_achievements', `se lee sin login (${list.length} filas)`)
    else ok('user_achievements', `HTTP ${r.status}`)
  }

  // 6) Planes sin ids de proveedor.
  for (const col of ['stripe_price_id', 'stripe_price_id_annual', 'mp_preapproval_plan_id']) {
    const r = await call(`/rest/v1/plans?select=slug,${col}`)
    const list = rows(r)
    if (list.length && list.some(x => col in (x || {}))) fail(`plans.${col}`, 'se lee sin login')
    else ok(`plans.${col}`, `HTTP ${r.status}`)
  }

  // 7) Escrituras sin login (sólo pruebas inofensivas: deben rechazarse).
  {
    const r = await call('/rest/v1/plans?slug=eq.__security_test__', { method: 'PATCH', body: JSON.stringify({ name: 'x' }), headers: { Prefer: 'return=representation' } })
    if (r.status >= 200 && r.status < 300 && Array.isArray(r.body) && r.body.length) fail('PATCH plans sin login', 'aceptado')
    else ok('PATCH plans sin login', `HTTP ${r.status}`)
  }

  // 8) Con sesión de admin: el panel tiene que poder listar usuarios.
  await adminChecks()

  console.log('')
  if (networkErrors) {
    console.log(`No se pudo llegar a Supabase en ${networkErrors} pedido(s): resultado no concluyente.`)
    process.exit(2)
  }
  if (failures) {
    console.log(`${failures} prueba(s) fallaron: hay datos privados legibles sin login.`)
    process.exit(1)
  }
  console.log('Todo OK: sin login no se leen datos privados.')
}

async function adminChecks() {
  const email = process.env.ADMIN_TEST_EMAIL
  const password = process.env.ADMIN_TEST_PASSWORD
  if (!email || !password) {
    console.log('  - get_users_admin (admin) — salteada: faltan ADMIN_TEST_EMAIL / ADMIN_TEST_PASSWORD')
    return
  }
  const login = await call('/auth/v1/token?grant_type=password', { method: 'POST', body: JSON.stringify({ email, password }) })
  const token = login.body?.access_token
  if (login.status !== 200 || !token) { fail('login admin', `HTTP ${login.status}`); return }
  const r = await call('/rest/v1/rpc/get_users_admin', { method: 'POST', body: '{}', headers: { Authorization: `Bearer ${token}` } })
  if (r.status !== 200 || !Array.isArray(r.body)) {
    const msg = typeof r.body === 'object' && r.body ? (r.body.code ? `${r.body.code} ${r.body.message || ''}` : '') : String(r.body || '').slice(0, 120)
    fail('get_users_admin (admin)', `HTTP ${r.status} ${msg}`.trim())
  } else ok('get_users_admin (admin)', `HTTP 200 · ${r.body.length} usuarios`)

  // Mismo tipo de regresión (42804/42883) en la pestaña Reportes.
  const rr = await call('/rest/v1/rpc/admin_list_reports', { method: 'POST', body: JSON.stringify({ p_status: 'all' }), headers: { Authorization: `Bearer ${token}` } })
  if (rr.status !== 200 || !Array.isArray(rr.body)) fail('admin_list_reports (admin)', `HTTP ${rr.status} ${rr.body?.code || ''} ${rr.body?.message || ''}`.trim())
  else ok('admin_list_reports (admin)', `HTTP 200 · ${rr.body.length} reportes`)
}

// .env.local (si existe) para las credenciales de admin, sin dependencias.
try {
  const fs = await import('node:fs')
  const txt = fs.readFileSync(new URL('../.env.local', import.meta.url), 'utf8')
  for (const line of txt.split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/)
    if (m && !(m[1] in process.env)) process.env[m[1]] = m[2].replace(/^['"]|['"]$/g, '')
  }
} catch {}

main()
