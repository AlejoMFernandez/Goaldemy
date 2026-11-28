<script setup>
/**
 * RESULTADO DE LA SEMANA ANTERIOR (liga semanal) — se muestra una sola vez al
 * entrar a /liga después del cierre.
 *
 * Secuencia: "Semana cerrada" → tu puesto → el escudo viejo sale y entra el nuevo
 * (sube desde abajo si ascendiste, cae desde arriba si descendiste, late si te
 * quedaste) → Fichas ganadas contando → si saliste 1.°, la carta del título
 * exclusivo con RarityReveal.
 * Con prefers-reduced-motion todo aparece directo, sin movimiento.
 * Todo lo que se muestra viene del servidor (get_my_league → last_result): acá
 * no se calcula ni se entrega nada.
 */
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import DivisionCrest from './DivisionCrest.vue'
import RarityReveal from './RarityReveal.vue'
import CurrencyIcon from '../shop/CurrencyIcon.vue'
import { divisionOf } from '../../services/league-week'
import { prizeFromCosmetic } from '../../services/prize-card'
import { success, heavy, tap } from '../../services/haptics'

const props = defineProps({
  result: { type: Object, required: true },
})
const emit = defineEmits(['close'])

const reduce = typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)')?.matches
const step = ref(reduce ? 4 : 0) // 0 intro · 1 puesto · 2 escudo · 3 fichas · 4 todo
const fichasShown = ref(reduce ? Number(props.result.prize_fichas) || 0 : 0)
const timers = []

const oldDiv = computed(() => divisionOf(props.result.division))
const newDiv = computed(() => divisionOf(props.result.new_division || props.result.division))
const outcome = computed(() => props.result.outcome || 'stay')
const headline = computed(() => {
  if (props.result.rank === 1) return '¡Campeón de la semana!'
  if (outcome.value === 'up') return `¡Subiste a ${newDiv.value.name}!`
  if (outcome.value === 'down') return `Bajaste a ${newDiv.value.name}`
  return `Seguís en ${newDiv.value.name}`
})
const sub = computed(() => {
  if (outcome.value === 'down') return 'Esta semana se recupera. Jugá todos los días y volvé a subir.'
  if (outcome.value === 'up') return 'Grupo nuevo, rivales nuevos. Arrancá fuerte.'
  return 'Metete en el top 5 para subir de división.'
})
const prize = computed(() => props.result.cosmetic ? prizeFromCosmetic(props.result.cosmetic) : null)
const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)

function countFichas() {
  const target = Number(props.result.prize_fichas) || 0
  if (!target) return
  const t0 = performance.now(); const dur = 900
  const tick = (t) => {
    const k = Math.min(1, (t - t0) / dur)
    fichasShown.value = Math.round(target * (1 - Math.pow(1 - k, 3)))
    if (k < 1) requestAnimationFrame(tick)
  }
  requestAnimationFrame(tick)
}

onMounted(() => {
  if (reduce) { if (outcome.value === 'up') success(); return }
  timers.push(setTimeout(() => { step.value = 1 }, 450))
  timers.push(setTimeout(() => { step.value = 2; outcome.value === 'up' ? heavy() : tap() }, 1200))
  timers.push(setTimeout(() => { step.value = 3; countFichas(); success() }, 2300))
  timers.push(setTimeout(() => { step.value = 4 }, 3300))
})
onBeforeUnmount(() => timers.forEach(clearTimeout))

function close() { tap(); emit('close') }
</script>

<template>
  <Teleport to="body">
  <div class="lro" role="dialog" aria-modal="true" aria-labelledby="lro-title" :style="{ '--dc': newDiv.c, '--dl': newDiv.light }">
    <div class="lro-rays" aria-hidden="true"></div>
    <div class="lro-card">
      <span class="lro-kicker" :class="{ on: step >= 0 }">SEMANA CERRADA</span>

      <div class="lro-crest" :class="['o-' + outcome, { on: step >= 2 }]">
        <DivisionCrest v-if="step < 2 && outcome !== 'stay'" :division="oldDiv.tier" :size="prize ? 96 : 120" class="lro-old" />
        <DivisionCrest v-else :division="newDiv.tier" :size="prize ? 96 : 120" class="lro-new" />
        <span v-if="outcome !== 'stay' && step >= 2" class="lro-arrow" :class="outcome" aria-hidden="true">
          <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path :d="outcome === 'up' ? 'M6 14l6-6 6 6' : 'M6 10l6 6 6-6'" /></svg>
        </span>
      </div>

      <h2 id="lro-title" class="lro-h" :class="{ on: step >= 2 }">{{ headline }}</h2>
      <p class="lro-rank" :class="{ on: step >= 1 }">
        Terminaste <b>{{ result.rank }}.°</b><template v-if="result.group_size"> de {{ result.group_size }}</template> en {{ oldDiv.name }}
        <template v-if="result.xp != null"> · {{ nf(result.xp) }} XP</template>
      </p>
      <p class="lro-sub" :class="{ on: step >= 2 }">{{ sub }}</p>

      <div v-if="result.prize_fichas > 0" class="lro-fichas" :class="{ on: step >= 3 }" aria-live="polite">
        <CurrencyIcon type="fichas" :size="28" />
        <span class="tabular-nums">+{{ nf(fichasShown) }}</span>
        <span class="lro-fichas-l">Fichas</span>
      </div>

      <div v-if="prize && step >= 4" class="lro-prize">
        <span class="lro-prize-l">Título exclusivo</span>
        <RarityReveal :prize="prize" :size="132" compact />
      </div>

      <button type="button" class="lro-btn" :class="{ on: step >= 3 }" @click="close">¡VAMOS!</button>
    </div>
  </div>
  </Teleport>
