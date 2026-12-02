/**
 * Núcleo del proxy de FotMob (lo usan api/fotmob.js en Vercel y el dev server
 * de Vite, ver vite.config.js). Reemplaza al rewrite abierto /fotmob/:path*.
 *
 * Reglas:
 *  - Sólo 3 tipos de pedido, con parámetros validados (lista blanca):
 *      kind=league&id=<n>&tab=table|stats|fixtures|overview
 *      kind=team&id=<n>
 *      kind=match&path=/matches/<slug>/<code>
 *  - Siempre responde JSON (nunca HTML de FotMob bajo nuestro dominio). El HTML
 *    de FotMob (buildId, __NEXT_DATA__ de un partido) se lee acá en el servidor.
 *  - No reenvía cookies ni cabeceras del cliente; no devuelve Set-Cookie.
 *  - Sin dependencias: corre en Node 18+ (fetch global).
 */

const ORIGIN = 'https://www.fotmob.com'
const UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36'
const TIMEOUT_MS = 8000
const BUILD_ID_TTL_MS = 10 * 60 * 1000

export const LEAGUE_TABS = ['table', 'stats', 'fixtures', 'overview']
const ID_RE = /^\d{1,9}$/
// pageUrl de FotMob: "/matches/river-plate-vs-boca-juniors/2t3k4x#4529012" (con o sin locale)
const MATCH_PATH_RE = /^\/(?:[a-z]{2}(?:-[a-z]{2})?\/)?matches\/[a-z0-9-]{1,160}\/[a-z0-9]{1,40}$/i
const BUILD_ID_RE = /^[A-Za-z0-9_-]{4,80}$/

// Caché por instancia (la CDN de Vercel cachea las respuestas con s-maxage).
let _buildId = null
let _buildIdAt = 0

function upstream(path, accept) {
  const ctrl = new AbortController()
  const t = setTimeout(() => ctrl.abort(), TIMEOUT_MS)
  return fetch(ORIGIN + path, {
    method: 'GET',
    redirect: 'follow',
    signal: ctrl.signal,
    headers: { 'User-Agent': UA, Accept: accept, 'Accept-Language': 'en' },
  }).then((res) => {
    // Seguimos redirects sólo dentro de FotMob.
    if (res.url && new URL(res.url).origin !== ORIGIN) throw new HttpError(502, 'upstream_redirect')
    return res
  }).finally(() => clearTimeout(t))
}

async function getBuildId(force = false) {
  if (!force && _buildId && Date.now() - _buildIdAt < BUILD_ID_TTL_MS) return _buildId
  const res = await upstream('/', 'text/html')
  if (!res.ok) throw new HttpError(502, 'upstream_unavailable')
  const html = await res.text()
  const m = html.match(/"buildId"\s*:\s*"([^"]+)"/)
  if (!m || !BUILD_ID_RE.test(m[1])) throw new HttpError(502, 'build_id_not_found')
  _buildId = m[1]
  _buildIdAt = Date.now()
  return _buildId
}

class HttpError extends Error {
  constructor(status, code) { super(code); this.status = status; this.code = code }
}

async function fetchNextData(pathAfterBuild) {
  for (let attempt = 0; attempt < 2; attempt++) {
    const buildId = await getBuildId(attempt > 0)
    const res = await upstream(`/_next/data/${buildId}/en/${pathAfterBuild}`, 'application/json')
    if (res.status === 404 && attempt === 0) continue // FotMob redeployó: buildId nuevo y reintento
    if (!res.ok) throw new HttpError(res.status === 404 ? 404 : 502, 'upstream_error')
    const ct = res.headers.get('content-type') || ''
    if (!ct.includes('json')) throw new HttpError(502, 'upstream_not_json')
    return res.json()
  }
  throw new HttpError(404, 'not_found')
}

