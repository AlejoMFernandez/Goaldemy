<script setup>
/**
 * Los 5 packs de Balones de Oro (curva tipo gemas). El de mejor valor va marcado.
 * Precios: los locales de la tienda en la app; en la web, el base en USD.
 * La compra la acredita el servidor (webhook): acá sólo se dispara.
 */
import { computed, onMounted } from 'vue'
import { balonesPacksWithValue } from '../../services/iap-catalog'
import { usePurchaseFlow } from './purchase-flow'
import CurrencyIcon from './CurrencyIcon.vue'

const props = defineProps({ compact: { type: Boolean, default: false } })
const emit = defineEmits(['bought'])

const flow = usePurchaseFlow()
const packs = computed(() => balonesPacksWithValue())
const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)
const stack = (b) => (b >= 2500 ? 3 : b >= 500 ? 2 : 1)

async function buy(p) {
  const ok = await flow.buy(p.id, { label: `${nf(p.balones)} Balones` })
  if (ok) emit('bought', p)
}

onMounted(() => flow.loadPrices(packs.value.map(p => p.id)))
</script>

<template>
  <div class="bp" :class="{ 'is-compact': compact }">
    <button v-for="(p, i) in packs" :key="p.id" type="button" class="bp-card" :class="{ 'is-best': p.best }"
      :style="{ animationDelay: (i * 60) + 'ms' }"
      :disabled="!!flow.busy.value"
      :aria-label="`${nf(p.balones)} Balones por ${flow.priceOf(p.id, p.usd)}${p.best ? ', mejor valor' : ''}${p.bonusPct ? `, ${p.bonusPct} % extra` : ''}`"
      @click="buy(p)">
      <span v-if="p.best" class="bp-flag">MEJOR VALOR</span>
      <span v-else-if="p.bonusPct" class="bp-bonus">+{{ p.bonusPct }}%</span>
      <span class="bp-art" aria-hidden="true">
        <CurrencyIcon v-for="n in stack(p.balones)" :key="n" type="balones" :size="compact ? 26 : 32" :class="n > 1 ? '-ml-3' : ''" class="drop-shadow-[0_3px_4px_rgba(0,0,0,0.5)]" />
      </span>
      <span class="bp-n">{{ nf(p.balones) }}</span>
      <span class="bp-price">
        <span v-if="flow.busy.value === p.id" class="w-4 h-4 border-2 border-current border-t-transparent rounded-full animate-spin" aria-hidden="true"></span>
        <template v-else>{{ flow.priceOf(p.id, p.usd) }}</template>
      </span>
    </button>
  </div>
  <p v-if="!flow.canBuy" class="m-0 mt-2 text-xs text-slate-400 text-center">
    {{ flow.mode === 'web' ? 'En la web llegan muy pronto: ya podés comprarlos desde la app.' : 'Las recargas llegan muy pronto.' }}
  </p>
</template>

<style scoped>
.bp { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 8px; }
.bp-card {
  position: relative; min-height: 128px; box-sizing: border-box; padding: 16px 6px 8px; border-radius: 16px; cursor: pointer;
  display: flex; flex-direction: column; align-items: center; justify-content: space-between; gap: 4px; color: #f1f5f9; font-family: inherit;
  background: radial-gradient(80% 60% at 50% 30%, rgba(251, 191, 36, 0.18), transparent 70%), linear-gradient(180deg, #1e293b, #111a2e);
  border: 1px solid rgba(251, 191, 36, 0.28); animation: bp-in 0.36s cubic-bezier(.16, 1, .3, 1) both;
}
.bp-card:active { transform: translateY(1px) scale(0.98); }
.bp-card:disabled { opacity: 0.75; cursor: default; }
.bp-card.is-best { grid-column: span 2; border-color: rgba(251, 191, 36, 0.85); box-shadow: 0 0 0 1px rgba(251, 191, 36, 0.35), 0 10px 26px rgba(245, 158, 11, 0.22); }
.bp-card.is-best::after {
  content: ""; position: absolute; inset: 0; border-radius: inherit; pointer-events: none; overflow: hidden;
  background: linear-gradient(100deg, transparent 30%, rgba(255, 255, 255, 0.12) 45%, transparent 60%) -200% 0 / 200% 100% no-repeat;
  animation: bp-shine 3.4s ease-in-out infinite;
}
.bp-flag, .bp-bonus {
  position: absolute; top: -8px; left: 50%; transform: translateX(-50%); white-space: nowrap; padding: 2px 8px; border-radius: 6px;
  font-family: var(--font-bug); font-weight: 800; font-size: 11px; letter-spacing: 0.6px;
}
.bp-flag { background: linear-gradient(90deg, #fcd34d, #f59e0b); color: #1c1206; }
.bp-bonus { background: #064e3b; color: #6ee7b7; border: 1px solid rgba(110, 231, 183, 0.35); }
.bp-art { display: flex; align-items: center; justify-content: center; min-height: 34px; }
.bp-n { font-family: var(--font-bug); font-weight: 800; font-size: 22px; line-height: 1; color: #fde68a; }
.bp-price {
  width: 100%; min-height: 34px; border-radius: 10px; display: flex; align-items: center; justify-content: center;
  background: linear-gradient(180deg, #fcd34d, #f59e0b); color: #1c1206; font-weight: 800; font-size: 13px; border-bottom: 2px solid #b45309;
}
.is-compact .bp-card { min-height: 112px; }
@keyframes bp-in { from { opacity: 0; transform: translateY(8px); } to { opacity: 1; transform: none; } }
@keyframes bp-shine { 0%, 55% { background-position: -200% 0; } 100% { background-position: 200% 0; } }
@media (prefers-reduced-motion: reduce) {
  .bp-card, .bp-card.is-best::after { animation: none; }
  .bp-card:active { transform: none; }
}
</style>
