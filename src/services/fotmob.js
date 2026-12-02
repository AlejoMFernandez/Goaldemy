/**
 * FOTMOB (vía /api/fotmob: Vercel Function con lista blanca, ver api/fotmob.js
 * y api/_lib/fotmob-core.js; en `npm run dev` lo sirve un middleware de vite.config.js).
 *
 * El proxy sólo acepta 3 pedidos y siempre devuelve JSON (el HTML de FotMob y el
 * buildId de Next se resuelven en el servidor, nunca bajo nuestro dominio):
 *   ?kind=league&id=<n>&tab=table|stats|fixtures|overview
 *   ?kind=team&id=<n>
 *   ?kind=match&path=/matches/<slug>/<code>
 * En la app nativa (Capacitor) el origen es https://localhost: se usa la URL
 * absoluta de la web pública (publicOrigin()).
 *
 * El catálogo de ligas vive en UN solo lugar: services/competitions.js
 * (COMPETITIONS). Acá sólo se derivan de ahí las ligas del ticker del inicio
 * (`home: true`). Para sumar una liga: ver el comentario de competitions.js.
 *
 * Cada pestaña de FotMob (table/stats/fixtures/overview) se pide una sola vez
 * por liga cada CACHE_TTL_MS y las pedidas simultáneas se comparten.
 */
import { COMPETITIONS } from './competitions';
import { isNative, publicOrigin } from './native';

const API_BASE = String(import.meta.env?.VITE_FOTMOB_API || '').trim()
  || (isNative() ? `${publicOrigin()}/api/fotmob` : '/api/fotmob');
const CACHE_TTL_MS = 25 * 1000;   // < 30 s: el refresco en vivo de CompetitionPage siempre trae datos nuevos
const ERROR_TTL_MS = 10 * 1000;   // un error se recuerda poco, para no martillar a FotMob

// Ligas "del inicio" (ticker de partidos, filtro de Equipos), derivadas del catálogo único.
const LEAGUES = Object.fromEntries(
  COMPETITIONS.filter(c => c.home).map(c => [
    c.slug.toUpperCase().replace(/-/g, '_'),
    { id: c.id, name: c.name, country: c.country, slug: c.slug, active: c.status === 'live' },
  ])
);

const ACTIVE_LEAGUES = Object.values(LEAGUES).filter(l => l.active);
const PAUSED_LEAGUES = Object.values(LEAGUES).filter(l => !l.active);

function apiUrl(params) {
  return `${API_BASE}?${new URLSearchParams(params).toString()}`;
}

async function fetchFotMobRaw(leagueId, tab) {
  const response = await fetch(apiUrl({ kind: 'league', id: String(leagueId), tab }), { credentials: 'omit' });
  if (!response.ok) throw new Error(`FotMob API error: ${response.status}`);
  return response.json();
}

// Caché en memoria + deduplicación de pedidos en vuelo, por liga y pestaña.
const _cache = new Map(); // key → { at, ttl, promise }
function fetchFotMob(leagueId, tab = 'overview') {
  const key = `${leagueId}:${tab}`;
  const hit = _cache.get(key);
  if (hit && Date.now() - hit.at < hit.ttl) return hit.promise;
  const entry = { at: Date.now(), ttl: CACHE_TTL_MS, promise: null };
  entry.promise = fetchFotMobRaw(leagueId, tab).catch((err) => {
    entry.ttl = ERROR_TTL_MS;
    throw err;
  });
  _cache.set(key, entry);
  return entry.promise;
}

