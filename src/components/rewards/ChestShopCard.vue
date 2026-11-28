<script setup>
/**
 * COFRE EN LA TIENDA — tarjeta autónoma: se monta con una línea en Tienda.vue.
 *  · Cofre (arte propio) + precio en Balones y en Fichas + "Ver probabilidades".
 *  · Confirmación antes de gastar, apertura a pantalla completa (ChestOpenOverlay).
 *  · Contador de garantía legendaria.
 * Sin VITE_CHEST_ENABLED o sin SQL: queda "PRONTO" (la tabla de probabilidades
 * igual se puede ver). El sorteo y el cobro son del servidor (services/chest.js).
 */
import { computed, onMounted, ref } from 'vue'
import { getChestInfo, openChest, CHEST_DEFAULTS, CHEST_ERRORS } from '../../services/chest'
import { markCosmeticsSeen } from '../../services/cosmetics'
import { shellState, loadShellStats } from '../shell/shell-state'
import { pushErrorToast } from '../../stores/notifications'
import { tap, error as hapticError } from '../../services/haptics'
import ChestArt from './ChestArt.vue'
import ChestOddsSheet from './ChestOddsSheet.vue'
import ChestOpenOverlay from './ChestOpenOverlay.vue'
import CurrencyIcon from '../shop/CurrencyIcon.vue'

const info = ref({ available: false, ...CHEST_DEFAULTS })
const showOdds = ref(false)
const confirm = ref(null)  // 'fichas' | 'balones'
const opening = ref(null)  // { request, currency }

const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)
const wallet = computed(() => ({ fichas: shellState.stats.fichas || 0, balones: shellState.stats.balones || 0 }))
const price = (cur) => Number(info.value.price?.[cur]) || 0
const canPay = (cur) => wallet.value[cur] >= price(cur)
const pityLeft = computed(() => Math.max(1, (info.value.pity_at || 30) - (info.value.since_legendary || 0)))

async function refresh() { info.value = await getChestInfo() }
onMounted(refresh)

function ask(cur) {
  tap()
  if (!info.value.available) return
  if (!canPay(cur)) { hapticError(); pushErrorToast(cur === 'fichas' ? 'No te alcanzan las Fichas' : 'No te alcanzan los Balones'); return }
  confirm.value = cur
}
function start(cur) {
  confirm.value = null
  opening.value = { request: openChest(cur), currency: cur }
}
async function finished(res) {
  if (res?.cosmetic && !res.duplicate) markCosmeticsSeen([res.cosmetic.code]) // ya la vio en la apertura
  if (res?.wallet) Object.assign(shellState.stats, { fichas: res.wallet.fichas, balones: res.wallet.balones })
  if (res?.since_legendary != null) info.value = { ...info.value, since_legendary: res.since_legendary }
  loadShellStats(true).catch(() => {})
}
function done(res) { finished(res); opening.value = null }
function again(res) {
  const cur = opening.value?.currency
  finished(res)
  opening.value = null
  if (cur && canPay(cur)) setTimeout(() => start(cur), 60)
  else if (cur) { hapticError(); pushErrorToast('No te alcanza para otro cofre') }
}
function failed(r) {
  opening.value = null
  hapticError()
  pushErrorToast(CHEST_ERRORS[r?.error] || 'No se pudo abrir el cofre')
  refresh()
}
</script>

