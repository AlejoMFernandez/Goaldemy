<script setup>
/**
 * Hoja inferior "Te faltan Balones": los packs para recargar sin salir de donde estás
 * (resumen de partida, oferta, etc.). Se cierra sola cuando la compra se acredita.
 */
import { computed, watch } from 'vue'
import BalonesPacks from './BalonesPacks.vue'
import CurrencyIcon from './CurrencyIcon.vue'
import { shellState } from '../shell/shell-state'

const props = defineProps({
  open: { type: Boolean, default: false },
  need: { type: Number, default: 0 },        // Balones que hacen falta (para el título)
  reason: { type: String, default: '' },     // "para otro intento", etc.
})
const emit = defineEmits(['close', 'bought'])
const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)
const balance = computed(() => shellState.stats.balones || 0)
const missing = computed(() => Math.max(0, props.need - balance.value))

function onKey(e) { if (e.key === 'Escape') emit('close') }
watch(() => props.open, (v) => {
  if (v) window.addEventListener('keydown', onKey)
  else window.removeEventListener('keydown', onKey)
})
function onBought(p) { emit('bought', p); emit('close') }
</script>

<template>
  <Teleport to="body">
    <Transition name="bs">
      <div v-if="open" class="bs-wrap" role="dialog" aria-modal="true" aria-label="Comprar Balones de Oro">
        <div class="bs-back" @click="emit('close')"></div>
        <div class="bs">
          <span class="bs-grip" aria-hidden="true"></span>
          <div class="flex items-start justify-between gap-3">
            <div class="min-w-0">
              <h2 class="m-0 font-display font-bold text-xl text-white">{{ missing > 0 ? `Te faltan ${nf(missing)} Balones` : 'Recargá Balones' }}</h2>
              <p v-if="reason" class="m-0 mt-0.5 text-[13px] text-slate-400">{{ reason }}</p>
            </div>
            <button type="button" class="bs-x" aria-label="Cerrar" @click="emit('close')">
              <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18" /></svg>
            </button>
          </div>
          <div class="mt-2 mb-4 inline-flex items-center gap-1.5 text-sm text-amber-200 font-bold">
            Tenés {{ nf(balance) }} <CurrencyIcon type="balones" :size="16" />
          </div>
          <BalonesPacks compact @bought="onBought" />
          <p class="m-0 mt-3 text-[11px] text-slate-500 text-center">Los Balones no vencen.</p>
        </div>
      </div>
    </Transition>
  </Teleport>
</template>

<style scoped>
.bs-wrap { position: fixed; inset: 0; z-index: 80; display: flex; align-items: flex-end; justify-content: center; }
.bs-back { position: absolute; inset: 0; background: rgba(2, 6, 23, 0.78); backdrop-filter: blur(4px); }
.bs {
  position: relative; width: min(100%, 460px); box-sizing: border-box; max-height: 92dvh; overflow-y: auto;
  padding: 10px 16px calc(16px + env(safe-area-inset-bottom, 0px)); border-radius: 24px 24px 0 0;
  background: radial-gradient(80% 40% at 50% 0%, rgba(251, 191, 36, 0.16), transparent 70%), #0b1220; border: 1px solid rgba(255, 255, 255, 0.1);
}
@media (min-width: 560px) { .bs-wrap { align-items: center; } .bs { border-radius: 24px; } }
.bs-grip { display: block; width: 40px; height: 4px; border-radius: 4px; background: rgba(255, 255, 255, 0.2); margin: 0 auto 10px; }
.bs-x { width: 44px; height: 44px; flex: none; border: 0; border-radius: 999px; background: rgba(255, 255, 255, 0.06); color: #cbd5e1; display: grid; place-items: center; cursor: pointer; }
.bs-enter-active, .bs-leave-active { transition: opacity 0.22s ease; }
.bs-enter-active .bs, .bs-leave-active .bs { transition: transform 0.28s cubic-bezier(.16, 1, .3, 1); }
.bs-enter-from, .bs-leave-to { opacity: 0; }
.bs-enter-from .bs, .bs-leave-to .bs { transform: translateY(40px); }
@media (prefers-reduced-motion: reduce) {
  .bs-enter-active, .bs-leave-active, .bs-enter-active .bs, .bs-leave-active .bs { transition: none; }
}
</style>
