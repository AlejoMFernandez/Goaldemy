<script setup>
/**
 * PACK DE INICIO — una sola vez, visible 72 h desde el alta (lo decide el servidor:
 * get_starter_pack). 300 Balones + 3.000 Fichas + borde exclusivo "Debut".
 * Sin el SQL aplicado (RPC inexistente) no se muestra.
 */
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { getStarterPack } from '../../services/shop'
import { STARTER_PACK } from '../../services/iap-catalog'
import { usePurchaseFlow } from './purchase-flow'
import CurrencyIcon from './CurrencyIcon.vue'
import AvatarFrame from '../common/AvatarFrame.vue'
import { shellState } from '../shell/shell-state'

const emit = defineEmits(['bought'])
const info = ref(null)
const now = ref(Date.now())
let clock = 0
const flow = usePurchaseFlow()
const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)

const endsAt = computed(() => (info.value?.ends_at ? Date.parse(info.value.ends_at) : 0))
const visible = computed(() => !!info.value?.available && endsAt.value > now.value)
const left = computed(() => {
  const ms = Math.max(0, endsAt.value - now.value)
  const h = Math.floor(ms / 3600000), m = Math.floor((ms % 3600000) / 60000)
  return { h, m, text: h >= 1 ? `${h} h ${String(m).padStart(2, '0')} min` : `${m} min` }
})
const initial = computed(() => ((shellState.user?.display_name || shellState.user?.email || '?').trim()[0] || '?').toUpperCase())
const glyph = computed(() => shellState.equipped?.iconGlyph || '')

async function load() { info.value = await getStarterPack().catch(() => null) }
async function buy() {
  const ok = await flow.buy(STARTER_PACK.id, {
    label: 'el Pack de inicio',
    check: async () => { const s = await getStarterPack(); return !!s?.purchased },
  })
  if (ok) { await load(); emit('bought') }
}

onMounted(() => {
  load()
  flow.loadPrices([STARTER_PACK.id])
  clock = setInterval(() => { now.value = Date.now() }, 30000)
})
onUnmounted(() => clearInterval(clock))
</script>

<template>
  <section v-if="visible" class="sp" aria-label="Pack de inicio">
    <span class="sp-rays" aria-hidden="true"></span>
    <div class="sp-head">
      <span class="sp-kicker">PACK DE INICIO · UNA SOLA VEZ</span>
      <span class="sp-x">x{{ STARTER_PACK.valueX }} DE VALOR</span>
    </div>
    <div class="sp-body">
      <AvatarFrame frame-key="debut" :size="78" :animate="true" class="shrink-0">
        <span class="w-full h-full grid place-items-center rounded-full bg-slate-800 font-display font-bold text-2xl text-white">{{ glyph || initial }}</span>
      </AvatarFrame>
      <ul class="sp-list">
        <li><CurrencyIcon type="balones" :size="20" /><strong>{{ nf(STARTER_PACK.balones) }}</strong> Balones de Oro</li>
        <li><CurrencyIcon type="fichas" :size="20" /><strong>{{ nf(STARTER_PACK.fichas) }}</strong> Fichas</li>
        <li><span class="sp-dot" aria-hidden="true"></span>Borde exclusivo <strong>"Debut"</strong></li>
      </ul>
    </div>
    <div class="sp-foot">
      <span class="sp-timer" :aria-label="`Termina en ${left.h} horas y ${left.m} minutos`">
        <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" aria-hidden="true"><circle cx="12" cy="13" r="8" /><path d="M12 9v4l3 2" /></svg>
        Termina en {{ left.text }}
      </span>
      <button type="button" class="sp-buy" :disabled="!!flow.busy.value" @click="buy">
        <span v-if="flow.busy.value" class="w-4 h-4 border-2 border-current border-t-transparent rounded-full animate-spin" aria-hidden="true"></span>
        <template v-else>{{ flow.canBuy ? flow.priceOf(STARTER_PACK.id, STARTER_PACK.usd) : 'PRONTO' }}</template>
      </button>
    </div>
    <p v-if="!flow.canBuy && flow.mode === 'web'" class="m-0 mt-2 text-[11px] text-emerald-100/70">Se compra desde la app de FULVO.</p>
  </section>
</template>

<style scoped>
.sp {
  position: relative; overflow: hidden; border-radius: 20px; padding: 12px 14px 14px; color: #f1f5f9;
  background: radial-gradient(90% 90% at 15% 40%, rgba(16, 185, 129, 0.35), transparent 70%), linear-gradient(135deg, #064e3b, #0b1220 75%);
  border: 1px solid rgba(110, 231, 183, 0.55); box-shadow: 0 12px 30px rgba(16, 185, 129, 0.18);
  animation: sp-in 0.45s cubic-bezier(.16, 1, .3, 1) both;
}
.sp-rays {
  position: absolute; left: -40px; top: -60px; width: 220px; height: 220px; pointer-events: none; opacity: 0.35;
  background: repeating-conic-gradient(from 0deg, rgba(253, 230, 138, 0.35) 0 6deg, transparent 6deg 18deg);
  -webkit-mask: radial-gradient(circle, #000 20%, transparent 70%); mask: radial-gradient(circle, #000 20%, transparent 70%);
  animation: sp-spin 24s linear infinite;
}
.sp-head { position: relative; display: flex; align-items: center; justify-content: space-between; gap: 8px; }
.sp-kicker { font-family: var(--font-bug); font-weight: 800; font-size: 13px; letter-spacing: 1px; color: #6ee7b7; }
.sp-x { padding: 3px 8px; border-radius: 7px; background: linear-gradient(90deg, #fcd34d, #f59e0b); color: #1c1206; font-family: var(--font-bug); font-weight: 800; font-size: 13px; letter-spacing: 0.4px; transform: rotate(2deg); }
.sp-body { position: relative; margin-top: 10px; display: flex; align-items: center; gap: 14px; }
.sp-list { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 5px; font-size: 13px; color: #d1fae5; }
.sp-list li { display: flex; align-items: center; gap: 6px; }
.sp-list strong { color: #fff; }
.sp-dot { width: 18px; height: 18px; border-radius: 50%; background: conic-gradient(#10b981, #fde68a, #f59e0b, #10b981); box-shadow: inset 0 0 0 4px #064e3b; }
.sp-foot { position: relative; margin-top: 12px; display: flex; align-items: center; justify-content: space-between; gap: 10px; }
.sp-timer { display: inline-flex; align-items: center; gap: 5px; padding: 4px 9px; border-radius: 999px; background: rgba(2, 6, 23, 0.55); font-family: var(--font-bug); font-weight: 800; font-size: 14px; color: #fde68a; }
.sp-buy {
  min-width: 112px; min-height: 46px; padding: 0 16px; border: 0; border-radius: 12px; cursor: pointer; display: inline-flex; align-items: center; justify-content: center;
  background: linear-gradient(180deg, #fcd34d, #f59e0b); border-bottom: 3px solid #b45309; color: #1c1206;
  font-family: var(--font-bug); font-weight: 800; font-style: italic; font-size: 19px; letter-spacing: 0.4px;
}
.sp-buy:active { transform: translateY(1px); }
.sp-buy:disabled { opacity: 0.75; }
@keyframes sp-in { from { opacity: 0; transform: translateY(10px) scale(0.98); } to { opacity: 1; transform: none; } }
@keyframes sp-spin { to { transform: rotate(360deg); } }
@media (prefers-reduced-motion: reduce) { .sp, .sp-rays { animation: none; } .sp-buy:active { transform: none; } }
</style>