export async function getLeagueTable(leagueId) {
  try {
    const raw = await fetchFotMob(leagueId, 'table');
    const data = raw.pageProps || raw;
    if (!data.table || !data.table[0]) {
      return { league: {}, table: [], tables: [], lastUpdated: new Date().toISOString() };
    }
    const tableData = data.table[0];
    const teamForm = tableData.teamForm || {};
    const addFormToTeams = (teams) => teams.map(team => ({
      ...team,
      form: teamForm[team.id]?.map(match => match.resultString) || []
    }));

    if (tableData.data?.tables && Array.isArray(tableData.data.tables)) {
      const separateTables = tableData.data.tables
        .filter(zone => zone.table?.all && Array.isArray(zone.table.all))
        .map(zone => ({ name: zone.leagueName, teams: addFormToTeams(zone.table.all) }));
      return {
        league: { id: tableData.data?.leagueId || leagueId, name: tableData.data?.leagueName || '', season: tableData.data?.selectedSeason || '' },
        table: [], tables: separateTables, lastUpdated: new Date().toISOString()
      };
    }

    return {
      league: { id: tableData.data?.leagueId || leagueId, name: tableData.data?.leagueName || '', season: tableData.data?.selectedSeason || '' },
      table: addFormToTeams(tableData.data?.table?.all || []), tables: [], lastUpdated: new Date().toISOString()
    };
  } catch (error) {
    console.warn('[fotmob] league table:', error?.message || error);
    return { league: {}, table: [], tables: [], lastUpdated: new Date().toISOString() };
  }
}

export async function getTopScorers(leagueId, limit = 10) {
  try {
    const raw = await fetchFotMob(leagueId, 'stats');
    const data = raw.pageProps || raw;
    if (!data.stats?.players) return [];
    const scorersCategory = data.stats.players.find(cat => cat.name === 'goals');
    if (!scorersCategory?.topThree) return [];
    return scorersCategory.topThree.slice(0, limit).map(player => ({
      id: player.id, name: player.name, rank: player.rank,
      teamId: player.teamId, teamName: player.teamName,
      goals: player.value, country: player.ccode
    }));
  } catch (error) {
    console.warn('[fotmob] top scorers:', error?.message || error);
    return [];
  }
}

export async function getTopAssists(leagueId, limit = 10) {
  try {
    const raw = await fetchFotMob(leagueId, 'stats');
    const data = raw.pageProps || raw;
    if (!data.stats?.players) return [];
    const assistsCategory = data.stats.players.find(cat => cat.name === 'goal_assist');
    if (!assistsCategory?.topThree) return [];
    return assistsCategory.topThree.slice(0, limit).map(player => ({
      id: player.id, name: player.name, rank: player.rank,
      teamId: player.teamId, teamName: player.teamName,
      assists: player.value, country: player.ccode
    }));
  } catch (error) {
    console.warn('[fotmob] top assists:', error?.message || error);
    return [];
  }
}

export async function getUpcomingMatches(leagueId, limit = 5) {
  try {
    const raw = await fetchFotMob(leagueId, 'fixtures');
    const data = raw.pageProps || raw;
    const allMatches = data.fixtures?.allMatches || data.allMatches || [];
    if (!allMatches.length) return [];
    const now = new Date();
    return allMatches
      .filter(match => new Date(match.status.utcTime) >= now || !match.status.finished)
      .slice(0, limit)
      .map(match => ({
        id: match.id, round: match.roundName, date: match.status.utcTime, time: match.status.utcTime,
        homeTeamId: match.home.id, homeTeam: match.home.name,
        awayTeamId: match.away.id, awayTeam: match.away.name,
        status: { finished: match.status.finished, started: match.status.started, score: match.status.scoreStr, statusText: match.status.reason?.short || 'Scheduled' },
        pageUrl: match.pageUrl || null,
      }));
  } catch (error) {
    console.warn('[fotmob] upcoming matches:', error?.message || error);
    return [];
  }
}

export async function getTodayMatches(leagueId) {
  try {
    const raw = await fetchFotMob(leagueId, 'fixtures');
    const data = raw.pageProps || raw;
    const allMatches = data.fixtures?.allMatches || data.allMatches || [];
    if (!allMatches.length) return [];
    const today = new Date();
    today.setHours(0, 0, 0, 0);
    const tomorrow = new Date(today);
    tomorrow.setDate(tomorrow.getDate() + 1);
    return allMatches
      .filter(match => {
        const matchDate = new Date(match.status.utcTime);
        return matchDate >= today && matchDate < tomorrow;
      })
      .map(match => ({
        id: match.id, date: match.status.utcTime, home: match.home, away: match.away, status: match.status, pageUrl: match.pageUrl
      }));
  } catch (error) {
    console.warn('[fotmob] today matches:', error?.message || error);
    return [];
  }
}

