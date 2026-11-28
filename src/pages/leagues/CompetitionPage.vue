<template>
  <div class="competition-page pt-1 pb-8 sm:py-6">
    <div class="mx-auto max-w-7xl">
      <RouterLink to="/competiciones" class="cp-focus -ml-2 mb-2 inline-flex min-h-[44px] items-center gap-1.5 rounded-xl px-2 text-sm font-semibold text-slate-400 hover:text-white">
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 18l-6-6 6-6"/></svg>
        Competiciones
      </RouterLink>
      <!-- Header -->
      <div class="league-header mb-5 sm:mb-6">
        <div class="flex items-center gap-3 sm:gap-4">
          <div class="w-14 h-14 flex-none rounded-2xl bg-slate-800/60 border border-white/10 flex items-center justify-center overflow-hidden">
            <img v-if="comp && !logoBroken" :src="compLogo" :alt="comp.name" class="w-10 h-10 object-contain" @error="logoBroken = true" />
            <span v-else class="text-3xl" aria-hidden="true">🏆</span>
          </div>
          <div class="min-w-0">
            <h1 class="text-2xl sm:text-3xl font-display font-bold text-white mb-0 leading-tight">{{ comp?.name || 'Competición' }}</h1>
            <div class="flex items-center gap-2 mt-0.5 min-w-0">
              <span v-if="!loading && !failed && !notFound" class="w-2 h-2 flex-none rounded-full" aria-hidden="true"
                :class="seasonStatus.live ? 'bg-emerald-400 cp-pulse' : seasonStatus.inSeason ? 'bg-emerald-400' : 'bg-slate-600'"></span>
              <p class="text-blue-300 text-sm font-medium mb-0 truncate">
                {{ comp?.tagline || comp?.country || '' }}
                <span v-if="!loading && !failed && !notFound" class="text-slate-500 font-normal">
                  · {{ seasonStatus.live ? 'En vivo' : seasonStatus.inSeason ? 'Temporada en curso' : 'Fuera de temporada' }}
                </span>
              </p>
            </div>
          </div>
        </div>
      </div>

      <!-- Cargando: esqueleto con la misma forma que la página -->
      <div v-if="loading" class="grid grid-cols-1 xl:grid-cols-3 gap-6" aria-busy="true" aria-live="polite">
        <span class="sr-only">Cargando partidos y tabla…</span>
        <div class="xl:col-span-2 surface-flat p-4 sm:p-6 space-y-3" aria-hidden="true">
          <div class="cp-skel h-6 w-48 rounded-lg"></div>
          <div v-for="n in 8" :key="n" class="cp-skel h-9 rounded-lg"></div>
        </div>
        <div class="surface-flat p-4 sm:p-5 space-y-3" aria-hidden="true">
          <div class="cp-skel h-6 w-32 rounded-lg"></div>
          <div v-for="n in 5" :key="n" class="cp-skel h-12 rounded-lg"></div>
        </div>
      </div>

      <!-- No existe / FotMob no respondió -->
      <div v-else-if="error || failed" class="cp-state" role="alert">
        <div class="cp-state-ic" :class="notFound ? 'text-slate-400' : 'text-amber-300'" aria-hidden="true">
          <svg v-if="notFound" width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/></svg>
          <svg v-else width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M2 8.8a15 15 0 0120 0M5 12.5a10 10 0 0114 0M8.5 16a5 5 0 017 0M12 20h.01"/><path d="M3 3l18 18"/></svg>
        </div>
        <h2 class="font-display text-lg font-bold text-white">{{ notFound ? 'No encontramos esa competición' : 'No pudimos traer los datos' }}</h2>
        <p class="mt-1 max-w-sm text-sm text-slate-400">{{ notFound ? 'Puede que el link esté viejo. Elegí otra de la lista.' : 'Los partidos y la tabla vienen de afuera y no respondieron. Probá de nuevo en un ratito.' }}</p>
        <div class="mt-4 flex flex-wrap justify-center gap-2">
          <button v-if="!notFound" type="button" class="cp-focus min-h-[44px] rounded-full bg-gradient-to-b from-amber-300 to-amber-500 px-5 text-sm font-extrabold text-slate-900" @click="retry">Reintentar</button>
          <RouterLink to="/competiciones" class="cp-focus inline-flex min-h-[44px] items-center rounded-full border border-white/15 px-5 text-sm font-bold text-white hover:bg-white/5">Ver competiciones</RouterLink>
        </div>
      </div>

      <!-- Content -->
      <div v-else>
      <!-- Tabs (solo si hay fase de eliminación) -->
      <div v-if="hasKnockout" class="mb-5 inline-flex rounded-xl border border-white/10 bg-slate-900/60 p-1" role="group" aria-label="Vista">
        <button type="button" @click="view='bracket'" :aria-pressed="view==='bracket' ? 'true' : 'false'" class="cp-focus min-h-[44px] rounded-lg px-5 text-sm font-semibold transition"
          :class="view==='bracket' ? 'bg-gradient-to-r from-blue-400 to-blue-500 text-slate-900 shadow' : 'text-slate-300 hover:text-white'">
          Llaves
        </button>
        <button type="button" @click="view='grupos'" :aria-pressed="view==='grupos' ? 'true' : 'false'" class="cp-focus min-h-[44px] rounded-lg px-5 text-sm font-semibold transition"
          :class="view==='grupos' ? 'bg-gradient-to-r from-blue-400 to-blue-500 text-slate-900 shadow' : 'text-slate-300 hover:text-white'">
          Partidos y tabla
        </button>
      </div>

      <!-- Bracket / Fase final -->
      <div v-if="view==='bracket' && hasKnockout" class="surface-flat p-4 sm:p-5">
        <div class="mb-4 flex items-center gap-2">
          <h2 class="text-xl font-bold text-white">Fase de eliminación</h2>
          <span class="text-xs text-slate-500">Deslizá si no entra en pantalla →</span>
        </div>
        <KnockoutBracket v-if="leagueData?.playoff" :playoff="leagueData.playoff" />
        <TournamentBracket v-else :matches="leagueData?.allMatches || []" />
      </div>

      <!-- Tabla + sidebar -->
      <div v-show="view==='grupos' || !hasKnockout" class="grid grid-cols-1 xl:grid-cols-3 xl:grid-flow-dense gap-5 sm:gap-6">
        <!-- Tabla de Posiciones / Grupos (en mobile va después de los partidos) -->
        <div class="order-2 xl:order-none xl:col-span-2 xl:row-span-2">
          <div class="surface-flat overflow-hidden">
            <div class="flex items-center gap-3 border-b border-white/10 px-4 sm:px-6 py-4">
              <div class="flex h-9 w-9 items-center justify-center rounded-xl border border-blue-400/25 bg-blue-500/10 text-blue-300">
                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 20V10M10 20V4M16 20v-7M2 20h20"/></svg>
              </div>
              <div>
                <div class="text-[10px] font-semibold uppercase tracking-wider text-slate-500">Clasificación</div>
                <h2 class="font-display text-lg font-bold text-white leading-tight">Tabla de Posiciones</h2>
              </div>
            </div>

            <!-- Múltiples tablas (grupos / zonas) -->
            <template v-if="leagueData?.table?.tables?.length">
              <div v-for="group in leagueData.table.tables" :key="group.name" class="border-b border-white/10 last:border-b-0">
                <div class="px-4 sm:px-6 py-2.5 bg-slate-800/40">
                  <span class="text-sm font-bold text-blue-300">{{ group.name }}</span>
                </div>
                <div class="overflow-x-auto">
                  <table class="w-full">
                    <thead>
                      <tr class="border-b border-white/10">
                        <th class="text-left py-2.5 px-2 sm:px-4 text-xs font-semibold text-slate-400 uppercase tracking-wider w-12"></th>
                        <th class="text-center py-2.5 px-2 text-xs font-semibold text-slate-400 uppercase tracking-wider w-10">#</th>
                        <th class="text-left py-2.5 px-2 sm:px-4 text-xs font-semibold text-slate-400 uppercase tracking-wider">Equipo</th>
                        <th class="text-center py-2.5 px-2 text-xs font-semibold text-slate-400 uppercase w-10">PJ</th>
                        <th class="text-center py-2.5 px-2 text-xs font-semibold text-slate-400 uppercase w-10">G</th>
                        <th class="text-center py-2.5 px-2 text-xs font-semibold text-slate-400 uppercase w-10">E</th>
                        <th class="text-center py-2.5 px-2 text-xs font-semibold text-slate-400 uppercase w-10">P</th>
                        <th class="text-center py-2.5 px-2 text-xs font-semibold text-slate-400 uppercase w-10">DG</th>
                        <th class="text-center py-2.5 px-2 text-xs font-semibold text-blue-300 uppercase w-12 font-bold">PTS</th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr v-for="team in group.teams" :key="team.id" class="border-b border-white/5 hover:bg-white/5 transition-colors group">
                        <td class="py-2 px-2 sm:px-4">
                          <div class="w-1 h-5 rounded-full" :style="{ backgroundColor: team.qualColor || 'transparent' }"></div>
                        </td>
                        <td class="text-center py-2 px-2 text-slate-300 font-semibold text-sm">{{ team.idx }}</td>
                        <td class="py-2 px-2 sm:px-4">
                          <router-link :to="`/team/${team.id}`" class="flex items-center gap-2 hover:opacity-80 transition-opacity">
                            <img :src="`https://images.fotmob.com/image_resources/logo/teamlogo/${team.id}.png`" :alt="team.name" class="w-6 h-6 object-contain flex-shrink-0" @error="handleImageError" />
                            <span class="font-medium text-white text-sm truncate group-hover:text-blue-300 transition-colors">{{ team.name }}</span>
                          </router-link>
                        </td>
                        <td class="text-center py-2 px-2 text-slate-400 text-xs">{{ team.played }}</td>
                        <td class="text-center py-2 px-2 text-slate-300 text-xs">{{ team.wins }}</td>
                        <td class="text-center py-2 px-2 text-slate-300 text-xs">{{ team.draws }}</td>
                        <td class="text-center py-2 px-2 text-slate-300 text-xs">{{ team.losses }}</td>
                        <td class="text-center py-2 px-2 text-xs font-semibold">
                          <span :class="team.goalConDiff > 0 ? 'text-green-400' : team.goalConDiff < 0 ? 'text-red-400' : 'text-slate-400'">
                            {{ team.goalConDiff > 0 ? '+' : '' }}{{ team.goalConDiff }}
                          </span>
                        </td>
                        <td class="text-center py-2 px-2 text-white font-bold text-sm">{{ team.pts }}</td>
                      </tr>
                    </tbody>
                  </table>
                </div>
              </div>
            </template>

            <!-- Tabla única -->
            <template v-else-if="leagueData?.table?.table?.length">
              <div class="overflow-x-auto">
                <table class="w-full">
                  <thead>
                    <tr class="border-b border-white/10">
                      <th class="text-left py-3 px-2 sm:px-4 text-xs font-semibold text-slate-400 uppercase w-12"></th>
                      <th class="text-center py-3 px-2 text-xs font-semibold text-slate-400 uppercase w-12">#</th>
                      <th class="text-left py-3 px-2 sm:px-4 text-xs font-semibold text-slate-400 uppercase">Equipo</th>
                      <th class="text-center py-3 px-2 text-xs font-semibold text-slate-400 uppercase w-12">PJ</th>
                      <th class="text-center py-3 px-2 text-xs font-semibold text-slate-400 uppercase w-12">G</th>
                      <th class="text-center py-3 px-2 text-xs font-semibold text-slate-400 uppercase w-12">E</th>
                      <th class="text-center py-3 px-2 text-xs font-semibold text-slate-400 uppercase w-12">P</th>
                      <th class="text-center py-3 px-2 text-xs font-semibold text-slate-400 uppercase w-12">DG</th>
                      <th class="text-center py-3 px-2 text-xs font-semibold text-blue-300 uppercase w-16 font-bold">PTS</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr v-for="team in leagueData.table.table" :key="team.id" class="border-b border-white/5 hover:bg-white/5 transition-colors group">
                      <td class="py-2.5 px-2 sm:px-4">
                        <div class="w-1 h-6 rounded-full" :style="{ backgroundColor: team.qualColor || 'transparent' }"></div>
                      </td>
                      <td class="text-center py-2.5 px-2 text-slate-300 font-semibold text-sm">{{ team.idx }}</td>
                      <td class="py-2.5 px-2 sm:px-4">
                        <router-link :to="`/team/${team.id}`" class="flex items-center gap-2.5 hover:opacity-80 transition-opacity">
                          <img :src="`https://images.fotmob.com/image_resources/logo/teamlogo/${team.id}.png`" :alt="team.name" class="w-6 h-6 object-contain flex-shrink-0" @error="handleImageError" />
                          <span class="font-medium text-white text-sm truncate max-w-[180px] group-hover:text-blue-300 transition-colors">{{ team.name }}</span>
                        </router-link>
                      </td>
                      <td class="text-center py-2.5 px-2 text-slate-400 text-xs">{{ team.played }}</td>
                      <td class="text-center py-2.5 px-2 text-slate-300 text-xs">{{ team.wins }}</td>
                      <td class="text-center py-2.5 px-2 text-slate-300 text-xs">{{ team.draws }}</td>
                      <td class="text-center py-2.5 px-2 text-slate-300 text-xs">{{ team.losses }}</td>
                      <td class="text-center py-2.5 px-2 text-xs font-semibold">
                        <span :class="team.goalConDiff > 0 ? 'text-green-400' : team.goalConDiff < 0 ? 'text-red-400' : 'text-slate-400'">
                          {{ team.goalConDiff > 0 ? '+' : '' }}{{ team.goalConDiff }}
                        </span>
                      </td>
                      <td class="text-center py-2.5 px-2 text-white font-bold text-sm">{{ team.pts }}</td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </template>

            <div v-else class="text-center py-12">
              <div class="mx-auto mb-3 flex h-12 w-12 items-center justify-center rounded-2xl border border-white/10 bg-white/5 text-slate-500">
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 20V10M10 20V4M16 20v-7M2 20h20"/></svg>
              </div>
              <p class="text-slate-400 text-sm">La tabla se actualiza cuando arranca el torneo</p>
            </div>
          </div>
        </div>

        <!-- Partidos (primero en mobile: es lo que más se mira) -->
        <div class="order-1 xl:order-none xl:col-start-3">
          <div class="rounded-2xl border border-white/10 bg-gradient-to-br from-slate-900 via-slate-800/40 to-slate-900 backdrop-blur shadow-2xl overflow-hidden">
            <div class="border-b border-white/10 px-5 py-3">
              <div class="flex items-center gap-3 mb-2.5">
                <div class="flex h-9 w-9 items-center justify-center rounded-xl border border-blue-400/25 bg-blue-500/10 text-blue-300">
                  <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="18" rx="2"/><path d="M16 2v4M8 2v4M3 10h18"/></svg>
                </div>
                <div>
                  <div class="text-[10px] font-semibold uppercase tracking-wider text-slate-500">Fixture</div>
                  <h3 class="font-display text-base font-bold text-white leading-tight">Partidos</h3>
                </div>
              </div>
              <div class="flex items-center justify-center gap-2 relative">
                <button type="button" @click="previousRound" :disabled="currentRoundIndex <= 0" aria-label="Fecha anterior"
                  class="cp-focus w-11 h-11 rounded-xl flex items-center justify-center bg-slate-800/50 hover:bg-slate-700/50 text-slate-300 hover:text-white transition-all disabled:opacity-20 disabled:cursor-not-allowed">
                  <svg width="14" height="15" viewBox="0 0 14 15" fill="none"><polygon fill="currentColor" transform="translate(6.776500, 7.523500) rotate(180) translate(-6.776500, -7.523500)" points="9.554 7.523 5.448 2.693 4.12 3.659 6.656 7.523 3.999 11.388 5.448 12.354 9.554 7.524"></polygon></svg>
                </button>
                <span class="text-sm font-bold text-white min-w-[120px] flex-1 text-center truncate" aria-live="polite">{{ currentRoundName }}</span>
                <button type="button" @click="nextRound" :disabled="currentRoundIndex >= availableRounds.length - 1" aria-label="Fecha siguiente"
                  class="cp-focus w-11 h-11 rounded-xl flex items-center justify-center bg-slate-800/50 hover:bg-slate-700/50 text-slate-300 hover:text-white transition-all disabled:opacity-20 disabled:cursor-not-allowed">
                  <svg width="14" height="15" viewBox="0 0 14 15" fill="none"><polygon fill="currentColor" points="9.554 7.523 5.448 2.693 4.12 3.659 6.656 7.523 3.999 11.388 5.448 12.354 9.554 7.524"></polygon></svg>
                </button>
              </div>
            </div>
            <div class="p-0">
              <div v-if="groupedMatchesByDate && Object.keys(groupedMatchesByDate).length">
                <div v-for="(matches, date) in groupedMatchesByDate" :key="date">
                  <div class="px-4 py-1.5 bg-slate-800/50 border-b border-white/5">
                    <span class="text-[10px] font-bold text-slate-400 uppercase tracking-wide">{{ date }}</span>
                  </div>
                  <div v-for="(match, idx) in matches" :key="match.id || idx" class="border-b border-white/5 hover:bg-white/5 transition-colors py-1">
                    <div class="px-3 sm:px-4 flex items-center justify-between gap-2">
                      <router-link :to="`/team/${match.homeTeamId}`" class="cp-focus flex items-center gap-2 flex-1 justify-end min-w-0 min-h-[44px] rounded-lg hover:opacity-80 transition-opacity">
                        <span class="font-medium text-white text-[13px] text-right truncate">{{ match.homeTeam }}</span>
                        <img :src="`https://images.fotmob.com/image_resources/logo/teamlogo/${match.homeTeamId}.png`" :alt="match.homeTeam" class="w-5 h-5 object-contain flex-shrink-0" @error="handleImageError" />
                      </router-link>
                      <div class="flex-shrink-0 text-center min-w-[52px]">
                        <div v-if="match.status.finished" class="text-sm font-bold text-white tabular-nums">{{ match.status.score }}</div>
                        <div v-else-if="match.status.started" class="flex flex-col items-center gap-0.5">
                          <span class="text-[9px] font-bold text-emerald-400 bg-emerald-500/10 px-1.5 py-0.5 rounded cp-pulse">EN VIVO</span>
                          <span class="text-sm font-bold text-white tabular-nums">{{ match.status.score }}</span>
                        </div>
                        <div v-else class="text-xs text-slate-300 font-semibold tabular-nums">{{ formatMatchTime(match.time) }}</div>
                      </div>
                      <router-link :to="`/team/${match.awayTeamId}`" class="cp-focus flex items-center gap-2 flex-1 min-w-0 min-h-[44px] rounded-lg hover:opacity-80 transition-opacity">
                        <img :src="`https://images.fotmob.com/image_resources/logo/teamlogo/${match.awayTeamId}.png`" :alt="match.awayTeam" class="w-5 h-5 object-contain flex-shrink-0" @error="handleImageError" />
                        <span class="font-medium text-white text-[13px] truncate">{{ match.awayTeam }}</span>
                      </router-link>
                    </div>
                  </div>
                </div>
              </div>
              <div v-else class="cp-empty">
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="4" width="18" height="18" rx="2"/><path d="M16 2v4M8 2v4M3 10h18"/></svg>
                <span>{{ availableRounds.length ? 'No hay partidos en esta fecha' : 'Todavía no hay fixture para esta competición' }}</span>
              </div>
            </div>
          </div>
        </div>

        <!-- Goleadores y asistidores -->
        <div class="order-3 xl:order-none xl:col-start-3 space-y-5 sm:space-y-6">

          <!-- Goleadores -->
          <div class="rounded-2xl border border-white/10 bg-gradient-to-br from-slate-900 via-slate-800/40 to-slate-900 backdrop-blur shadow-2xl overflow-hidden">
            <div class="flex items-center gap-3 border-b border-white/10 px-5 py-3.5">
              <div class="flex h-9 w-9 items-center justify-center rounded-xl border border-blue-400/25 bg-blue-500/10 text-blue-300">
                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.5"/><path d="M12 7.5l4 2.9-1.5 4.7h-5L8 10.4z"/><path d="M12 2.5v5M2.8 9.7l4.7 1M5.9 20l3-4M18.1 20l-3-4M21.2 9.7l-4.7 1"/></svg>
              </div>
              <div>
                <div class="text-[10px] font-semibold uppercase tracking-wider text-slate-500">Máximos</div>
                <h3 class="font-display text-base font-bold text-white leading-tight">Goleadores</h3>
              </div>
            </div>
            <div v-if="leagueData?.topScorers?.length">
              <div v-for="(player, idx) in leagueData.topScorers" :key="idx" class="flex items-center gap-3 px-5 py-3.5 border-b border-white/5 hover:bg-white/5 transition-colors group">
                <div class="text-slate-500 font-bold text-sm w-6">{{ idx + 1 }}</div>
                <img v-if="player.teamId" :src="`https://images.fotmob.com/image_resources/logo/teamlogo/${player.teamId}.png`" :alt="player.teamName" class="w-6 h-6 object-contain" @error="handleImageError" />
                <div class="flex-grow min-w-0">
                  <div class="font-semibold text-white text-sm truncate group-hover:text-blue-300 transition-colors">{{ player.name }}</div>
                  <div class="text-xs text-slate-400 truncate">{{ player.teamName }}</div>
                </div>
                <div class="font-display text-xl font-bold text-blue-300 tabular-nums">{{ player.goals }}</div>
              </div>
            </div>
            <div v-else class="text-slate-400 text-center py-8 text-sm">Los goleadores se actualizan durante el torneo</div>
          </div>

          <!-- Asistidores -->
          <div class="rounded-2xl border border-white/10 bg-gradient-to-br from-slate-900 via-slate-800/40 to-slate-900 backdrop-blur shadow-2xl overflow-hidden">
            <div class="flex items-center gap-3 border-b border-white/10 px-5 py-3.5">
              <div class="flex h-9 w-9 items-center justify-center rounded-xl border border-blue-400/25 bg-blue-500/10 text-blue-300">
                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 17l6-6 4 4 8-8"/><path d="M17 7h4v4"/></svg>
              </div>
              <div>
                <div class="text-[10px] font-semibold uppercase tracking-wider text-slate-500">Máximos</div>
                <h3 class="font-display text-base font-bold text-white leading-tight">Asistidores</h3>
              </div>
            </div>
            <div v-if="leagueData?.topAssists?.length">
              <div v-for="(player, idx) in leagueData.topAssists" :key="idx" class="flex items-center gap-3 px-5 py-3.5 border-b border-white/5 hover:bg-white/5 transition-colors group">
                <div class="text-slate-500 font-bold text-sm w-6">{{ idx + 1 }}</div>
                <img v-if="player.teamId" :src="`https://images.fotmob.com/image_resources/logo/teamlogo/${player.teamId}.png`" :alt="player.teamName" class="w-6 h-6 object-contain" @error="handleImageError" />
                <div class="flex-grow min-w-0">
                  <div class="font-semibold text-white text-sm truncate group-hover:text-blue-300 transition-colors">{{ player.name }}</div>
                  <div class="text-xs text-slate-400 truncate">{{ player.teamName }}</div>
                </div>
                <div class="font-display text-xl font-bold text-blue-300 tabular-nums">{{ player.assists }}</div>
              </div>
            </div>
            <div v-else class="text-slate-400 text-center py-8 text-sm">Las asistencias se actualizan durante el torneo</div>
          </div>
        </div>
      </div>
      </div>
    </div>
  </div>
