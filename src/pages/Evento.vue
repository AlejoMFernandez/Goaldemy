<script setup>
/**
 * EVENTO SEMANAL (/evento) — mobile-first.
 *
 *  · Portada del evento con su color, bajada y cuenta regresiva.
 *  · En qué juegos rinde más (×2) y cuánto valen los demás.
 *  · Camino de hitos: barra de progreso con premios (Fichas y, al final, el
 *    exclusivo del evento). Cada hito alcanzado se cobra con un toque: lo valida
 *    y lo entrega el servidor (claim_event_milestone).
 *  · Ranking del evento (top 50) con los cosméticos de cada jugador y tu puesto.
 * Sin evento activo: un cartel chico y vuelta al inicio.
 */
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { RouterLink } from 'vue-router'
import { getActiveEvent, claimEventMilestone, EVENT_CLAIM_ERRORS } from '../services/weekly-event'
import { withCosmetics, shortCountdown, initialOf, publicName } from '../services/social-hub'
import { friendlyNameForSlug, gameRouteForSlug } from '../services/games'
import { scheduleCosmeticCheck } from '../services/cosmetics'
import { pushSuccessToast, pushErrorToast } from '../stores/notifications'
import { tap, success, error as hapticError } from '../services/haptics'
import { loadShellStats } from '../components/shell/shell-state'
import UserAvatar from '../components/common/UserAvatar.vue'
import CosmeticTitle from '../components/rewards/CosmeticTitle.vue'
import CurrencyIcon from '../components/shop/CurrencyIcon.vue'

const loading = ref(true)
const ev = ref(null)
const board = ref([])
const claiming = ref(-1)
const now = ref(Date.now())
let tick = 0

const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)
const mult = (n) => '×' + String(Number(n)).replace('.', ',')
const countdown = computed(() => (ev.value ? shortCountdown(ev.value.endsAt, now.value) : ''))
const games = computed(() => (ev.value?.games || []).map(slug => ({ slug, name: friendlyNameForSlug(slug), to: `${gameRouteForSlug(slug)}?mode=challenge` })))
const maxPts = computed(() => Math.max(1, ...(ev.value?.milestones || []).map(m => m.points)))
const pct = computed(() => Math.min(100, Math.round(((ev.value?.points || 0) / maxPts.value) * 100)))
const nextMs = computed(() => (ev.value?.milestones || []).find(m => !m.reached) || null)
const vars = computed(() => {
  const t = ev.value?.theme || {}
  return { '--ec': t.c, '--el': t.light, '--ed': t.dark, '--eb': t.bg }
})

async function load(force = false) {
  try {
    const e = await getActiveEvent({ force })
    ev.value = e
    if (e) {
      const base = e.board.map(r => ({ ...r, display_name: publicName(r) }))
      board.value = base
      board.value = await withCosmetics(base)
    }
  } finally { loading.value = false }
}

async function claim(m) {
  if (claiming.value >= 0 || !ev.value) return
  tap()
  claiming.value = m.index
  try {
    const res = await claimEventMilestone(ev.value.id, m.index)
    if (res.ok) {
      success()
      pushSuccessToast(res.cosmetic ? `¡Ganaste "${res.cosmetic.name}"!` : `+${nf(res.fichas)} Fichas`)
      if (res.cosmetic) scheduleCosmeticCheck(400) // la carta del exclusivo sale con la escena de siempre
      await Promise.all([load(true), loadShellStats(true)])
    } else {
      hapticError()
      pushErrorToast(EVENT_CLAIM_ERRORS[res.error] || 'No se pudo cobrar el premio')
      if (res.error === 'already_claimed') load(true)
    }
  } finally { claiming.value = -1 }
}

onMounted(() => {
  load()
  tick = setInterval(() => { now.value = Date.now() }, 30000)
})
onUnmounted(() => clearInterval(tick))
</script>

