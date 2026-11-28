<script>
import { RouterLink } from 'vue-router'
import { competitionsByCountry, featuredCompetition, LEAGUE_LOGO, FLAG_CDN, COMPETITIONS } from '../../services/competitions'
import { getSeasonStatus } from '../../services/fotmob'

// La lista de ligas sale entera de services/competitions.js (COMPETITIONS):
// para sumar una liga no hay que tocar esta página.

const STATUS_CACHE_KEY = 'fulvo_comp_status_v2'
const STATUS_CONCURRENCY = 4 // pedidos a FotMob en paralelo (antes salían ~30 juntos)

function todayKey() {
  return new Date().toISOString().slice(0, 10)
}

function readStatusCache() {
  try {
    const raw = sessionStorage.getItem(STATUS_CACHE_KEY)
    if (!raw) return null
    const parsed = JSON.parse(raw)
    return parsed.day === todayKey() ? parsed.data : null
  } catch {
    return null
  }
}

function writeStatusCache(data) {
  try {
    sessionStorage.setItem(STATUS_CACHE_KEY, JSON.stringify({ day: todayKey(), data }))
  } catch {
    // sessionStorage no disponible (privado/bloqueado): no pasa nada, solo no cachea
  }
}

function initials(name) {
  return (name || '?').split(/\s+/).filter(Boolean).slice(0, 2).map(w => w[0]).join('').toUpperCase()
}

export default {
  name: 'CompetitionsHub',
  components: { RouterLink },
  data() {
    return {
      groups: competitionsByCountry(),
      selectedKey: null,
      statusById: {},
      statusState: 'loading', // loading | ready | error
      brokenLogos: {},
    }
  },
  computed: {
    visibleGroups() {
      if (!this.selectedKey) return this.groups
      return this.groups.filter(g => g.key === this.selectedKey)
    },
    featured() {
      return featuredCompetition(this.statusState === 'ready' ? this.statusById : {})
    },
    featuredStatus() {
      return this.statusById[this.featured?.id] || null
    },
    liveCount() {
      return Object.values(this.statusById).filter(s => s?.live).length
    },
  },
  mounted() {
    this.loadStatuses()
  },
  methods: {
    logo(id) { return LEAGUE_LOGO(id) },
    flagSrc(code) { return FLAG_CDN(code) },
    initials,
    onLogoError(id) { this.brokenLogos = { ...this.brokenLogos, [id]: true } },
    statusFor(c) { return this.statusById[c.id] || null },
    statusLabel(c) {
      if (c.status !== 'live') return 'Próximamente'
      const st = this.statusFor(c)
      if (!st || st.unknown) return ''
      return st.live ? 'En vivo' : st.inSeason ? 'Temporada en curso' : 'Fuera de temporada'
    },
    async loadStatuses({ force = false } = {}) {
      const cached = force ? null : readStatusCache()
      if (cached) { this.statusById = cached; this.statusState = 'ready'; return }

      this.statusState = 'loading'
      this.statusById = {}
      const routed = COMPETITIONS.filter(c => c.status === 'live')
      const map = {}
      let next = 0
      const worker = async () => {
        while (next < routed.length) {
          const c = routed[next++]
          try { map[c.id] = await getSeasonStatus(c.id) } catch { map[c.id] = { live: false, inSeason: false, unknown: true } }
          // Progresivo: los puntitos se van prendiendo a medida que llegan
          this.statusById = { ...this.statusById, [c.id]: map[c.id] }
        }
      }
      await Promise.all(Array.from({ length: Math.min(STATUS_CONCURRENCY, routed.length) }, worker))

      const known = Object.values(map).filter(s => !s.unknown)
      if (!known.length) { this.statusState = 'error'; return }
      this.statusState = 'ready'
      // Sólo se cachea lo que se supo de verdad (un error no queda pegado todo el día)
      if (known.length === routed.length) writeStatusCache(map)
    },
  },
}
</script>

