<script setup>
/**
 * APERTURA DEL COFRE — pantalla completa.
 *
 *  1. El cofre tiembla mientras el servidor sortea (open_chest). Cuando llega el
 *     resultado, el brillo de la ranura toma el color de la rareza y el temblor
 *     dura más cuanto más rara (común 0,6 s → legendaria 1,8 s).
 *  2. La tapa salta y aparece la carta con RarityReveal (la escena por rareza de
 *     siempre). Si es repetida, la carta sale y abajo se ve "+N Fichas".
 * Con prefers-reduced-motion se salta el temblor y la carta aparece directo.
 * El resultado lo decide el servidor: este componente sólo lo muestra.
 */
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import ChestArt from './ChestArt.vue'
import RarityReveal from './RarityReveal.vue'
import CurrencyIcon from '../shop/CurrencyIcon.vue'
import { rarityOf } from '../../services/rarity'
import { prizeFromCosmetic } from '../../services/prize-card'
import { tap, heavy, success } from '../../services/haptics'

const props = defineProps({
  // Promesa del open_chest en curso (resuelve a la respuesta de la RPC).
  request: { type: Object, required: true },
  currency: { type: String, default: 'fichas' },
  canRepeat: { type: Boolean, default: false },
})
const emit = defineEmits(['done', 'again', 'failed'])

const reduce = typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)')?.matches
const SHAKE_MS = { common: 600, rare: 1000, epic: 1400, legendary: 1800 }
const LABEL = { common: 'Común', rare: 'Rara', epic: 'Épica', legendary: 'Legendaria' }

const phase = ref('shake') // shake → open → card
const res = ref(null)
const timers = []
const rar = computed(() => res.value?.rarity || '')
// Sin pieza (rareza sin piezas en el pool): no hay carta, sólo las Fichas.
const prize = computed(() => (res.value?.cosmetic ? prizeFromCosmetic(res.value.cosmetic) : null))
const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)
const pityLeft = computed(() => res.value ? Math.max(1, (res.value.pity_at || 30) - (res.value.since_legendary || 0)) : null)

onMounted(async () => {
  const t0 = performance.now()
  let r
  try { r = await props.request } catch (e) { r = { ok: false, error: e?.message || 'error' } }
  if (!r?.ok) { emit('failed', r); return }
  res.value = r
  if (reduce) { phase.value = 'card'; success(); return }
  const elapsed = performance.now() - t0
  const wait = Math.max(0, (SHAKE_MS[r.rarity] || 600) - Math.min(elapsed, 400))
  timers.push(setTimeout(() => {
    phase.value = 'open'
    r.rarity === 'legendary' || r.rarity === 'epic' ? heavy() : tap()
    timers.push(setTimeout(() => { phase.value = 'card' }, 420))
  }, wait))
})
onBeforeUnmount(() => timers.forEach(clearTimeout))

function done() { tap(); emit('done', res.value) }
function again() { tap(); emit('again', res.value) }
</script>

<template>
  <Teleport to="body">
    <div class="cho" role="dialog" aria-modal="true" aria-label="Abriendo cofre" :style="rar ? { '--rc': rarityOf(rar).c } : null">
      <div class="cho-stage">
        <div v-if="phase !== 'card'" class="cho-chest">
          <ChestArt :size="180" :rarity="rar" :state="phase === 'open' ? 'open' : 'shake'" />
          <p class="cho-hint" aria-live="polite">{{ rar ? '¡Ahí viene!' : 'Abriendo…' }}</p>
        </div>

        <div v-else class="cho-card">
          <!-- La rareza ya la canta RarityReveal; arriba sólo avisamos si fue por garantía. -->
          <span v-if="res.pity" class="cho-rar" :style="{ color: rarityOf(rar).c }">GARANTÍA LEGENDARIA</span>
          <span v-else class="sr-only">{{ LABEL[rar] || '' }}</span>
          <RarityReveal v-if="prize" :prize="prize" :size="200" />
          <span v-else class="cho-coins" aria-hidden="true"><CurrencyIcon type="fichas" :size="96" /></span>
          <p v-if="res.cosmetic" class="cho-name">{{ res.cosmetic.name }}</p>
          <p v-if="res.duplicate" class="cho-dup">
            <template v-if="res.cosmetic">Ya la tenías:</template><template v-else>Premio:</template>
            <span class="inline-flex items-center gap-1 font-extrabold text-emerald-200"><CurrencyIcon type="fichas" :size="16" />+{{ nf(res.fichas_refund) }} Fichas</span>
          </p>
          <p v-else class="cho-new">¡Pieza nueva! Ya está en tu Colección.</p>
          <p class="cho-pity">Legendaria asegurada en {{ pityLeft }} {{ pityLeft === 1 ? 'cofre' : 'cofres' }} como máximo</p>
          <div class="cho-btns">
            <button v-if="canRepeat" type="button" class="cho-again" @click="again">
              ABRIR OTRO <CurrencyIcon :type="currency" :size="16" />
            </button>
            <button type="button" class="cho-ok" @click="done">LISTO</button>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.cho {
  position: fixed; inset: 0; z-index: 64; display: grid; place-items: center; overflow-y: auto;
  padding: calc(env(safe-area-inset-top, 0px) + 16px) 16px calc(env(safe-area-inset-bottom, 0px) + 16px);
  background: radial-gradient(60% 45% at 50% 40%, color-mix(in srgb, var(--rc, #94a3b8) 30%, transparent), transparent 70%), rgba(2, 6, 23, 0.97);
  transition: background .4s ease; animation: cho-fade .25s ease both;
}
.cho-stage { width: 100%; max-width: 360px; display: flex; flex-direction: column; align-items: center; }
.cho-chest { display: flex; flex-direction: column; align-items: center; gap: 14px; }
.cho-hint { margin: 0; font-family: var(--font-shout); font-weight: 800; font-size: 22px; color: #e2e8f0; letter-spacing: .5px; }
.cho-card { display: flex; flex-direction: column; align-items: center; gap: 8px; text-align: center; animation: cho-fade .25s ease both; }
.cho-rar { font-family: var(--font-bug, var(--font-shout)); font-weight: 800; letter-spacing: 2px; font-size: 14px; text-transform: uppercase; }
.cho-name { margin: 0; font-family: var(--font-display); font-weight: 800; font-size: 22px; color: #fff; }
.cho-dup, .cho-new { margin: 0; font-size: 14px; color: #cbd5e1; display: flex; align-items: center; gap: 6px; flex-wrap: wrap; justify-content: center; }
.cho-coins { display: grid; place-items: center; width: 200px; height: 200px; filter: drop-shadow(0 0 24px rgba(16,185,129,.5)); }
.cho-pity { margin: 0; font-size: 12px; color: #94a3b8; }
.cho-btns { width: 100%; display: flex; flex-direction: column; gap: 8px; margin-top: 10px; }
.cho-ok, .cho-again { min-height: 50px; border-radius: 14px; font-family: var(--font-shout); font-weight: 800; font-size: 20px; display: inline-flex; align-items: center; justify-content: center; gap: 8px; }
.cho-ok { background: linear-gradient(180deg, #fcd34d, #f59e0b); box-shadow: 0 3px 0 #b45309; color: #1c1206; }
.cho-ok:active { transform: translateY(2px); box-shadow: 0 1px 0 #b45309; }
.cho-again { border: 1px solid rgba(255,255,255,0.2); color: #fff; background: rgba(255,255,255,0.05); }
@keyframes cho-fade { from { opacity: 0; } to { opacity: 1; } }
@media (prefers-reduced-motion: reduce) { .cho, .cho-card { animation: none; transition: none; } }
</style>