<template>
  <section class="ev max-w-xl mx-auto -mt-4 lg:mt-0 pb-6" :style="vars">
    <div v-if="loading" class="flex flex-col gap-3" aria-busy="true">
      <div class="h-[180px] rounded-3xl bg-white/5 animate-pulse"></div>
      <div class="h-[120px] rounded-3xl bg-white/5 animate-pulse"></div>
    </div>

    <div v-else-if="!ev" class="ev-empty">
      <p class="m-0 font-display font-bold text-lg text-white">No hay evento esta semana</p>
      <p class="m-0 text-[13px] text-slate-400">Cuando arranque uno lo vas a ver en el inicio.</p>
      <RouterLink to="/" class="ev-ghost" @click="tap">Volver al inicio</RouterLink>
    </div>

    <template v-else>
      <!-- Portada -->
      <header class="ev-hero">
        <span class="ev-hero-rays" aria-hidden="true"></span>
        <RouterLink to="/" class="ev-back" aria-label="Volver" @click="tap">
          <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg>
        </RouterLink>
        <span class="ev-kicker">EVENTO DE LA SEMANA</span>
        <h1 class="ev-h">{{ ev.name }}</h1>
        <p v-if="ev.tagline" class="ev-tag">{{ ev.tagline }}</p>
        <span class="ev-ends" :aria-label="`Termina en ${countdown}`">
          <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" aria-hidden="true"><circle cx="12" cy="13" r="8"/><path d="M12 9v4l3 2"/></svg>
          Termina en <b class="tabular-nums">{{ countdown }}</b>
        </span>
        <div class="ev-me">
          <span class="flex flex-col">
            <span class="ev-me-n tabular-nums">{{ nf(ev.points) }}</span>
            <span class="ev-me-l">puntos de evento</span>
          </span>
          <span v-if="ev.rank" class="flex flex-col items-end">
            <span class="ev-me-n tabular-nums">#{{ ev.rank }}</span>
            <span class="ev-me-l">de {{ nf(ev.participants) }}</span>
          </span>
        </div>
      </header>

      <!-- Juegos con bonus -->
      <section class="ev-card" aria-labelledby="ev-games-h">
        <h2 id="ev-games-h" class="ev-h2">Dónde rinde más</h2>
        <div v-if="games.length" class="ev-games">
          <RouterLink v-for="g in games" :key="g.slug" :to="g.to" class="ev-game" @click="tap">
            <span class="ev-mult">{{ mult(ev.bonus) }}</span><span class="truncate">{{ g.name }}</span>
          </RouterLink>
        </div>
        <p class="m-0 mt-2 text-[12px] text-slate-400">
          <template v-if="games.length">Cada XP en estos juegos vale {{ mult(ev.bonus) }} en el evento. <template v-if="ev.base > 0">El resto suma {{ mult(ev.base) }}.</template><template v-else>Los demás juegos no suman.</template></template>
          <template v-else>Esta semana todos los juegos valen {{ mult(ev.base) }}.</template>
          Los puntos de evento no cambian tu XP.
        </p>
      </section>

      <!-- Hitos -->
      <section class="ev-card" aria-labelledby="ev-ms-h">
        <div class="flex items-baseline justify-between gap-2">
          <h2 id="ev-ms-h" class="ev-h2">Premios</h2>
          <span v-if="nextMs" class="text-[12px] text-slate-300">Próximo en <b class="text-white tabular-nums">{{ nf(nextMs.points - ev.points) }}</b> pts</span>
        </div>
        <div class="ev-bar" role="progressbar" :aria-valuenow="ev.points" aria-valuemin="0" :aria-valuemax="maxPts" aria-label="Progreso del evento">
          <span class="ev-bar-fill" :style="{ width: pct + '%' }"></span>
          <span v-for="m in ev.milestones" :key="m.index" class="ev-bar-dot" :class="{ on: m.reached }" :style="{ left: Math.round(m.points / maxPts * 100) + '%' }"></span>
        </div>
        <ol class="flex flex-col gap-2 mt-3">
          <li v-for="m in ev.milestones" :key="m.index" class="ev-ms" :class="{ reached: m.reached, claimed: m.claimed, excl: m.cosmetic }">
            <span class="ev-ms-pts tabular-nums">{{ nf(m.points) }}</span>
            <span class="flex-1 min-w-0 flex flex-wrap items-center gap-1.5">
              <span v-if="m.fichas" class="ev-ms-f"><CurrencyIcon type="fichas" :size="14" />{{ nf(m.fichas) }}</span>
              <template v-if="m.cosmetic && ev.exclusive && ev.exclusive.code === m.cosmetic">
                <span class="ev-excl-l">EXCLUSIVO</span>
                <CosmeticTitle :text="ev.exclusive.name" :rarity="ev.exclusive.rarity" :size="11" />
              </template>
            </span>
            <span v-if="m.claimed" class="ev-ms-done" aria-label="Cobrado">
              <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>
            </span>
            <button v-else-if="m.reached" type="button" class="ev-claim" :disabled="claiming >= 0" @click="claim(m)">
              {{ claiming === m.index ? '…' : 'COBRAR' }}
            </button>
            <span v-else class="ev-ms-lock">{{ nf(m.points - ev.points) }} pts</span>
          </li>
        </ol>
      </section>

      <!-- Ranking -->
      <section class="ev-card" aria-labelledby="ev-rk-h">
        <h2 id="ev-rk-h" class="ev-h2">Ranking del evento</h2>
        <p v-if="!board.length" class="m-0 mt-2 text-[13px] text-slate-400">Todavía nadie sumó puntos. Arrancá vos.</p>
        <ol v-else class="flex flex-col gap-1.5 mt-2">
          <li v-for="(r, i) in board" :key="r.user_id" class="ev-in" :style="{ animationDelay: Math.min(i, 12) * 28 + 'ms' }">
            <RouterLink :to="'/u/' + r.user_id" class="ev-row" :class="{ me: r.is_me, top: r.rank <= 3 }">
              <span class="ev-pos" :class="'p' + r.rank">{{ r.rank }}</span>
              <UserAvatar :size="34" :avatar-url="r.avatar_url || ''" :initial="initialOf(r.display_name)"
                :frame-key="r.cos?.frameKey || 'none'" :icon-glyph="r.cos?.iconGlyph || ''" :icon-bg="r.cos?.iconBg || 'emerald'" :glow="false"
                :level="r.cos?.frameLevel ?? null" :streak="r.cos?.dailyStreak || 0" />
              <span class="flex-1 min-w-0 flex flex-col gap-0.5">
                <span class="text-sm font-bold text-white truncate">{{ r.is_me ? 'Vos' : r.display_name }}</span>
                <CosmeticTitle v-if="r.cos?.titleText" class="self-start" :text="r.cos.titleText" :rarity="r.cos.titleRarity" :premium="r.cos.titlePremium" :size="9" />
              </span>
              <span class="font-display font-bold text-[13px] text-slate-100 tabular-nums">{{ nf(r.points) }}</span>
            </RouterLink>
          </li>
        </ol>
        <p v-if="ev.rank && ev.rank > 50" class="m-0 mt-2 text-[12px] text-slate-400 text-center">Vos estás #{{ ev.rank }} con {{ nf(ev.points) }} puntos.</p>
      </section>
    </template>
  </section>
