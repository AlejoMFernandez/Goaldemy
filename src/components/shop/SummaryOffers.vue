<script setup>
/**
 * Ofertas del RESUMEN DE PARTIDA (se monta con una línea en GameSummaryPopup).
 *
 *  · Perdiste → "Otro intento · 10 Balones". Si ganaste no se ofrece nada (la "revancha"
 *    paga se sacó el 01/12/2026, decisión de Alejo).
 *    PRO: 1 gratis por día · Legend: 3. Tope: 3 intentos extra por día.
 *    El TIPO y el PRECIO los decide el servidor (get_extra_attempts / buy_extra_attempt).
 *    Sin Balones → hoja para comprar. Con anuncios prendidos y plan Gratis: "Ver anuncio".
 *  · Premio doble (sólo Gratis + anuncios prendidos): "Duplicá tu XP y Fichas · Ver anuncio",
 *    una vez por partida, 5 por día. PRO/Legend no ven anuncios: ya tienen su multiplicador.
 *
 * Sin el SQL aplicado (RPC inexistente) no muestra nada. El intento se juega recargando
 * la página del juego: la previa ya ve el intento disponible.
 */
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { getExtraAttempts, buyExtraAttempt, EXTRA_ATTEMPT_ERRORS } from '../../services/shop'
import { invalidateExtraAttempts } from '../../services/premium'
import { fetchGameBySlug } from '../../services/games'
import { getAuthUser } from '../../services/auth'
import { supabase } from '../../services/supabase'
import { appDayStartIso } from '../../services/app-date'
import { pushErrorToast, pushSuccessToast, pushInfoToast } from '../../stores/notifications'
import { tap, success, error as hapticError } from '../../services/haptics'
import { shellState, loadShellStats } from '../shell/shell-state'
import CurrencyIcon from './CurrencyIcon.vue'
import BuyBalonesSheet from './BuyBalonesSheet.vue'

const props = defineProps({
  slug: { type: String, default: '' },
  won: { type: Boolean, default: false },
  xp: { type: Number, default: 0 },
})

const info = ref(null)
const gameId = ref(null)
const ads = ref(false)
const busy = ref('')             // '' | 'buy' | 'ad' | 'double'
const arm = ref(false)           // 1.er toque arma la compra, el 2.º confirma
let armTimer = 0
const sheet = ref(false)
const doubled = ref(false)

const balance = computed(() => shellState.stats.balones || 0)
const kind = computed(() => info.value?.kind || (props.won ? 'revancha' : 'extra'))
const price = computed(() => Number(info.value?.price) || (kind.value === 'revancha' ? 20 : 10))
const free = computed(() => (info.value?.free_left || 0) > 0)
const showAttempt = computed(() => !props.won && kind.value !== 'revancha' && !!info.value && (info.value.left > 0 || info.value.pending > 0))
const label = computed(() => (kind.value === 'revancha' ? 'Revancha' : 'Otro intento'))
const planName = computed(() => (info.value?.plan === 'legend' ? 'Legend' : 'PRO'))
const showDouble = computed(() => ads.value && !doubled.value && (props.xp > 0 || props.won))

async function load() {
  if (!props.slug || !getAuthUser()?.id) return
  try {
    const g = await fetchGameBySlug(props.slug)
    gameId.value = g?.id || null
    if (!gameId.value) return
    info.value = await getExtraAttempts(gameId.value)
  } catch { info.value = null }
  try { const { canShowAds } = await import('../../services/ads'); ads.value = await canShowAds() } catch { ads.value = false }
}

function replay() {
  invalidateExtraAttempts()
  // La página del juego se vuelve a montar y su previa ve el intento disponible.
  try { window.location.assign(window.location.pathname) } catch { window.location.reload() }
}