async function fetchMatch(path) {
  const res = await upstream(path, 'text/html')
  if (!res.ok) throw new HttpError(res.status === 404 ? 404 : 502, 'upstream_error')
  const html = await res.text()
  const m = html.match(/<script id="__NEXT_DATA__"[^>]*>([\s\S]*?)<\/script>/)
  if (!m) throw new HttpError(502, 'match_data_not_found')
  let pp
  try { pp = JSON.parse(m[1])?.props?.pageProps } catch { pp = null }
  if (!pp?.general) throw new HttpError(404, 'match_not_found')
  // Sólo lo que usa parseMatchDetails (src/services/fotmob.js): el resto pesa mucho.
  const content = pp.content || {}
  return {
    pageProps: {
      general: pp.general,
      header: pp.header || {},
      content: { matchFacts: content.matchFacts || {}, stats: content.stats || null },
    },
  }
}

/**
 * Valida los parámetros. Devuelve { kind, ... } o tira HttpError(400).
 * @param {URLSearchParams} q
 */
export function parseFotmobQuery(q) {
  const kind = q.get('kind')
  if (kind === 'league') {
    const id = q.get('id') || ''
    const tab = q.get('tab') || 'overview'
    if (!ID_RE.test(id) || !LEAGUE_TABS.includes(tab)) throw new HttpError(400, 'bad_request')
    return { kind, id, tab }
  }
  if (kind === 'team') {
    const id = q.get('id') || ''
    if (!ID_RE.test(id)) throw new HttpError(400, 'bad_request')
    return { kind, id }
  }
  if (kind === 'match') {
    const path = String(q.get('path') || '').split('#')[0]
    if (!MATCH_PATH_RE.test(path)) throw new HttpError(400, 'bad_request')
    return { kind, path }
  }
  throw new HttpError(400, 'bad_request')
}

// Segundos de caché en la CDN por tipo (los datos en vivo se refrescan seguido).
const S_MAXAGE = { league: 30, team: 600, match: 30 }

const BASE_HEADERS = {
  'Content-Type': 'application/json; charset=utf-8',
  'X-Content-Type-Options': 'nosniff',
  'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'",
  // Datos públicos sin credenciales: la app nativa (https://localhost, capacitor://localhost) los pide cross-origin.
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, OPTIONS',
}

/**
 * Atiende un pedido. Devuelve { status, headers, body } (body = string JSON).
 * @param {{ method: string, url: string }} req
 */
export async function handleFotmob({ method, url }) {
  if (method === 'OPTIONS') {
    return { status: 204, headers: { ...BASE_HEADERS, 'Access-Control-Max-Age': '86400' }, body: '' }
  }
  if (method !== 'GET' && method !== 'HEAD') {
    return { status: 405, headers: { ...BASE_HEADERS, Allow: 'GET, OPTIONS' }, body: JSON.stringify({ error: 'method_not_allowed' }) }
  }
  try {
    const q = new URL(url, 'http://x').searchParams
    const p = parseFotmobQuery(q)
    let data
    if (p.kind === 'league') data = await fetchNextData(`leagues/${p.id}/${p.tab}.json`)
    else if (p.kind === 'team') data = await fetchNextData(`teams/${p.id}/overview.json`)
    else data = await fetchMatch(p.path)
    const s = S_MAXAGE[p.kind]
    return {
      status: 200,
      headers: { ...BASE_HEADERS, 'Cache-Control': `public, max-age=0, s-maxage=${s}, stale-while-revalidate=${s * 4}` },
      body: JSON.stringify(data),
    }
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 502
    const code = e instanceof HttpError ? e.code : 'upstream_error'
    return {
      status,
      // Los errores se cachean poco, para no martillar a FotMob sin quedar pegados.
      headers: { ...BASE_HEADERS, 'Cache-Control': status === 400 ? 'public, max-age=300, s-maxage=3600' : 'public, max-age=0, s-maxage=10' },
      body: JSON.stringify({ error: code }),
    }
  }
}