<template>
  <section class="csc" aria-labelledby="csc-h">
    <span class="csc-shine" aria-hidden="true"></span>
    <div class="flex items-center gap-3">
      <ChestArt :size="96" state="idle" class="shrink-0" />
      <div class="flex-1 min-w-0 flex flex-col gap-0.5">
        <span class="font-bug font-extrabold text-[12px] tracking-[1px] text-amber-300">COFRE DEL VESTUARIO</span>
        <h2 id="csc-h" class="m-0 font-display font-bold text-[19px] leading-tight text-white">1 pieza al azar</h2>
        <span class="text-[12px] text-slate-300">Hasta legendaria · repetidas = Fichas</span>
        <span v-if="info.available" class="text-[11px] text-amber-200/90">Legendaria asegurada en {{ pityLeft }} {{ pityLeft === 1 ? 'cofre' : 'cofres' }}</span>
      </div>
    </div>

    <div v-if="info.available" class="grid grid-cols-2 gap-2 mt-3">
      <button type="button" class="csc-buy is-bal" :class="{ poor: !canPay('balones') }" @click="ask('balones')" :aria-label="`Abrir con ${price('balones')} Balones`">
        <CurrencyIcon type="balones" :size="20" />{{ nf(price('balones')) }}
      </button>
      <button type="button" class="csc-buy is-fic" :class="{ poor: !canPay('fichas') }" @click="ask('fichas')" :aria-label="`Abrir con ${price('fichas')} Fichas`">
        <CurrencyIcon type="fichas" :size="20" />{{ nf(price('fichas')) }}
      </button>
    </div>
    <div v-else class="csc-soon mt-3"><span class="csc-soon-tag">PRONTO</span>Los cofres llegan muy pronto.</div>

    <button type="button" class="csc-odds" @click="tap(); showOdds = true">
      <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.5"/></svg>
      Ver probabilidades
    </button>

    <!-- Confirmación -->
    <Teleport to="body">
      <div v-if="confirm" class="csc-cf-bg" @click.self="confirm = null">
        <div class="csc-cf" role="alertdialog" aria-modal="true" aria-labelledby="csc-cf-h">
          <ChestArt :size="84" state="idle" />
          <h3 id="csc-cf-h" class="m-0 font-display font-bold text-lg text-white">¿Abrir un cofre?</h3>
          <p class="m-0 text-[13px] text-slate-300 flex items-center gap-1 justify-center flex-wrap">
            Cuesta <CurrencyIcon :type="confirm" :size="15" /><b class="text-white">{{ nf(price(confirm)) }} {{ confirm === 'fichas' ? 'Fichas' : 'Balones' }}</b>
            · te quedan {{ nf(wallet[confirm] - price(confirm)) }}
          </p>
          <div class="grid grid-cols-2 gap-2 w-full mt-2">
            <button type="button" class="csc-cf-no" @click="tap(); confirm = null">Cancelar</button>
            <button type="button" class="csc-cf-yes" @click="start(confirm)">ABRIR</button>
          </div>
        </div>
      </div>
    </Teleport>

    <ChestOddsSheet v-if="showOdds" :info="info" @close="showOdds = false" />
    <ChestOpenOverlay v-if="opening" :request="opening.request" :currency="opening.currency" :can-repeat="true"
      @done="done" @again="again" @failed="failed" />
  </section>
</template>

<style scoped>
.csc {
  position: relative; overflow: hidden; padding: 14px; border-radius: 20px;
  background: radial-gradient(90% 120% at 0% 0%, rgba(251,191,36,0.18), transparent 60%), linear-gradient(160deg, #1c1305, #0b1220);
  border: 1px solid rgba(251,191,36,0.35);
}
.csc-shine {
  position: absolute; inset: -40% auto -40% -30%; width: 40%; transform: rotate(18deg); pointer-events: none;
  background: linear-gradient(90deg, transparent, rgba(255,255,255,0.08), transparent); animation: csc-shine 5s ease-in-out infinite;
}
.csc-buy {
  min-height: 48px; border-radius: 14px; display: inline-flex; align-items: center; justify-content: center; gap: 6px;
  font-family: var(--font-bug, var(--font-shout)); font-weight: 800; font-size: 20px;
}
.csc-buy.is-bal { background: linear-gradient(180deg, #fcd34d, #f59e0b); box-shadow: 0 3px 0 #b45309; color: #1c1206; }
.csc-buy.is-fic { background: linear-gradient(180deg, #34d399, #059669); box-shadow: 0 3px 0 #065f46; color: #022c22; }
.csc-buy:active { transform: translateY(2px); box-shadow: none; }
.csc-buy.poor { filter: saturate(.4) brightness(.8); }
.csc-soon { display: flex; align-items: center; gap: 8px; min-height: 44px; font-size: 13px; color: #cbd5e1; }
.csc-soon-tag { padding: 3px 8px; border-radius: 8px; background: rgba(251,191,36,0.16); color: #fde68a; font-weight: 800; font-size: 11px; letter-spacing: 1px; }
.csc-odds { margin-top: 8px; min-height: 44px; width: 100%; display: inline-flex; align-items: center; justify-content: center; gap: 6px; border-radius: 12px; color: #fde68a; font-weight: 700; font-size: 13.5px; text-decoration: underline; text-underline-offset: 3px; }
.csc-cf-bg { position: fixed; inset: 0; z-index: 63; background: rgba(2,6,23,0.72); display: grid; place-items: center; padding: 16px; }
.csc-cf { width: 100%; max-width: 340px; padding: 18px; border-radius: 22px; background: #0b1220; border: 1px solid rgba(255,255,255,0.12); display: flex; flex-direction: column; align-items: center; gap: 6px; text-align: center; animation: csc-pop .22s cubic-bezier(.3,1.4,.6,1) both; }
.csc-cf-no { min-height: 48px; border-radius: 14px; border: 1px solid rgba(255,255,255,0.15); color: #e2e8f0; font-weight: 700; }
.csc-cf-yes { min-height: 48px; border-radius: 14px; background: linear-gradient(180deg, #fcd34d, #f59e0b); box-shadow: 0 3px 0 #b45309; color: #1c1206; font-family: var(--font-shout); font-weight: 800; font-size: 20px; }
@keyframes csc-shine { 0%, 60% { left: -40%; } 100% { left: 130%; } }
@keyframes csc-pop { from { transform: scale(.9); opacity: 0; } to { transform: none; opacity: 1; } }
@media (prefers-reduced-motion: reduce) { .csc-shine, .csc-cf { animation: none; } }
</style>