async function onAttempt() {
  if (busy.value) return
  if (info.value?.pending > 0) { tap(); replay(); return }
  if (!free.value && balance.value < price.value) { tap(); sheet.value = true; return }
  if (!arm.value) {
    tap(); arm.value = true
    clearTimeout(armTimer); armTimer = setTimeout(() => { arm.value = false }, 4000)
    return
  }
  arm.value = false
  busy.value = 'buy'
  try {
    const res = await buyExtraAttempt(gameId.value, kind.value)
    if (res.ok) {
      success()
      pushSuccessToast(res.source === 'plan' ? `¡Intento gratis de ${planName.value}!` : `¡${label.value}! -${res.spent} Balones`)
      loadShellStats(true).catch(() => {})
      replay()
      return
    }
    hapticError()
    if (res.error === 'insufficient') { sheet.value = true; return }
    if (res.error === 'price_changed') { info.value = await getExtraAttempts(gameId.value); pushInfoToast(EXTRA_ATTEMPT_ERRORS.price_changed); return }
    pushErrorToast(EXTRA_ATTEMPT_ERRORS[res.error] || 'No se pudo comprar el intento')
    info.value = await getExtraAttempts(gameId.value)
  } finally { busy.value = '' }
}

async function onAd(kindAd) {
  if (busy.value) return
  tap()
  busy.value = kindAd === 'double' ? 'double' : 'ad'
  try {
    const { watchRewardedAd, AD_ERRORS } = await import('../../services/ads')
    let ref = gameId.value
    if (kindAd === 'double') {
      ref = await lastSessionId()
      if (!ref) { pushInfoToast('Esperá un segundo y probá de nuevo'); return }
    }
    const r = await watchRewardedAd(kindAd === 'double' ? 'double_reward' : 'extra_attempt', ref)
    if (r.ok && r.status === 'granted') {
      success()
      if (kindAd === 'double') {
        doubled.value = true
        const xp = r.result?.xp || 0, fi = r.result?.fichas || 0
        pushSuccessToast(`¡Premio doble! +${xp} XP${fi ? ` y +${fi} Fichas` : ''}`)
        loadShellStats(true).catch(() => {})
      } else {
        pushSuccessToast('¡Intento extra desbloqueado!')
        replay()
      }
    } else if (r.ok && r.status === 'pending') {
      pushInfoToast('Gracias por mirar: te lo acreditamos en unos minutos.', 6000)
      if (kindAd === 'double') doubled.value = true
    } else if (r.error && r.error !== 'not_rewarded') {
      pushErrorToast(AD_ERRORS[r.error] || EXTRA_ATTEMPT_ERRORS[r.error] || 'No se pudo mostrar el anuncio')
      if (r.error === 'already_doubled' || r.error === 'daily_cap') doubled.value = kindAd === 'double' || doubled.value
    } else if (r.error === 'not_rewarded') {
      pushInfoToast(AD_ERRORS.not_rewarded)
    }
  } finally { busy.value = '' }
}

/** Última partida de desafío terminada hoy de este juego (el servidor la valida igual). */
async function lastSessionId() {
  const uid = getAuthUser()?.id
  if (!uid || !gameId.value) return null
  const { data } = await supabase.from('game_sessions').select('id, ended_at, metadata')
    .eq('user_id', uid).eq('game_id', gameId.value).gte('started_at', appDayStartIso())
    .not('ended_at', 'is', null).order('started_at', { ascending: false }).limit(1)
  return data?.[0]?.id || null
}

function onBought() { sheet.value = false; pushInfoToast(`Ya podés usar tu ${label.value.toLowerCase()}`) }

onMounted(load)
onUnmounted(() => clearTimeout(armTimer))
</script>

<template>
  <div v-if="showAttempt || showDouble" class="so">
    <button v-if="showDouble" type="button" class="so-double" :disabled="!!busy" @click="onAd('double')">
      <span class="so-play" aria-hidden="true"><svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor"><path d="M7 4l13 8-13 8z" /></svg></span>
      <span class="flex-1 text-left">
        <strong>Duplicá tu XP y Fichas</strong>
        <small>Ver anuncio</small>
      </span>
      <span v-if="busy === 'double'" class="so-spin" aria-hidden="true"></span>
      <span v-else class="so-x2">×2</span>
    </button>

    <template v-if="showAttempt">
      <button type="button" class="so-try" :class="{ 'is-rev': kind === 'revancha', 'is-arm': arm }" :disabled="!!busy" @click="onAttempt"
        :aria-label="info.pending > 0 ? `Jugar tu intento extra` : `${label}: ${free ? 'gratis con ' + planName : price + ' Balones'}`">
        <span class="flex-1 text-left">
          <strong>{{ info.pending > 0 ? 'Jugar tu intento' : arm ? '¿Confirmás?' : label }}</strong>
          <small v-if="info.pending > 0">ya lo tenés</small>
          <small v-else>te quedan {{ info.left }} de {{ info.cap }} hoy</small>
        </span>
        <span v-if="busy === 'buy'" class="so-spin" aria-hidden="true"></span>
        <span v-else-if="info.pending > 0" class="so-price">JUGAR</span>
        <span v-else-if="free" class="so-price is-free">GRATIS · {{ planName }}</span>
        <span v-else class="so-price"><CurrencyIcon type="balones" :size="18" />{{ price }}</span>
      </button>
      <button v-if="ads && !free && !(info.pending > 0)" type="button" class="so-ad" :disabled="!!busy" @click="onAd('attempt')">
        <span v-if="busy === 'ad'" class="so-spin" aria-hidden="true"></span>
        <template v-else>o mirá un anuncio y jugalo gratis</template>
      </button>
    </template>

    <BuyBalonesSheet :open="sheet" :need="price" :reason="`Para tu ${label.toLowerCase()} necesitás ${price} Balones.`" @close="sheet = false" @bought="onBought" />
  </div>
