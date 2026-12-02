/**
 * CATÁLOGO DE COMPETICIONES
 *
 * ÚNICA lista de ligas/torneos de la app: el HUB (/competiciones), el buscador,
 * las páginas de torneo (/leagues/:slug → CompetitionPage.vue), el ticker de
 * partidos del inicio y el filtro de Equipos (fotmob.js deriva LEAGUES de acá).
 *
 * CÓMO SUMAR UNA LIGA (no hay que tocar nada más):
 *   1. Buscá su id en FotMob (la URL fotmob.com/leagues/<id>/...) y verificalo:
 *      /api/fotmob?kind=league&id={id}&tab=overview  (npm run dev)
 *   2. Agregá un objeto en COMPETITIONS, en el bloque de su grupo, con un slug
 *      nuevo (kebab-case, sin tildes).
 *   3. Si es de un país que todavía no está en COUNTRY_FLAG_CODE, sumalo ahí
 *      (código ISO de flagcdn.com) o poné `flag: '<código>'` en la entrada.
 *   4. Opcional: `home: true` para que sus partidos entren al ticker del inicio
 *      (cada liga suma pedidos a FotMob: no prendas muchas), `featured: true`
 *      para que pueda ser la destacada del hub.
 *
 * Campos:
 * - id:       id de liga en FotMob (getLeagueOverview / logo CDN)
 * - slug:     segmento de ruta bajo /leagues/<slug>
 * - name/short/country
 * - group:    'internacional' | 'continental' | 'copas' | 'ligas'
 * - status:   'live' → card linkeable | 'soon' → atenuada (sin link)
 * - accent:   'amber' (destacado) | 'emerald' (default)
 * - bracket:  true si el torneo tiene fase de eliminación
 * - tagline:  subtítulo opcional para el hero/página
 * - home:     true → entra al ticker de partidos del inicio y al filtro de Equipos
 * - featured: true → candidata a "destacada" del hub (gana la que esté en vivo
 *             o en temporada; si ninguna, la primera de la lista)
 * - flag:     código de flagcdn.com para un país que no esté en COUNTRY_FLAG_CODE
 */

export const LEAGUE_LOGO = (id) =>
  `https://images.fotmob.com/image_resources/logo/leaguelogo/dark/${id}.png`