</template>

<script>
import { ref, computed, onMounted, onBeforeUnmount, watch } from 'vue';
import { useRoute, RouterLink } from 'vue-router';
import { getLeagueOverview, deriveSeasonStatus } from '@/services/fotmob.js';
import { competitionBySlug, LEAGUE_LOGO } from '@/services/competitions.js';
import TournamentBracket from '@/components/league/TournamentBracket.vue';
import KnockoutBracket from '@/components/league/KnockoutBracket.vue';
import { setSeo } from '@/services/seo.js';

export default {
  name: 'CompetitionPage',
  components: { RouterLink, TournamentBracket, KnockoutBracket },
  setup() {
    const route = useRoute();
    const comp = computed(() => competitionBySlug(route.params.slug));
    const compLogo = computed(() => (comp.value ? LEAGUE_LOGO(comp.value.id) : ''));

    // comp es síncrono (deriva del slug), a diferencia de leagueData que es async:
    // ya podemos pisar el título/desc genérico del route.meta.seo apenas se resuelve.
    watch(comp, (c) => {
      if (!c?.name) return;
      setSeo({
        title: c.name,
        description: `Tabla de posiciones, fixture y resultados en vivo de ${c.name} en FULVO.`,
        path: route.fullPath,
      });
    }, { immediate: true });

    const leagueData = ref(null);
    const loading = ref(true);
    const error = ref(null);
    const failed = ref(false);      // FotMob no respondió nada (ver getLeagueOverview)
    const logoBroken = ref(false);
    const notFound = computed(() => !comp.value);
    const currentRoundIndex = ref(0);
    const view = ref('bracket');

    const seasonStatus = computed(() => deriveSeasonStatus(leagueData.value?.allMatches));
    const hasPlayoff = computed(() => !!(leagueData.value?.playoff?.rounds?.some(r => r.matchups?.length)));
    const hasKnockout = computed(() => {
      if (hasPlayoff.value) return true;
      const ms = leagueData.value?.allMatches || [];
      return ms.some(m => {
        const r = (m.round ?? '').toString().trim().toLowerCase();
        if (!r) return false;
        if (/^\d+$/.test(r)) return false;
        if (/group|grupo|matchday|jornada|fecha/.test(r)) return false;
        return true;
      });
    });

    const loadLeagueData = async ({ silent = false } = {}) => {
      if (!comp.value) { error.value = 'Competición no encontrada.'; loading.value = false; return; }
      try {
        if (!silent || !leagueData.value) loading.value = true;
        error.value = null;
        const data = await getLeagueOverview(comp.value.id);
        // Refresco silencioso que falla: se quedan los datos que ya había
        if (data.failed) {
          if (!leagueData.value) failed.value = true;
          return;
        }
        failed.value = false;
        leagueData.value = data;
        // Default de la vista (solo en cargas no silenciosas, para no pisar la
        // elección del usuario): bracket si la llave está completa (tiene final),
        // si no, arranca en la tabla/grupos.
        if (!silent) {
          const hasFinal = !!data.playoff?.rounds?.some(r => r.stage === 'final' && r.matchups?.length);
          view.value = hasFinal ? 'bracket' : 'grupos';
        }
        if (data.allMatches) {
          const rounds = [...new Set(data.allMatches.map(m => m.round))].sort((a, b) => (parseInt(a) || 0) - (parseInt(b) || 0));
          const currentIdx = rounds.findIndex(round =>
            data.allMatches.filter(m => m.round === round).some(m => !m.status.finished)
          );
          if (currentIdx !== -1) currentRoundIndex.value = currentIdx;
        }
      } catch (err) {
        console.warn('[competicion] error al cargar:', err?.message || err);
        error.value = 'Error al cargar los datos. Intentá de nuevo más tarde.';
      } finally {
        loading.value = false;
      }
    };

    const availableRounds = computed(() => {
      if (!leagueData.value?.allMatches) return [];
      return [...new Set(leagueData.value.allMatches.map(m => m.round))].sort((a, b) => (parseInt(a) || 0) - (parseInt(b) || 0));
    });
    const currentRoundName = computed(() => {
      const rounds = availableRounds.value;
      if (!rounds.length) return '';
      const round = rounds[currentRoundIndex.value];
      const num = parseInt(round);
      return isNaN(num) ? round : `Jornada ${num}`;
    });
    const currentRoundMatches = computed(() => {
      if (!leagueData.value?.allMatches) return [];
      const rounds = availableRounds.value;
      if (!rounds.length) return [];
      const currentRound = rounds[currentRoundIndex.value];
      return leagueData.value.allMatches.filter(m => m.round === currentRound).sort((a, b) => new Date(a.time) - new Date(b.time));
    });
    const groupedMatchesByDate = computed(() => {
      const matches = currentRoundMatches.value;
      if (!matches.length) return {};
      const groups = {};
      const today = new Date();
      today.setHours(0, 0, 0, 0);
      matches.forEach(match => {
        const matchDate = new Date(match.time);
        matchDate.setHours(0, 0, 0, 0);
        const diffDays = Math.floor((matchDate - today) / (1000 * 60 * 60 * 24));
        let dateLabel;
        if (diffDays === 0) dateLabel = 'Hoy';
        else if (diffDays === 1) dateLabel = 'Mañana';
        else if (diffDays === -1) dateLabel = 'Ayer';
        else dateLabel = new Date(match.time).toLocaleDateString('es-AR', { weekday: 'long', day: 'numeric', month: 'long' });
        if (!groups[dateLabel]) groups[dateLabel] = [];
        groups[dateLabel].push(match);
      });
      return groups;
    });

    const previousRound = () => { if (currentRoundIndex.value > 0) currentRoundIndex.value--; };
    const nextRound = () => { if (currentRoundIndex.value < availableRounds.value.length - 1) currentRoundIndex.value++; };
    const formatMatchTime = (dateStr) => new Date(dateStr).toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hour12: false });
    // Escudo que no carga: queda el hueco (sin cuadrado gris sobre fondo oscuro)
    const handleImageError = (e) => { e.target.style.visibility = 'hidden'; };

    // Refresco: cada 30 s si hay un partido en vivo, cada 5 min si no.
    // Con la pestaña en segundo plano no se pide nada.
    let refreshTimer = null;
    const scheduleRefresh = () => {
      clearTimeout(refreshTimer);
      const ms = seasonStatus.value.live ? 30000 : 300000;
      refreshTimer = setTimeout(async () => {
        if (typeof document === 'undefined' || !document.hidden) await loadLeagueData({ silent: true });
        scheduleRefresh();
      }, ms);
    };
    const onVisible = () => { if (!document.hidden && leagueData.value) { loadLeagueData({ silent: true }); scheduleRefresh(); } };
    const retry = () => { failed.value = false; loadLeagueData().then(scheduleRefresh); };
    onMounted(() => {
      loadLeagueData().then(scheduleRefresh);
      document.addEventListener('visibilitychange', onVisible);
    });
    onBeforeUnmount(() => {
      clearTimeout(refreshTimer);
      document.removeEventListener('visibilitychange', onVisible);
    });

    // Al cambiar de torneo (misma ruta, distinto slug) recargar todo
    watch(() => route.params.slug, () => {
      view.value = 'bracket';
      currentRoundIndex.value = 0;
      leagueData.value = null;
      failed.value = false;
      logoBroken.value = false;
      loadLeagueData().then(scheduleRefresh);
    });

    return {
      comp, compLogo, leagueData, loading, error, currentRoundIndex, availableRounds, currentRoundName,
      groupedMatchesByDate, previousRound, nextRound, formatMatchTime, handleImageError,
      view, hasKnockout, seasonStatus, failed, notFound, logoBroken, retry,
    };
  },
};
</script>