<template>
  <div class="competitions-hub pt-1 pb-8 sm:py-6">
    <div class="mx-auto max-w-6xl">
      <!-- Encabezado -->
      <header class="mb-5 sm:mb-6">
        <span class="text-[11px] font-semibold uppercase tracking-[0.2em] text-blue-300/80">Explorá</span>
        <h1 class="mt-1 text-[28px] leading-tight sm:text-4xl font-display font-bold text-white">Competiciones</h1>
        <p class="mt-1.5 text-slate-400 text-sm sm:text-base">Ligas, copas y torneos por país: partidos, tablas, goleadores y llaves en un solo lugar.</p>
      </header>

      <!-- Destacada -->
      <section v-if="featured" class="mb-6 sm:mb-8" aria-label="Competición destacada">
        <RouterLink
          :to="`/leagues/${featured.slug}`"
          class="hub-focus group relative block overflow-hidden rounded-3xl border border-amber-400/25 bg-gradient-to-br from-amber-500/[0.12] via-slate-900 to-slate-900 p-5 sm:p-8 shadow-2xl transition hover:border-amber-300/50"
        >
          <div class="pointer-events-none absolute -right-16 -top-16 h-52 w-52 rounded-full bg-amber-400/15 blur-3xl" aria-hidden="true"></div>
          <div class="relative flex items-center gap-4 sm:gap-5">
            <div class="flex h-16 w-16 sm:h-20 sm:w-20 flex-none items-center justify-center rounded-2xl border border-amber-400/30 bg-amber-500/10 shadow-inner">
              <img v-if="!brokenLogos[featured.id]" :src="logo(featured.id)" :alt="featured.name" class="h-10 w-10 sm:h-12 sm:w-12 object-contain" @error="onLogoError(featured.id)" />
              <span v-else class="text-4xl" aria-hidden="true">🏆</span>
            </div>
            <div class="min-w-0 flex-1">
              <div class="flex flex-wrap items-center gap-1.5">
                <span v-if="statusState === 'loading' && !featuredStatus" class="hub-skel h-5 w-24 rounded-full" aria-hidden="true"></span>
                <span v-else-if="featuredStatus?.live" class="hub-pill hub-pill--live">
                  <span class="hub-live-dot" aria-hidden="true"></span> En vivo
                </span>
                <span v-else-if="featuredStatus?.inSeason" class="hub-pill hub-pill--live">
                  <span class="h-1.5 w-1.5 rounded-full bg-emerald-400" aria-hidden="true"></span> Temporada en curso
                </span>
                <span v-else-if="featuredStatus && !featuredStatus.unknown" class="hub-pill">Fuera de temporada</span>
                <span v-if="featured.bracket" class="hub-pill">Con llaves</span>
              </div>
              <h2 class="mt-2 text-xl sm:text-3xl font-display font-bold text-white leading-tight">{{ featured.name }}</h2>
              <p class="mt-0.5 text-amber-200/80 text-sm font-medium truncate">{{ featured.tagline || featured.country }}</p>
            </div>
            <span class="hidden sm:inline-flex flex-none items-center gap-2 rounded-full bg-gradient-to-r from-amber-400 to-amber-500 px-5 py-2.5 text-sm font-bold text-slate-900 shadow-lg shadow-amber-500/25 transition group-hover:brightness-110">
              Ver partidos
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg>
            </span>
            <svg class="sm:hidden flex-none text-amber-300" width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 6l6 6-6 6"/></svg>
          </div>
        </RouterLink>
      </section>

      <!-- Sin conexión con los resultados en vivo: la lista igual se puede navegar -->
      <div v-if="statusState === 'error'" class="mb-5 flex items-center gap-3 rounded-2xl border border-amber-400/25 bg-amber-500/[0.07] p-3 sm:p-4" role="status">
        <span class="grid h-9 w-9 flex-none place-items-center rounded-xl bg-amber-500/15 text-amber-300" aria-hidden="true">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 9v4M12 17h.01"/><path d="M10.3 3.9L1.8 18a2 2 0 001.7 3h17a2 2 0 001.7-3L13.7 3.9a2 2 0 00-3.4 0z"/></svg>
        </span>
        <p class="min-w-0 flex-1 text-sm text-slate-300">No pudimos ver qué se está jugando ahora. Las competiciones se pueden abrir igual.</p>
        <button type="button" class="hub-focus flex-none min-h-[44px] rounded-full border border-white/15 px-4 text-sm font-bold text-white hover:bg-white/5" @click="loadStatuses({ force: true })">Reintentar</button>
      </div>

      <!-- Filtro por país / región -->
      <div class="mb-5 sm:mb-6 -mx-6 px-6 sm:mx-0 sm:px-0">
        <div class="flex gap-2 overflow-x-auto scrollbar-hide pb-1" role="group" aria-label="Filtrar por país o región">
          <button
            type="button"
            @click="selectedKey = null"
            :aria-pressed="!selectedKey ? 'true' : 'false'"
            class="hub-focus hub-chip"
            :class="!selectedKey ? 'is-on' : ''"
          >
            Todos
            <span v-if="liveCount" class="ml-1 inline-flex items-center gap-1 text-emerald-300"><span class="hub-live-dot" aria-hidden="true"></span>{{ liveCount }} en vivo</span>
          </button>
          <button
            v-for="g in groups" :key="g.key"
            type="button"
            @click="selectedKey = selectedKey === g.key ? null : g.key"
            :aria-pressed="selectedKey === g.key ? 'true' : 'false'"
            class="hub-focus hub-chip"
            :class="selectedKey === g.key ? 'is-on' : ''"
          >
            <img v-if="g.flagCode" :src="flagSrc(g.flagCode)" alt="" class="h-3 w-4 rounded-[2px] object-cover" />
            <span v-else aria-hidden="true">{{ g.emoji }}</span>
            {{ g.label }}
          </button>
        </div>
      </div>

      <!-- Grupos -->
      <section v-for="group in visibleGroups" :key="group.key" class="mb-7 last:mb-0" :aria-labelledby="`hub-g-${group.key}`">
        <div class="mb-2.5 flex items-center gap-1.5">
          <img v-if="group.flagCode" :src="flagSrc(group.flagCode)" alt="" class="h-3.5 w-5 rounded-[2px] object-cover" />
          <span v-else class="text-sm" aria-hidden="true">{{ group.emoji }}</span>
          <h3 :id="`hub-g-${group.key}`" class="text-sm font-display font-bold text-white">{{ group.label }}</h3>
          <span class="text-[11px] text-slate-500">· {{ group.items.length }}</span>
        </div>

        <ul class="grid grid-cols-2 min-[400px]:grid-cols-3 sm:grid-cols-4 md:grid-cols-5 lg:grid-cols-4 xl:grid-cols-6 gap-2 sm:gap-2.5">
          <li v-for="c in group.items" :key="c.id">
            <component
              :is="c.status === 'live' ? 'RouterLink' : 'div'"
              :to="c.status === 'live' ? `/leagues/${c.slug}` : undefined"
              class="hub-focus hub-card group"
              :class="c.status === 'live' ? 'is-live' : 'is-soon'"
              :aria-label="[c.name, c.country, statusLabel(c)].filter(Boolean).join(', ')"
            >
              <div class="flex items-start justify-between">
                <div class="flex h-9 w-9 items-center justify-center rounded-lg border border-white/10 bg-white/5">
                  <img v-if="!brokenLogos[c.id]" :src="logo(c.id)" alt="" @error="onLogoError(c.id)"
                       class="h-6 w-6 object-contain" :class="c.status === 'live' ? '' : 'grayscale'" />
                  <span v-else class="text-[11px] font-extrabold text-slate-300" aria-hidden="true">{{ initials(c.short) }}</span>
                </div>
                <template v-if="c.status === 'live'">
                  <span v-if="statusState === 'loading' && !statusFor(c)" class="hub-skel mt-0.5 h-2 w-2 rounded-full" aria-hidden="true"></span>
                  <span v-else-if="statusFor(c)?.live" class="hub-live-dot mt-0.5" aria-hidden="true"></span>
                  <span v-else-if="statusFor(c)?.inSeason" class="mt-0.5 h-2 w-2 flex-none rounded-full bg-emerald-400/70" aria-hidden="true"></span>
                  <span v-else-if="statusFor(c) && !statusFor(c).unknown" class="mt-0.5 h-2 w-2 flex-none rounded-full bg-slate-600" aria-hidden="true"></span>
                </template>
              </div>

              <div class="mt-2 min-w-0" aria-hidden="true">
                <div class="font-display font-bold text-white text-[13px] leading-tight truncate">{{ c.short }}</div>
                <div class="text-[11px] truncate" :class="statusFor(c)?.live ? 'text-emerald-300 font-semibold' : 'text-slate-500'">
                  {{ statusFor(c)?.live ? 'En vivo' : c.country }}
                </div>
              </div>

              <span v-if="c.status !== 'live'" class="mt-1.5 self-start rounded-md border border-white/10 bg-white/5 px-1.5 py-0.5 text-[9px] font-semibold uppercase tracking-wide text-slate-500" aria-hidden="true">Pronto</span>
            </component>
          </li>
        </ul>
      </section>

      <p class="mt-8 text-center text-xs text-slate-500">
        ¿Falta tu torneo favorito? Estamos sumando más competiciones seguido.
      </p>
    </div>
  </div>