export async function getAllMatches(leagueId) {
  try {
    const raw = await fetchFotMob(leagueId, 'fixtures');
    const data = raw.pageProps || raw;
    const allMatches = data.fixtures?.allMatches || data.allMatches || [];
    return allMatches.map(match => ({
      id: match.id, round: match.roundName, time: match.status.utcTime,
      homeTeamId: match.home.id, homeTeam: match.home.name,
      awayTeamId: match.away.id, awayTeam: match.away.name,
      status: { finished: match.status.finished, started: match.status.started, score: match.status.scoreStr }
    }));
  } catch (error) {
    console.warn('[fotmob] all matches:', error?.message || error);
    return [];
  }
}

// Estado real de una competición a partir de sus partidos (no confundir con
// el campo `status` del catálogo, que solo indica si la página está armada).
// `live`: hay un partido en curso ahora mismo. `inSeason`: hay actividad
// (jugada o programada) dentro de una ventana de ±21 días.
const SEASON_WINDOW_MS = 21 * 24 * 60 * 60 * 1000;

export function deriveSeasonStatus(matches) {
  if (!matches || !matches.length) return { live: false, inSeason: false };
  const now = Date.now();
  const live = matches.some(m => m.status?.started && !m.status?.finished);
  const inSeason = matches.some(m => {
    const t = new Date(m.time).getTime();
    return !isNaN(t) && Math.abs(t - now) <= SEASON_WINDOW_MS;
  });
  return { live, inSeason };
}

// `unknown: true` si FotMob no respondió: el hub no muestra "Fuera de temporada"
// cuando en realidad no sabe nada.
export async function getSeasonStatus(leagueId) {
  try {
    await fetchFotMob(leagueId, 'fixtures');
  } catch {
    return { live: false, inSeason: false, unknown: true };
  }
  return deriveSeasonStatus(await getAllMatches(leagueId));
}

// Estructura de la fase de eliminación (bracket real con drawOrder por llave).
// FotMob la entrega en el tab 'overview' bajo pageProps.playoff.
export async function getPlayoff(leagueId) {
  try {
    const raw = await fetchFotMob(leagueId, 'overview');
    const data = raw.pageProps || raw;
    return data.playoff || null;
  } catch (error) {
    console.warn('[fotmob] playoff:', error?.message || error);
    return null;
  }
}

/**
 * Todo lo de una liga en una llamada. `failed: true` cuando FotMob no respondió
 * NINGUNA pestaña (proxy caído, sin red): la página muestra el estado de error
 * con "Reintentar" en vez de tablas vacías que parecen "fuera de temporada".
 */
export async function getLeagueOverview(leagueId) {
  const tabs = ['table', 'stats', 'fixtures', 'overview'];
  const probes = await Promise.allSettled(tabs.map(t => fetchFotMob(leagueId, t)));
  const failed = probes.every(p => p.status === 'rejected');
  if (failed) {
    return {
      table: { league: {}, table: [], tables: [], lastUpdated: new Date().toISOString() },
      topScorers: [], topAssists: [], upcomingMatches: [], allMatches: [], playoff: null, failed: true,
    };
  }
  // Las pestañas ya están en caché: los parsers no vuelven a pedir nada.
  const [table, scorers, assists, matches, allMatches, playoff] = await Promise.all([
    getLeagueTable(leagueId),
    getTopScorers(leagueId, 5),
    getTopAssists(leagueId, 5),
    getUpcomingMatches(leagueId, 5),
    getAllMatches(leagueId),
    getPlayoff(leagueId),
  ]);
  return { table, topScorers: scorers, topAssists: assists, upcomingMatches: matches, allMatches, playoff, failed: false };
}