</template>

<style scoped>
.lro {
  position: fixed; inset: 0; z-index: 64; display: grid; place-items: center; overflow-y: auto;
  padding: calc(env(safe-area-inset-top, 0px) + 16px) 16px calc(env(safe-area-inset-bottom, 0px) + 16px);
  background: radial-gradient(70% 50% at 50% 35%, color-mix(in srgb, var(--dc) 28%, transparent), transparent 70%), rgba(2, 6, 23, 0.94);
  animation: lro-fade .3s ease both;
}
.lro-rays {
  position: absolute; left: 50%; top: 32%; width: 640px; height: 640px; margin: -320px 0 0 -320px; pointer-events: none; opacity: .35;
  background: repeating-conic-gradient(from 0deg, color-mix(in srgb, var(--dc) 40%, transparent) 0 8deg, transparent 8deg 22deg);
  mask: radial-gradient(circle, #000 0, transparent 60%); -webkit-mask: radial-gradient(circle, #000 0, transparent 60%);
  animation: lro-spin 24s linear infinite;
}
.lro-card { position: relative; width: 100%; max-width: 360px; display: flex; flex-direction: column; align-items: center; text-align: center; gap: 10px; }
.lro-kicker { font-family: var(--font-bug, var(--font-shout)); font-weight: 800; letter-spacing: 2px; font-size: 13px; color: var(--dl); }
.lro-crest { position: relative; min-height: 110px; display: grid; place-items: center; margin: 6px 0; }
.lro-old { animation: lro-pop .5s cubic-bezier(.34,1.4,.64,1) both; }
.lro-crest.on.o-up .lro-new { animation: lro-up .7s cubic-bezier(.2,1.2,.4,1) both; }
.lro-crest.on.o-down .lro-new { animation: lro-down .7s cubic-bezier(.3,1.1,.5,1) both; }
.lro-crest.on.o-stay .lro-new { animation: lro-beat .8s ease both; }
.lro-arrow {
  position: absolute; right: -14px; top: 10px; width: 36px; height: 36px; border-radius: 999px; display: grid; place-items: center;
  animation: lro-pop .4s .3s cubic-bezier(.34,1.5,.64,1) both;
}
.lro-arrow.up { background: #10b981; color: #022c22; box-shadow: 0 0 18px #10b98199; }
.lro-arrow.down { background: #f43f5e; color: #2a0711; box-shadow: 0 0 18px #f43f5e88; }
.lro-h { margin: 0; font-family: var(--font-display); font-weight: 800; font-size: 26px; line-height: 1.1; color: #fff; }
.lro-rank { margin: 0; font-size: 15px; color: #cbd5e1; }
.lro-rank b { color: #fff; font-family: var(--font-shout); font-size: 20px; }
.lro-sub { margin: 0; font-size: 13px; color: #94a3b8; max-width: 300px; }
.lro-fichas {
  display: inline-flex; align-items: center; gap: 8px; padding: 8px 16px; border-radius: 999px;
  background: rgba(16, 185, 129, 0.14); border: 1px solid rgba(110, 231, 183, 0.45);
  font-family: var(--font-bug, var(--font-shout)); font-weight: 800; font-size: 26px; color: #a7f3d0;
}
.lro-fichas-l { font-size: 15px; color: #6ee7b7; }
.lro-prize { display: flex; flex-direction: column; align-items: center; gap: 6px; animation: lro-fade .3s ease both; }
.lro-prize-l { font-size: 11px; font-weight: 800; letter-spacing: 1px; text-transform: uppercase; color: #fde68a; }
.lro-btn {
  margin-top: 8px; min-height: 52px; width: 100%; max-width: 280px; border-radius: 16px;
  background: linear-gradient(180deg, #fcd34d, #f59e0b); box-shadow: 0 4px 0 #b45309; color: #1c1206;
  font-family: var(--font-shout); font-weight: 800; font-size: 22px;
}
.lro-btn:active { transform: translateY(3px); box-shadow: 0 1px 0 #b45309; }
/* Entradas escalonadas */
.lro-kicker, .lro-h, .lro-rank, .lro-sub, .lro-fichas, .lro-btn { opacity: 0; transform: translateY(8px); transition: opacity .35s ease, transform .35s ease; }
.lro-kicker.on, .lro-h.on, .lro-rank.on, .lro-sub.on, .lro-fichas.on, .lro-btn.on { opacity: 1; transform: none; }
@keyframes lro-fade { from { opacity: 0 } to { opacity: 1 } }
@keyframes lro-spin { to { transform: rotate(360deg) } }
@keyframes lro-pop { from { opacity: 0; transform: scale(.6) } to { opacity: 1; transform: none } }
@keyframes lro-up { from { opacity: 0; transform: translateY(60px) scale(.8) } to { opacity: 1; transform: none } }
@keyframes lro-down { from { opacity: 0; transform: translateY(-60px) scale(1.1) } to { opacity: 1; transform: none } }
@keyframes lro-beat { 0% { transform: scale(1) } 40% { transform: scale(1.08) } 100% { transform: scale(1) } }
@media (prefers-reduced-motion: reduce) {
  .lro, .lro-rays, .lro-old, .lro-new, .lro-arrow, .lro-prize { animation: none !important; }
  .lro-kicker, .lro-h, .lro-rank, .lro-sub, .lro-fichas, .lro-btn { transition: none; opacity: 1; transform: none; }
}
</style>