</template>

<style scoped>
.scrollbar-hide::-webkit-scrollbar { display: none; }
.scrollbar-hide { -ms-overflow-style: none; scrollbar-width: none; }

.hub-focus:focus-visible { outline: 2px solid #fbbf24; outline-offset: 2px; }

.hub-pill {
  display: inline-flex; align-items: center; gap: 6px; border-radius: 999px; padding: 2px 10px;
  font-size: 10px; font-weight: 700; text-transform: uppercase; letter-spacing: .08em;
  color: #cbd5e1; background: rgba(255,255,255,.05); border: 1px solid rgba(255,255,255,.1);
}
.hub-pill--live { color: #6ee7b7; background: rgba(16,185,129,.1); border-color: rgba(52,211,153,.3); }

.hub-live-dot { position: relative; display: inline-block; flex: none; width: 8px; height: 8px; border-radius: 50%; background: #34d399; }
.hub-live-dot::after { content: ''; position: absolute; inset: 0; border-radius: 50%; background: #34d399; animation: hub-ping 1.4s cubic-bezier(0, 0, .2, 1) infinite; }
@keyframes hub-ping { 75%, 100% { transform: scale(2.2); opacity: 0; } }

.hub-chip {
  flex: none; display: inline-flex; align-items: center; gap: 6px; min-height: 44px; padding: 0 14px; border-radius: 999px; white-space: nowrap;
  font-size: 12.5px; font-weight: 700; color: #94a3b8; background: rgba(15,23,42,.6); border: 1px solid rgba(255,255,255,.1);
  transition: color .15s ease, background-color .15s ease, border-color .15s ease;
}
.hub-chip:hover { color: #fff; }
.hub-chip.is-on { color: #6ee7b7; background: rgba(16,185,129,.15); border-color: rgba(52,211,153,.5); }

.hub-card {
  position: relative; display: flex; flex-direction: column; min-height: 88px; height: 100%; padding: 10px; border-radius: 14px;
  border: 1px solid rgba(255,255,255,.1); background: rgba(15,23,42,.6);
  transition: border-color .15s ease, background-color .15s ease, transform .15s ease;
}
.hub-card.is-live:hover { border-color: rgba(52,211,153,.4); background: rgba(15,23,42,.8); }
.hub-card.is-live:active { transform: scale(.97); }
.hub-card.is-soon { border-color: rgba(255,255,255,.05); background: rgba(15,23,42,.4); opacity: .7; }

.hub-skel { display: inline-block; background: linear-gradient(90deg, rgba(255,255,255,.06), rgba(255,255,255,.14), rgba(255,255,255,.06)); background-size: 200% 100%; animation: hub-shimmer 1.2s linear infinite; }
@keyframes hub-shimmer { from { background-position: 200% 0; } to { background-position: -200% 0; } }

@media (prefers-reduced-motion: reduce) {
  .hub-live-dot::after, .hub-skel { animation: none; }
  .hub-card, .hub-chip { transition: none; }
}
</style>
