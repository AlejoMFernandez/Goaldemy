<script setup>
/**
 * INICIO · COMPETENCIA — banner del evento de la semana + acceso a tu liga.
 * Se monta con una línea en Landing.vue (lazy). Trae sus propios datos.
 *  · Evento: sólo si hay uno activo (si no, no se dibuja nada).
 *  · Liga: sólo con la liga activa (VITE_LEAGUE_ENABLED + SQL aplicado).
 * Si no hay ninguna de las dos, el componente no ocupa lugar.
 * only="liga": sólo el acceso a la liga (lo usa el Ranking).
 */
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { RouterLink } from 'vue-router'
import { getActiveEvent, EVENTS_ENABLED } from '../../services/weekly-event'
import { getMyLeague, LEAGUE_ENABLED } from '../../services/league-week'
import { shortCountdown } from '../../services/social-hub'
import { tap } from '../../services/haptics'
import DivisionCrest from './DivisionCrest.vue'

const props = defineProps({
  only: { type: String, default: '' }, // '' | 'liga' | 'evento'
})
const ev = ref(null)
const league = ref(null)
const now = ref(Date.now())
let tick = 0

const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)
const evVars = computed(() => {
  const t = ev.value?.theme || {}
  return { '--ec': t.c, '--el': t.light, '--ed': t.dark, '--eb': t.bg }
})
const leagueLine = computed(() => {
  const l = league.value
  if (!l?.available) return ''
  if (!l.joined) return 'Jugá una partida para entrar a tu grupo'
  const me = l.me
  return me ? `Vas #${me.rank} de ${l.members.length} · ${nf(me.xp)} XP` : 'Ya estás en tu grupo'
})
const nextMs = computed(() => (ev.value?.milestones || []).find(m => !m.claimed) || null)

onMounted(async () => {
  const wantEv = EVENTS_ENABLED && props.only !== 'liga'
  const wantLg = LEAGUE_ENABLED && props.only !== 'evento'
  if (!wantEv && !wantLg) return
  tick = setInterval(() => { now.value = Date.now() }, 60000)
  const [e, l] = await Promise.all([
    wantEv ? getActiveEvent().catch(() => null) : null,
    wantLg ? getMyLeague().catch(() => null) : null,
  ])
  ev.value = e
  league.value = l?.available ? l : null
})
onUnmounted(() => clearInterval(tick))
</script>

<template>
  <div v-if="ev || league" class="hc flex flex-col gap-2.5">
    <RouterLink v-if="ev" to="/evento" class="hc-ev" :style="evVars" @click="tap" :aria-label="`Evento ${ev.name}: termina en ${shortCountdown(ev.endsAt, now)}`">
      <span class="hc-ev-rays" aria-hidden="true"></span>
      <span class="relative flex-1 min-w-0 flex flex-col gap-0.5">
        <span class="hc-kicker">EVENTO · TERMINA EN <b class="tabular-nums">{{ shortCountdown(ev.endsAt, now) }}</b></span>
        <span class="hc-ev-name truncate">{{ ev.name }}</span>
        <span class="text-[12px] text-white/80 truncate">
          {{ nf(ev.points) }} pts<template v-if="ev.rank"> · #{{ ev.rank }}</template><template v-if="nextMs"> · próximo premio a {{ nf(nextMs.points) }}</template>
        </span>
      </span>
      <span class="hc-go" aria-hidden="true"><svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 6l6 6-6 6"/></svg></span>
    </RouterLink>

    <RouterLink v-if="league" to="/liga" class="hc-lg" :style="{ '--dc': league.division.c }" @click="tap">
      <DivisionCrest :division="league.division.tier" :size="44" />
      <span class="flex-1 min-w-0 flex flex-col gap-0.5">
        <span class="hc-kicker hc-kicker-lg">LIGA · CIERRA EN <b class="tabular-nums">{{ shortCountdown(league.endsAt, now) }}</b></span>
        <span class="text-[15px] font-bold text-white truncate">División {{ league.division.name }}</span>
        <span class="text-[12px] text-slate-300 truncate">{{ leagueLine }}</span>
      </span>
      <span class="hc-go hc-go-lg" aria-hidden="true"><svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 6l6 6-6 6"/></svg></span>
    </RouterLink>
  </div>
</template>

<style scoped>
.hc-ev, .hc-lg {
  position: relative; overflow: hidden; display: flex; align-items: center; gap: 12px; min-height: 72px; padding: 12px 12px 12px 14px;
  border-radius: 20px; text-decoration: none; transition: transform .15s ease;
}
.hc-ev:active, .hc-lg:active { transform: scale(.985); }
.hc-ev {
  background: radial-gradient(90% 120% at 100% 0%, color-mix(in srgb, var(--ec) 45%, transparent), transparent 60%), linear-gradient(120deg, var(--ed), var(--eb));
  border: 1px solid color-mix(in srgb, var(--ec) 60%, transparent);
}
.hc-ev-rays {
  position: absolute; right: -60px; top: -60px; width: 180px; height: 180px; opacity: .3; pointer-events: none;
  background: repeating-conic-gradient(from 0deg, var(--el) 0 6deg, transparent 6deg 20deg);
  mask: radial-gradient(circle, #000, transparent 65%); -webkit-mask: radial-gradient(circle, #000, transparent 65%);
  animation: hc-spin 30s linear infinite;
}
.hc-kicker { font-family: var(--font-bug, var(--font-shout)); font-weight: 800; letter-spacing: 1px; font-size: 11px; color: var(--el, #cbd5e1); }
.hc-kicker b { color: #fff; }
.hc-kicker-lg { color: #94a3b8; }
.hc-ev-name { font-family: var(--font-display); font-weight: 800; font-size: 19px; line-height: 1.1; color: #fff; }
.hc-lg {
  background: linear-gradient(90deg, color-mix(in srgb, var(--dc) 16%, transparent), rgba(255,255,255,0.02) 70%);
  border: 1px solid color-mix(in srgb, var(--dc) 40%, transparent);
}
.hc-go { position: relative; width: 36px; height: 36px; flex-shrink: 0; display: grid; place-items: center; border-radius: 12px; background: rgba(0,0,0,0.28); color: #fff; }
.hc-go-lg { background: rgba(255,255,255,0.06); }
@keyframes hc-spin { to { transform: rotate(360deg); } }
@media (prefers-reduced-motion: reduce) {
  .hc-ev-rays { animation: none; }
  .hc-ev, .hc-lg { transition: none; }
}
</style>