</template>

<style scoped>
.so { display: flex; flex-direction: column; gap: 8px; margin-bottom: 10px; animation: so-in 0.35s cubic-bezier(.16, 1, .3, 1) both; }
.so-try, .so-double {
  width: 100%; min-height: 54px; box-sizing: border-box; padding: 8px 10px 8px 14px; border-radius: 14px; display: flex; align-items: center; gap: 10px;
  color: #fff; font-family: inherit; cursor: pointer; text-align: left;
}
.so-try strong, .so-double strong { display: block; font-family: var(--font-bug); font-weight: 800; font-style: italic; font-size: 19px; letter-spacing: 0.4px; line-height: 1.05; }
.so-try small, .so-double small { display: block; font-size: 11px; color: rgba(255, 255, 255, 0.7); }
.so-try { border: 1px solid rgba(251, 191, 36, 0.6); background: linear-gradient(100deg, rgba(251, 191, 36, 0.22), rgba(251, 191, 36, 0.06)); }
.so-try.is-rev { border-color: rgba(255, 255, 255, 0.16); background: rgba(255, 255, 255, 0.05); }
.so-try.is-arm { border-color: #fbbf24; box-shadow: 0 0 0 2px rgba(251, 191, 36, 0.35); }
.so-price {
  flex: none; min-height: 38px; padding: 0 12px; border-radius: 10px; display: inline-flex; align-items: center; gap: 4px;
  background: linear-gradient(180deg, #fcd34d, #f59e0b); border-bottom: 2px solid #b45309; color: #1c1206; font-family: var(--font-bug); font-weight: 800; font-size: 17px;
}
.so-price.is-free { background: linear-gradient(180deg, #e879f9, #a21caf); border-bottom-color: #701a75; color: #fff; font-size: 14px; }
.so-double { border: 1px solid rgba(34, 211, 238, 0.5); background: linear-gradient(100deg, rgba(34, 211, 238, 0.18), rgba(129, 140, 248, 0.1)); }
.so-play { width: 30px; height: 30px; flex: none; border-radius: 50%; display: grid; place-items: center; background: rgba(34, 211, 238, 0.25); color: #a5f3fc; }
.so-x2 { flex: none; font-family: var(--font-bug); font-weight: 800; font-size: 22px; color: #67e8f9; padding-right: 4px; }
.so-ad { min-height: 44px; border: 0; background: transparent; color: #a5f3fc; font-size: 13px; font-weight: 700; text-decoration: underline; text-underline-offset: 3px; cursor: pointer; display: flex; align-items: center; justify-content: center; }
.so-spin { width: 18px; height: 18px; border: 2px solid currentColor; border-top-color: transparent; border-radius: 50%; animation: so-rot 0.8s linear infinite; }
button:disabled { opacity: 0.7; cursor: default; }
button:active:not(:disabled) { transform: translateY(1px); }
@keyframes so-in { from { opacity: 0; transform: translateY(8px); } to { opacity: 1; transform: none; } }
@keyframes so-rot { to { transform: rotate(360deg); } }
@media (prefers-reduced-motion: reduce) { .so { animation: none; } button:active:not(:disabled) { transform: none; } }
</style>