<style scoped>
.competition-page { min-height: 70vh; }
.cp-focus:focus-visible { outline: 2px solid #fbbf24; outline-offset: 2px; }
.cp-state {
  display: flex; flex-direction: column; align-items: center; text-align: center; padding: 40px 20px;
  border-radius: 24px; border: 1px solid rgba(255,255,255,.08); background: rgba(15,23,42,.6);
}
.cp-state-ic { width: 56px; height: 56px; margin-bottom: 12px; border-radius: 18px; display: grid; place-items: center; background: rgba(255,255,255,.05); border: 1px solid rgba(255,255,255,.1); }
.cp-empty { display: flex; flex-direction: column; align-items: center; gap: 8px; padding: 32px 16px; font-size: 14px; color: #94a3b8; text-align: center; }
.cp-empty svg { color: #64748b; }
.cp-skel { background: linear-gradient(90deg, rgba(255,255,255,.05), rgba(255,255,255,.11), rgba(255,255,255,.05)); background-size: 200% 100%; animation: cp-shimmer 1.2s linear infinite; }
@keyframes cp-shimmer { from { background-position: 200% 0; } to { background-position: -200% 0; } }
.cp-pulse { animation: cp-pulse 1.6s ease-in-out infinite; }
@keyframes cp-pulse { 50% { opacity: .45; } }
@media (prefers-reduced-motion: reduce) {
  .cp-skel, .cp-pulse { animation: none; }
}
</style>