export const COMPETITIONS = [
  // ── Selecciones nacionales ─────────────────────────────────────────────
  { id: 77,  slug: 'world-cup',   name: 'Copa del Mundo 2026', short: 'Mundial',     country: 'FIFA',     group: 'internacional', status: 'live', accent: 'amber',   bracket: true, tagline: 'USA · Canadá · México', home: true, featured: true },
  { id: 44,  slug: 'copa-america', name: 'Copa América',       short: 'Copa América', country: 'CONMEBOL', group: 'internacional', status: 'live', accent: 'emerald', bracket: true },
  { id: 114, slug: 'amistosos-internacionales', name: 'Amistosos Internacionales', short: 'Amistosos', country: 'FIFA', group: 'internacional', status: 'live', accent: 'emerald', bracket: false, tagline: 'Fechas FIFA' },

  // ── Copas continentales de clubes ──────────────────────────────────────
  { id: 42,  slug: 'champions-league', name: 'Champions League',    short: 'Champions',    country: 'UEFA',     group: 'continental', status: 'live', accent: 'emerald', bracket: true, tagline: 'La élite de Europa', featured: true },
  { id: 73,  slug: 'europa-league',    name: 'Europa League',       short: 'Europa L.',    country: 'UEFA',     group: 'continental', status: 'live', accent: 'emerald', bracket: true },
  { id: 45,  slug: 'libertadores',     name: 'Copa Libertadores',   short: 'Libertadores', country: 'CONMEBOL', group: 'continental', status: 'live', accent: 'emerald', bracket: true, tagline: 'La gloria eterna', featured: true },
  { id: 299, slug: 'sudamericana',     name: 'Copa Sudamericana',   short: 'Sudamericana', country: 'CONMEBOL', group: 'continental', status: 'live', accent: 'emerald', bracket: true },
  { id: 491, slug: 'recopa-sudamericana', name: 'Recopa Sudamericana', short: 'Recopa', country: 'CONMEBOL', group: 'continental', status: 'live', accent: 'emerald', bracket: false, tagline: 'Libertadores vs. Sudamericana' },
  { id: 78,  slug: 'mundial-clubes',   name: 'Mundial de Clubes',   short: 'M. Clubes',    country: 'FIFA',     group: 'continental', status: 'live', accent: 'emerald', bracket: true },
  { id: 525, slug: 'afc-champions',    name: 'AFC Champions League', short: 'AFC CL',      country: 'AFC',      group: 'continental', status: 'live', accent: 'emerald', bracket: true },

  // ── Copas nacionales ───────────────────────────────────────────────────
  { id: 132, slug: 'fa-cup',          name: 'FA Cup',          short: 'FA Cup',      country: 'Inglaterra', group: 'copas', status: 'live', accent: 'emerald', bracket: true },
  { id: 138, slug: 'copa-del-rey',    name: 'Copa del Rey',    short: 'Copa Rey',    country: 'España',     group: 'copas', status: 'live', accent: 'emerald', bracket: true },
  { id: 141, slug: 'coppa-italia',    name: 'Coppa Italia',    short: 'Coppa',       country: 'Italia',     group: 'copas', status: 'live', accent: 'emerald', bracket: true },
  { id: 209, slug: 'dfb-pokal',       name: 'DFB-Pokal',       short: 'DFB-Pokal',   country: 'Alemania',   group: 'copas', status: 'live', accent: 'emerald', bracket: true },
  { id: 134, slug: 'coupe-de-france', name: 'Coupe de France', short: 'Coupe',       country: 'Francia',    group: 'copas', status: 'live', accent: 'emerald', bracket: true },
  { id: 133, slug: 'efl-cup',         name: 'EFL Cup',         short: 'EFL Cup',     country: 'Inglaterra', group: 'copas', status: 'live', accent: 'emerald', bracket: true },
  { id: 9305, slug: 'copa-argentina', name: 'Copa Argentina',  short: 'Copa Arg.',   country: 'Argentina',  group: 'copas', status: 'live', accent: 'emerald', bracket: true },

  // ── Ligas ──────────────────────────────────────────────────────────────
  { id: 47,  slug: 'premier-league',    name: 'Premier League',   short: 'Premier',      country: 'Inglaterra',    group: 'ligas', status: 'live', accent: 'emerald', bracket: false, home: true, featured: true },
  { id: 87,  slug: 'la-liga',           name: 'LaLiga',           short: 'LaLiga',       country: 'España',        group: 'ligas', status: 'live', accent: 'emerald', bracket: false, home: true },
  { id: 55,  slug: 'serie-a',           name: 'Serie A',          short: 'Serie A',      country: 'Italia',        group: 'ligas', status: 'live', accent: 'emerald', bracket: false, home: true },
  { id: 54,  slug: 'bundesliga',        name: 'Bundesliga',       short: 'Bundesliga',   country: 'Alemania',      group: 'ligas', status: 'live', accent: 'emerald', bracket: false, home: true },
  { id: 53,  slug: 'ligue-1',           name: 'Ligue 1',          short: 'Ligue 1',      country: 'Francia',       group: 'ligas', status: 'live', accent: 'emerald', bracket: false, home: true },
  { id: 57,  slug: 'eredivisie',        name: 'Eredivisie',       short: 'Eredivisie',   country: 'Países Bajos',  group: 'ligas', status: 'live', accent: 'emerald', bracket: false },
  { id: 61,  slug: 'liga-portugal',     name: 'Liga Portugal',    short: 'Liga POR',     country: 'Portugal',      group: 'ligas', status: 'live', accent: 'emerald', bracket: false },
  { id: 48,  slug: 'championship',      name: 'Championship',     short: 'Championship', country: 'Inglaterra',    group: 'ligas', status: 'live', accent: 'emerald', bracket: false },
  { id: 71,  slug: 'super-lig',         name: 'Süper Lig',        short: 'Süper Lig',    country: 'Turquía',       group: 'ligas', status: 'live', accent: 'emerald', bracket: false },
  { id: 230, slug: 'liga-mx',           name: 'Liga MX',          short: 'Liga MX',      country: 'México',        group: 'ligas', status: 'live', accent: 'emerald', bracket: false },
  { id: 130, slug: 'mls',               name: 'MLS',              short: 'MLS',          country: 'Estados Unidos', group: 'ligas', status: 'live', accent: 'emerald', bracket: false },
  { id: 64,  slug: 'scottish-premiership', name: 'Scottish Premiership', short: 'Scottish', country: 'Escocia',   group: 'ligas', status: 'live', accent: 'emerald', bracket: false },
  { id: 40,  slug: 'pro-league',        name: 'Pro League',       short: 'Pro League',   country: 'Bélgica',       group: 'ligas', status: 'live', accent: 'emerald', bracket: false },
  { id: 112, slug: 'liga-argentina',    name: 'Liga Profesional', short: 'Liga Arg.',    country: 'Argentina',     group: 'ligas', status: 'live', accent: 'emerald', bracket: true, home: true, featured: true },
  { id: 268, slug: 'brasileirao',       name: 'Brasileirão',      short: 'Brasileirão',  country: 'Brasil',        group: 'ligas', status: 'live', accent: 'emerald', bracket: false },
]

