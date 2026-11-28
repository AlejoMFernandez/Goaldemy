<script setup>
/**
 * PLATEA SUELTA — la pista Platea del Abono del mes, sin suscripción (USD 2,99).
 * El servidor la registra en platea_passes y user_is_premium() la cuenta para el Abono.
 * Sólo para usuarios Gratis (PRO/Legend ya la tienen).
 */
import { onMounted, ref } from 'vue'
import { RouterLink } from 'vue-router'
import { supabase } from '../../services/supabase'
import { getAuthUser } from '../../services/auth'
import { PLATEA } from '../../services/iap-catalog'
import { usePurchaseFlow } from './purchase-flow'
import { appToday } from '../../services/app-date'

const flow = usePurchaseFlow()
const has = ref(false)
const ready = ref(false)

function monthKey() {
  const d = appToday()   // 'AAAA-MM-DD' (hora ART)
  return String(d).slice(0, 7) + '-01'
}

async function check() {
  const uid = getAuthUser()?.id
  if (!uid) return false
  const { data, error } = await supabase.from('platea_passes').select('month').eq('user_id', uid).eq('month', monthKey()).maybeSingle()
  if (error) return null   // tabla sin aplicar → la card no se muestra
  return !!data
}

async function buy() {
  const ok = await flow.buy(PLATEA.id, { label: 'la Platea del mes', check: async () => (await check()) === true })
  if (ok) has.value = (await check()) === true
}

onMounted(async () => {
  const r = await check()
  if (r === null) return
  has.value = r
  ready.value = true
  flow.loadPrices([PLATEA.id])
})
</script>

<template>
  <section v-if="ready" class="pl" aria-label="Platea del mes">
    <span class="pl-ticket" aria-hidden="true">
      <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#f5d0fe" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7h18v4a2 2 0 000 4v4H3v-4a2 2 0 000-4z" /><path d="M14 7v12" stroke-dasharray="2 2" /></svg>
    </span>
    <span class="flex-1 min-w-0 flex flex-col">
      <strong class="text-[15px]">Platea del mes</strong>
      <span class="text-xs text-fuchsia-100/80">Todos los premios Platea del Abono, sin suscripción.</span>
    </span>
    <RouterLink v-if="has" to="/rewards" class="pl-own">LA TENÉS</RouterLink>
    <button v-else type="button" class="pl-buy" :disabled="!!flow.busy.value" @click="buy">
      <span v-if="flow.busy.value" class="w-4 h-4 border-2 border-current border-t-transparent rounded-full animate-spin" aria-hidden="true"></span>
      <template v-else>{{ flow.canBuy ? flow.priceOf(PLATEA.id, PLATEA.usd) : 'PRONTO' }}</template>
    </button>
  </section>
</template>

<style scoped>
.pl {
  min-height: 72px; box-sizing: border-box; padding: 10px 12px; border-radius: 18px; display: flex; align-items: center; gap: 12px; color: #fff;
  background: linear-gradient(100deg, rgba(134, 25, 143, 0.55), rgba(109, 40, 217, 0.45)); border: 1px solid rgba(240, 171, 252, 0.45);
}
.pl-ticket { width: 40px; height: 40px; flex: none; border-radius: 12px; display: grid; place-items: center; background: rgba(255, 255, 255, 0.12); }
.pl-buy, .pl-own {
  min-width: 92px; min-height: 44px; padding: 0 12px; border-radius: 12px; display: inline-flex; align-items: center; justify-content: center;
  font-family: var(--font-bug); font-weight: 800; font-size: 15px; letter-spacing: 0.3px; text-decoration: none; cursor: pointer;
}
.pl-buy { border: 0; background: linear-gradient(180deg, #fcd34d, #f59e0b); border-bottom: 3px solid #b45309; color: #1c1206; }
.pl-buy:disabled { opacity: 0.75; }
.pl-own { color: #6ee7b7; background: rgba(16, 185, 129, 0.12); border: 1px solid rgba(110, 231, 183, 0.35); }
</style>