</template>

<style scoped>
.ev { position: relative; display: flex; flex-direction: column; gap: 12px; }
.ev-empty { margin-top: 24px; padding: 24px; border-radius: 22px; text-align: center; display: flex; flex-direction: column; align-items: center; gap: 8px; background: rgba(255,255,255,0.03); border: 1px solid rgba(255,255,255,0.08); }
.ev-ghost { min-height: 44px; padding: 0 18px; display: inline-flex; align-items: center; border-radius: 12px; border: 1px solid rgba(255,255,255,0.15); color: #e2e8f0; font-weight: 700; font-size: 14px; text-decoration: none; }
.ev-hero {
  position: relative; overflow: hidden; padding: 16px 16px 14px; border-radius: 26px; display: flex; flex-direction: column; gap: 4px;
  background: radial-gradient(120% 90% at 85% 0%, color-mix(in srgb, var(--ec) 45%, transparent), transparent 60%), linear-gradient(160deg, var(--ed), var(--eb));
  border: 1px solid color-mix(in srgb, var(--ec) 55%, transparent);
}
.ev-hero-rays {
  position: absolute; right: -80px; top: -80px; width: 260px; height: 260px; pointer-events: none; opacity: .3;
  background: repeating-conic-gradient(from 0deg, var(--el) 0 6deg, transparent 6deg 20deg);
  mask: radial-gradient(circle, #000, transparent 65%); -webkit-mask: radial-gradient(circle, #000, transparent 65%);
  animation: ev-spin 30s linear infinite;
}
.ev-back { position: relative; width: 44px; height: 44px; display: grid; place-items: center; border-radius: 14px; color: #fff; background: rgba(0,0,0,0.25); margin-bottom: 6px; }
.ev-kicker { position: relative; font-family: var(--font-bug, var(--font-shout)); font-weight: 800; letter-spacing: 1.5px; font-size: 11px; color: var(--el); }
.ev-h { position: relative; margin: 0; font-family: var(--font-display); font-weight: 800; font-size: 28px; line-height: 1.05; color: #fff; }
.ev-tag { position: relative; margin: 0; font-size: 13px; color: color-mix(in srgb, var(--el) 80%, #fff); }
.ev-ends { position: relative; display: inline-flex; align-items: center; gap: 4px; margin-top: 4px; font-size: 12px; color: #e2e8f0; }
.ev-ends b { font-family: var(--font-shout); font-size: 15px; color: #fff; }
.ev-me { position: relative; display: flex; justify-content: space-between; align-items: flex-end; margin-top: 10px; padding: 10px 12px; border-radius: 16px; background: rgba(0,0,0,0.28); }
.ev-me-n { font-family: var(--font-shout); font-weight: 800; font-size: 26px; line-height: 1; color: #fff; }
.ev-me-l { font-size: 11px; color: #cbd5e1; }
.ev-card { padding: 14px; border-radius: 22px; background: rgba(255,255,255,0.03); border: 1px solid rgba(255,255,255,0.08); }
.ev-h2 { margin: 0; font-family: var(--font-display); font-weight: 700; font-size: 17px; color: #fff; }
.ev-games { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 10px; }
.ev-game {
  min-height: 44px; max-width: 100%; padding: 0 12px 0 6px; display: inline-flex; align-items: center; gap: 8px; border-radius: 12px; text-decoration: none;
  background: color-mix(in srgb, var(--ec) 14%, transparent); border: 1px solid color-mix(in srgb, var(--ec) 45%, transparent); color: #fff; font-weight: 700; font-size: 13px;
}
.ev-mult { padding: 3px 7px; border-radius: 8px; background: var(--ec); color: #0b1220; font-family: var(--font-shout); font-weight: 800; font-size: 15px; }
.ev-bar { position: relative; height: 12px; margin: 12px 7px 0; border-radius: 99px; background: rgba(255,255,255,0.08); }
.ev-bar-fill { position: absolute; inset: 0 auto 0 0; border-radius: 99px; background: linear-gradient(90deg, var(--ed), var(--ec), var(--el)); transition: width .8s cubic-bezier(.2,.9,.3,1); }
.ev-bar-dot { position: absolute; top: 50%; width: 14px; height: 14px; margin: -7px 0 0 -7px; border-radius: 99px; background: #1e293b; border: 2px solid rgba(255,255,255,0.3); }
.ev-bar-dot.on { background: var(--el); border-color: #fff; box-shadow: 0 0 10px var(--ec); }
.ev-ms { display: flex; align-items: center; gap: 10px; min-height: 52px; padding: 0 10px; border-radius: 14px; background: rgba(255,255,255,0.03); border: 1px solid rgba(255,255,255,0.06); }
.ev-ms.reached:not(.claimed) { border-color: color-mix(in srgb, var(--ec) 60%, transparent); background: color-mix(in srgb, var(--ec) 10%, transparent); }
.ev-ms.excl { border-color: rgba(251,191,36,0.35); }
.ev-ms-pts { width: 54px; font-family: var(--font-shout); font-weight: 800; font-size: 17px; color: #94a3b8; }
.ev-ms.reached .ev-ms-pts { color: #fff; }
.ev-ms-f { display: inline-flex; align-items: center; gap: 4px; font-weight: 800; font-size: 13px; color: #a7f3d0; }
.ev-excl-l { padding: 2px 6px; border-radius: 6px; background: rgba(251,191,36,0.16); color: #fde68a; font-size: 9.5px; font-weight: 800; letter-spacing: .8px; }
.ev-claim {
  min-height: 44px; min-width: 88px; padding: 0 12px; border-radius: 12px; background: linear-gradient(180deg, #fcd34d, #f59e0b); box-shadow: 0 3px 0 #b45309;
  color: #1c1206; font-family: var(--font-shout); font-weight: 800; font-size: 17px; animation: ev-pulse 1.6s ease-in-out infinite;
}
.ev-claim:disabled { opacity: .6; animation: none; }
.ev-claim:active { transform: translateY(2px); box-shadow: 0 1px 0 #b45309; }
.ev-ms-done { width: 34px; height: 34px; border-radius: 99px; display: grid; place-items: center; background: rgba(16,185,129,0.2); color: #6ee7b7; }
.ev-ms-lock { font-size: 12px; color: #64748b; white-space: nowrap; }
.ev-row { display: flex; align-items: center; gap: 10px; min-height: 50px; padding: 0 12px 0 8px; border-radius: 14px; text-decoration: none; background: rgba(255,255,255,0.03); border: 1px solid rgba(255,255,255,0.06); }
.ev-row.me { background: rgba(59,130,246,0.16); border-color: rgba(147,197,253,0.5); }
.ev-pos { width: 26px; text-align: center; font-family: var(--font-shout); font-weight: 800; font-size: 17px; color: #64748b; }
.ev-pos.p1 { color: #fbbf24; } .ev-pos.p2 { color: #e2e8f0; } .ev-pos.p3 { color: #fb923c; }
.ev-in { animation: ev-in .3s cubic-bezier(.2,.8,.2,1) both; }
@keyframes ev-in { from { opacity: 0; transform: translateY(6px); } to { opacity: 1; transform: none; } }
@keyframes ev-spin { to { transform: rotate(360deg); } }
@keyframes ev-pulse { 50% { transform: scale(1.04); } }
@media (prefers-reduced-motion: reduce) {
  .ev-hero-rays, .ev-claim, .ev-in { animation: none; }
  .ev-bar-fill { transition: none; }
}
</style>