export const GROUPS = [
  { key: 'internacional', title: 'Selecciones',          subtitle: 'Copas de selecciones nacionales' },
  { key: 'continental',   title: 'Copas continentales',  subtitle: 'La élite de clubes' },
  { key: 'copas',         title: 'Copas nacionales',     subtitle: 'Mano a mano por la copa' },
  { key: 'ligas',         title: 'Ligas',                subtitle: 'Las mejores ligas del mundo' },
]

/** Competiciones agrupadas y en orden, listo para renderizar el HUB. */
export function competitionsByGroup() {
  return GROUPS
    .map(g => ({ ...g, items: COMPETITIONS.filter(c => c.group === g.key) }))
    .filter(g => g.items.length > 0)
}

/**
 * Metadata visual para agrupar por país/confederación (bandera + etiqueta).
 * El campo `country` de cada competición ya guarda o un país real ('España',
 * 'Argentina', ...) o una confederación/organismo ('FIFA', 'UEFA', 'CONMEBOL',
 * 'AFC') para las copas multi-país. Acá solo se define cómo mostrar cada key.
 */
const REGION_META = {
  FIFA:     { label: 'Selecciones y FIFA',  flag: '🌐' },
  UEFA:     { label: 'Europa · Clubes',     flag: '🇪🇺' },
  CONMEBOL: { label: 'Sudamérica · Clubes', flag: '🌎' },
  AFC:      { label: 'Asia · Clubes',       flag: '🌏' },
}
const CONFEDERATION_KEYS = Object.keys(REGION_META)

// Windows/Chrome no dibuja banderas emoji de país (regional-indicator y las
// secuencias con tag de Inglaterra/Escocia caen a texto plano tipo "DE"/"AR").
// Para países reales usamos imágenes de flagcdn.com (código ISO 3166-1, con
// 'gb-eng'/'gb-sct' para las naciones del Reino Unido). Las confederaciones
// (FIFA/UEFA/CONMEBOL/AFC) no son un país, ahí sí sirve el emoji (🌐🌎🌏 se ven
// bien en Windows porque no son banderas).
export const FLAG_CDN = (code) => `https://flagcdn.com/40x30/${code}.png`

const COUNTRY_FLAG_CODE = {
  'Inglaterra':     'gb-eng',
  'España':         'es',
  'Italia':         'it',
  'Alemania':       'de',
  'Francia':        'fr',
  'Argentina':      'ar',
  'Países Bajos':   'nl',
  'Portugal':       'pt',
  'Turquía':        'tr',
  'México':         'mx',
  'Estados Unidos': 'us',
  'Escocia':        'gb-sct',
  'Bélgica':        'be',
  'Brasil':         'br',
}

/**
 * Competiciones agrupadas por país (ligas + copas nacionales del mismo país
 * juntas), con las confederaciones/organismos multi-país (selecciones y copas
 * continentales) primero. Pensado para el HUB: navegar "por país" en vez de
 * por tipo de competición.
 */
export function competitionsByCountry() {
  const map = new Map()
  for (const c of COMPETITIONS) {
    if (!map.has(c.country)) map.set(c.country, [])
    map.get(c.country).push(c)
  }
  const countries = [...map.keys()]
    .filter(k => !CONFEDERATION_KEYS.includes(k))
    .sort((a, b) => map.get(b).length - map.get(a).length || a.localeCompare(b, 'es'))
  const orderedKeys = [...CONFEDERATION_KEYS.filter(k => map.has(k)), ...countries]

  return orderedKeys.map(key => ({
    key,
    label: REGION_META[key]?.label || key,
    emoji: REGION_META[key]?.flag || null,
    flagCode: COUNTRY_FLAG_CODE[key] || map.get(key).find(c => c.flag)?.flag || null,
    isRegion: CONFEDERATION_KEYS.includes(key),
    items: map.get(key),
  }))
}

/**
 * La competición destacada del hub. Sin estados (todavía cargando o FotMob
 * caído): la primera `featured`. Con estados: la primera `featured` en vivo,
 * si no la primera en temporada, si no la primera `featured`.
 * statusById: { [id]: { live, inSeason } } (ver fotmob.getSeasonStatus).
 */
export function featuredCompetition(statusById = {}) {
  const pool = COMPETITIONS.filter(c => c.featured && c.status === 'live')
  const list = pool.length ? pool : COMPETITIONS.filter(c => c.status === 'live')
  return list.find(c => statusById[c.id]?.live)
    || list.find(c => statusById[c.id]?.inSeason)
    || list[0]
    || COMPETITIONS[0]
}

export function competitionBySlug(slug) {
  return COMPETITIONS.find(c => c.slug === slug) || null
}

/** Slugs con página propia disponible (status 'live'). */
export function isRoutedCompetition(slug) {
  const c = competitionBySlug(slug)
  return !!c && c.status === 'live'
}