export async function getTeamDetails(teamId) {
  try {
    const response = await fetch(apiUrl({ kind: 'team', id: String(teamId) }), { credentials: 'omit' });
    if (!response.ok) return null;
    const raw = await response.json();
    const pp = raw.pageProps || raw;
    // FotMob movió el payload del equipo a pageProps.fallback['team-{id}'].
    // Mantenemos el fallback al layout viejo por si vuelve a cambiar.
    const data = pp.fallback?.[`team-${teamId}`] || pp;
    return {
      id: teamId, name: data.details?.name || '', shortName: data.details?.shortName || '',
      logo: `https://images.fotmob.com/image_resources/logo/teamlogo/${teamId}.png`,
      country: data.details?.country || '',
      stadium: { name: data.overview?.venue?.widget?.name || '', city: data.overview?.venue?.widget?.city || '' },
      overview: data.overview || null, table: data.table || null, fixtures: data.fixtures || null,
      squad: data.squad || null, stats: data.stats || null, history: data.history || null, tabs: data.tabs || []
    };
  } catch (error) {
    console.error(`Error fetching team details for ${teamId}:`, error);
    return null;
  }
}

export async function getMatchDetails(pageUrl) {
  if (!pageUrl) return null;
  try {
    const cleanUrl = String(pageUrl).split('#')[0];
    const resp = await fetch(apiUrl({ kind: 'match', path: cleanUrl }), { credentials: 'omit' });
    if (!resp.ok) return null;
    const data = (await resp.json())?.pageProps;
    if (!data?.general) return null;
    return parseMatchDetails(data);
  } catch (e) {
    console.warn('getMatchDetails error:', e);
    return null;
  }
}

function parseMatchDetails(data) {
  const general = data.general || {};
  const header = data.header || {};
  const content = data.content || {};
  const matchFacts = content.matchFacts || {};
  const events = matchFacts.events?.events || [];
  const allStats = content.stats?.Periods?.All?.stats || [];
  const topStats = allStats.find(g => g.title === 'Top stats')?.stats || [];

  const goals = events.filter(e => e.type === 'Goal' || e.type === 'OwnGoal').map(e => ({
    type: e.type === 'OwnGoal' ? 'og' : 'goal',
    player: e.nameStr || e.player?.name || '',
    minute: e.time ?? e.timeStr ?? '',
    assist: (e.assistStr || '').replace(/^assist by\s*/i, ''),
    isHome: e.isHome,
    isPenalty: !!e.isPenalty,
  }));

  const cards = events.filter(e => e.type === 'Card').map(e => ({
    color: e.card === 'Yellow' ? 'yellow' : 'red',
    player: e.nameStr || e.player?.name || '',
    minute: e.time ?? e.timeStr ?? '',
    isHome: e.isHome,
  }));

  const statsFormatted = topStats
    .filter(s => s.type !== 'title' && s.stats?.[0] != null)
    .map(s => ({
      title: s.title || '',
      home: s.stats?.[0] ?? '',
      away: s.stats?.[1] ?? '',
    }));

  return {
    matchId: general.matchId || null,
    homeTeam: { id: header.teams?.[0]?.id, name: header.teams?.[0]?.name, score: header.teams?.[0]?.score },
    awayTeam: { id: header.teams?.[1]?.id, name: header.teams?.[1]?.name, score: header.teams?.[1]?.score },
    status: { started: general.started, finished: general.finished },
    goals,
    cards,
    stats: statsFormatted,
    venue: matchFacts.infoBox?.Stadium?.value || '',
    referee: matchFacts.infoBox?.Referee?.text || '',
  };
}

export { LEAGUES, ACTIVE_LEAGUES, PAUSED_LEAGUES };
export default {
  getLeagueTable, getTopScorers, getTopAssists, getUpcomingMatches,
  getTodayMatches, getAllMatches, getLeagueOverview, getPlayoff, getTeamDetails, getMatchDetails,
  getSeasonStatus, deriveSeasonStatus,
  LEAGUES, ACTIVE_LEAGUES, PAUSED_LEAGUES
};
