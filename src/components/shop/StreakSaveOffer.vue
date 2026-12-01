<script setup>
/**
 * "Salvá tu racha · Ver anuncio" — sólo plan Gratis con anuncios prendidos (VITE_ADS_ENABLED).
 * El premio es 1 protector de racha (lo acredita el servidor por SSV de AdMob), que
 * touch_daily_streak (parche 2026-11-24-08) consume al volver a jugar si faltaste
 * hasta 3 días. Máximo 1 por semana. Se monta con una línea en la página de Racha.
 * La elegibilidad final la decide el servidor (ad_reward_intent).
 */
import { computed, onMounted, ref } from 'vue'
import { appToday } from '../../services/app-date'
import { addDaysKey } from '../../services/streak-calendar'
import { pushSuccessToast, pushErrorToast, pushInfoToast } from '../../stores/notifications'
import { tap, success } from '../../services/haptics'

const props = defineProps({
  streak: { type: Number, default: 0 },
  lastActivity: { type: String, default: '' },   // 'AAAA-MM-DD' (hora ART)
  protectors: { type: Number, default: null },
})
const emit = defineEmits(['saved'])

const ads = ref(false)
const busy = ref(false)
const done = ref(false)

const today = appToday()
// Días salteados sin contar hoy (0 = jugó ayer y hoy todavía no: está por perderse).
const missed = computed(() => {
  if (!props.lastActivity || props.lastActivity >= today) return -1
  let n = 0, k = props.lastActivity
  while (n < 10 && addDaysKey(k, 1) < today) { k = addDaysKey(k, 1); n++ }
  return n
})
const need = computed(() => Math.max(1, missed.value))
const atRisk = computed(() => props.streak > 0 && missed.value >= 0 && need.value <= 3)
const show = computed(() => ads.value && !done.value && atRisk.value && (props.protectors ?? 0) < need.value && need.value - (props.protectors ?? 0) === 1)
const lost = computed(() => missed.value >= 1)

async function watch() {
  if (busy.value) return
  tap(); busy.value = true
  try {
    const { watchRewardedAd, AD_ERRORS } = await import('../../services/ads')
    const r = await watchRewardedAd('streak_save', null)
    if (r.ok && r.status === 'granted') {
      success(); done.value = true; emit('saved')
      pushSuccessToast(lost.value ? '¡Racha salvada! Jugá hoy para mantenerla.' : '¡Protector listo! Tu racha está cubierta.')
    } else if (r.ok) {
      done.value = true
      pushInfoToast('Gracias por mirar: tu protector llega en unos minutos.', 6000)
    } else if (r.error === 'not_rewarded') {
      pushInfoToast(AD_ERRORS.not_rewarded)
    } else {
      pushErrorToast(AD_ERRORS[r.error] || 'No se pudo mostrar el anuncio')
      if (['weekly_cap', 'not_at_risk', 'already_protected', 'too_late', 'premium_no_ads'].includes(r.error)) done.value = true
    }
  } finally { busy.value = false }
}

onMounted(async () => {
  try { const { canShowAds } = await import('../../services/ads'); ads.value = await canShowAds() } catch { ads.value = false }
})
</script>

<template>
  <section v-if="show" class="ss" aria-label="Salvá tu racha">
    <span class="ss-ic" aria-hidden="true">
      <svg width="24" height="24" viewBox="0 0 24 24"><path d="M12 2l8 3.5v6c0 5-3.4 9-8 10.5C7.4 20.5 4 16.5 4 11.5v-6z" fill="#38bdf8" stroke="#0369a1" stroke-width="1.5" /><path d="M8.5 12l2.5 2.5 4.5-5" stroke="#fff" stroke-width="2" fill="none" stroke-linecap="round" /></svg>
    </span>
    <span class="flex-1 min-w-0 flex flex-col">
      <strong>{{ lost ? 'Salvá tu racha' : 'Asegurá tu racha' }}</strong>
      <small>{{ lost ? `Faltaste ${missed === 1 ? '1 día' : missed + ' días'}: un protector la mantiene.` : 'Un protector la cubre si hoy no llegás a jugar.' }} 1 por semana.</small>
    </span>
    <button type="button" class="ss-btn" :disabled="busy" @click="watch">
      <span v-if="busy" class="ss-spin" aria-hidden="true"></span>
      <template v-else>Ver anuncio</template>
    </button>
  </section>
</template>

<style scoped>
.ss {
  margin-top: 10px; min-height: 68px; box-sizing: border-box; padding: 10px 10px 10px 12px; border-radius: 16px; display: flex; align-items: center; gap: 10px; color: #fff;
  background: rgba(2, 6, 23, 0.45); border: 1px solid rgba(56, 189, 248, 0.5); animation: ss-in 0.35s cubic-bezier(.16, 1, .3, 1) both;
}
.ss strong { font-size: 15px; }
.ss small { font-size: 11px; color: rgba(255, 255, 255, 0.75); line-height: 1.3; }
.ss-ic { width: 38px; height: 38px; flex: none; border-radius: 12px; display: grid; place-items: center; background: rgba(56, 189, 248, 0.15); }
.ss-btn {
  flex: none; min-height: 44px; min-width: 104px; padding: 0 12px; border: 0; border-radius: 12px; cursor: pointer;
  background: linear-gradient(180deg, #7dd3fc, #0ea5e9); border-bottom: 3px solid #0369a1; color: #082f49; font-weight: 800; font-size: 14px;
  display: inline-flex; align-items: center; justify-content: center;
}
.ss-btn:disabled { opacity: 0.75; }
.ss-spin { width: 18px; height: 18px; border: 2px solid currentColor; border-top-color: transparent; border-radius: 50%; animation: ss-rot 0.8s linear infinite; }
@keyframes ss-in { from { opacity: 0; transform: translateY(6px); } to { opacity: 1; transform: none; } }
@keyframes ss-rot { to { transform: rotate(360deg); } }
@media (prefers-reduced-motion: reduce) { .ss { animation: none; } }
</style>
