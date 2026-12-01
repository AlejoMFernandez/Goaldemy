<script setup>
/**
 * BORRAR MI CUENTA (Ajustes → Borrar mi cuenta) — Apple 5.1.1(v) / Google Play.
 * Pasos: 1) qué se borra  2) escribir BORRAR  3) borrando…  4) /borrar-cuenta?listo=1
 * Borra con la Edge Function delete-account (services/account.js).
 * Sin VITE_ACCOUNT_DELETION=1 (función sin deployar) ofrece pedirlo por mail.
 */
import { ref, computed, onMounted, nextTick } from 'vue'
import { useRouter } from 'vue-router'
import { supabase } from '../../services/supabase'
import { ACCOUNT_DELETION_ENABLED, DELETE_CONFIRM_WORD, deleteMyAccount, SUPPORT_EMAIL, STORE_SUBSCRIPTION_LINKS } from '../../services/account'
import { platform } from '../../services/native'
import { tap, error as hapticError, heavy } from '../../services/haptics'

const router = useRouter()
const step = ref('info')          // info | confirm | deleting
const text = ref('')
const err = ref('')
const input = ref(null)
const sub = ref(null)             // { plan_slug, provider, status } | null
const plat = platform()           // 'ios' | 'android' | 'web'

const STORE_PROVIDERS = ['apple', 'app_store', 'appstore', 'google', 'google_play', 'play_store', 'revenuecat']
const hasStoreSub = computed(() => !!sub.value && STORE_PROVIDERS.includes(String(sub.value.provider || '').toLowerCase()))
const hasWebSub = computed(() => !!sub.value && ['mercadopago', 'stripe'].includes(sub.value.provider))
const canConfirm = computed(() => text.value.trim().toUpperCase() === DELETE_CONFIRM_WORD)
const mailto = computed(() => `mailto:${SUPPORT_EMAIL}?subject=${encodeURIComponent('Borrar mi cuenta de FULVO')}&body=${encodeURIComponent('Hola, quiero borrar mi cuenta de FULVO. Mi email de la cuenta es: ')}`)

const ITEMS = [
  { t: 'Tu progreso', d: 'XP, nivel, rango, rachas, logros, resultados, pase y misiones.' },
  { t: 'Tu vestuario', d: 'Marcos, títulos, íconos, banners y colecciones.' },
  { t: 'Tus monedas', d: 'Fichas y Balones. Los Balones que compraste no se reembolsan.' },
  { t: 'Lo social', d: 'Perfil, amigos, mensajes, bloqueos y reportes que hiciste.' },
]

onMounted(async () => {
  try {
    const { data: { session } } = await supabase.auth.getSession()
    const uid = session?.user?.id
    if (!uid) return
    const { data } = await supabase.from('subscriptions').select('plan_slug, provider, status').eq('user_id', uid)
    sub.value = (data || []).find(s => s.status === 'active' || s.status === 'past_due') || null
  } catch { /* sin acceso a subscriptions: se muestra el aviso genérico */ }
})

function goBack() {
  tap()
  if (step.value === 'confirm') { step.value = 'info'; err.value = ''; return }
  if (window.history.state?.back) router.back(); else router.push('/profile')
}
function toConfirm() {
  tap()
  step.value = 'confirm'; text.value = ''; err.value = ''
  nextTick(() => input.value?.focus())
}
async function confirmDelete() {
  if (!canConfirm.value || step.value === 'deleting') return
  heavy()
  step.value = 'deleting'; err.value = ''
  const res = await deleteMyAccount(DELETE_CONFIRM_WORD)
  if (!res.ok) {
    step.value = 'confirm'
    err.value = res.error
    hapticError()
    return
  }
  router.replace({ path: '/borrar-cuenta', query: { listo: '1' } })
}
</script>

<template>
  <div class="ad-page">
    <header class="ad-head">
      <button type="button" class="ad-back" aria-label="Volver" :disabled="step === 'deleting'" @click="goBack">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg>
      </button>
      <h1 class="font-display font-bold text-xl text-white">Borrar mi cuenta</h1>
    </header>

    <!-- 1) Qué se borra -->
    <section v-if="step === 'info'" class="ad-body" aria-labelledby="ad-what">
      <div class="ad-hero">
        <span class="ad-hero-ic" aria-hidden="true">
          <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/></svg>
        </span>
        <p class="text-[15px] text-slate-200 leading-snug">Borrar la cuenta es <strong class="text-white">para siempre</strong>. No la podemos recuperar después.</p>
      </div>

      <h2 id="ad-what" class="ad-h2">Qué se borra</h2>
      <ul class="ad-list">
        <li v-for="i in ITEMS" :key="i.t" class="ad-li">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#f87171" stroke-width="2.6" stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>
          <span><strong class="text-white">{{ i.t }}:</strong> {{ i.d }}</span>
        </li>
      </ul>

      <h2 class="ad-h2">Tu suscripción</h2>
      <div class="ad-box" :class="hasStoreSub ? 'is-warn' : ''">
        <p v-if="hasStoreSub" class="font-bold text-amber-200">Tenés un plan pago desde la tienda. Cancelalo ANTES de borrar la cuenta: borrar la cuenta no frena los cobros de la tienda.</p>
        <p v-else-if="hasWebSub">Tenés un plan pago desde la web: lo cancelamos solos al borrar la cuenta. No se reembolsa el tiempo que queda.</p>
        <p v-else>Si te suscribiste a PRO o Legend desde el App Store o Google Play, cancelalo en la tienda: nosotros no podemos cancelarlo por vos. Si pagaste desde la web, lo cancelamos solos.</p>
        <div class="grid gap-2 mt-3" :class="plat === 'web' ? 'grid-cols-2' : 'grid-cols-1'">
          <a v-if="plat !== 'android'" :href="STORE_SUBSCRIPTION_LINKS.apple" target="_blank" rel="noopener" class="ad-store">Suscripciones de App Store</a>
          <a v-if="plat !== 'ios'" :href="STORE_SUBSCRIPTION_LINKS.google" target="_blank" rel="noopener" class="ad-store">Suscripciones de Google Play</a>
        </div>
      </div>

      <p class="text-[12.5px] text-slate-500 leading-snug">Guardamos sólo lo que la ley nos obliga (por ejemplo, registros de pagos). Más detalle en la <RouterLink to="/privacidad" class="underline underline-offset-2 text-slate-300">Política de privacidad</RouterLink>.</p>

      <button v-if="ACCOUNT_DELETION_ENABLED" type="button" class="ad-danger" @click="toConfirm">Quiero borrar mi cuenta</button>
      <template v-else>
        <a :href="mailto" class="ad-danger">Pedir el borrado por mail</a>
        <p class="text-[12.5px] text-slate-500 text-center">Escribinos desde el mail de tu cuenta a {{ SUPPORT_EMAIL }} y la borramos.</p>
      </template>
      <button type="button" class="ad-cancel" @click="goBack">Mejor no</button>
    </section>

    <!-- 2) Confirmar -->
    <section v-else class="ad-body" aria-labelledby="ad-confirm" :aria-busy="step === 'deleting'">
      <h2 id="ad-confirm" class="font-display font-bold text-lg text-white">¿Seguro?</h2>
      <p class="text-[14px] text-slate-300 leading-snug">Se borra todo tu progreso, tus monedas y tu vestuario. Después vas a quedar afuera de la app.</p>
      <label for="ad-in" class="text-sm font-bold text-slate-200">Para confirmar, escribí <strong class="text-red-300 tracking-widest">{{ DELETE_CONFIRM_WORD }}</strong></label>
      <input id="ad-in" ref="input" v-model="text" type="text" class="ad-in" autocomplete="off" autocapitalize="characters" autocorrect="off" spellcheck="false"
        :placeholder="DELETE_CONFIRM_WORD" :disabled="step === 'deleting'" enterkeyhint="done" @keydown.enter.prevent="confirmDelete" />
      <p v-if="err" class="text-sm text-red-400" role="alert">{{ err }}</p>
      <button type="button" class="ad-danger" :disabled="!canConfirm || step === 'deleting'" @click="confirmDelete">
        <span v-if="step === 'deleting'" class="ad-spin" aria-hidden="true"></span>
        {{ step === 'deleting' ? 'Borrando tu cuenta…' : 'Borrar mi cuenta para siempre' }}
      </button>
      <button type="button" class="ad-cancel" :disabled="step === 'deleting'" @click="goBack">Cancelar</button>
      <p v-if="step === 'deleting'" class="text-[12.5px] text-slate-500 text-center" role="status">No cierres la app. Tarda unos segundos.</p>
    </section>
  </div>
</template>

<style scoped>
.ad-page { max-width: 32rem; margin: 0 auto; padding: 0 16px calc(24px + env(safe-area-inset-bottom, 0px)); color: #e2e8f0; }
.ad-head { display: flex; align-items: center; gap: 4px; min-height: 56px; margin-left: -8px; }
.ad-back { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; color: #e2e8f0; }
.ad-body { display: flex; flex-direction: column; gap: 12px; }
.ad-hero { display: flex; align-items: center; gap: 12px; padding: 14px; border-radius: 16px; background: rgba(220,38,38,0.1); border: 1px solid rgba(248,113,113,0.35); }
.ad-hero-ic { flex-shrink: 0; width: 46px; height: 46px; border-radius: 14px; display: grid; place-items: center; background: rgba(248,113,113,0.18); color: #fca5a5; }
.ad-h2 { margin-top: 6px; font-size: 12px; font-weight: 800; letter-spacing: .6px; text-transform: uppercase; color: #94a3b8; }
.ad-list { display: flex; flex-direction: column; gap: 8px; }
.ad-li { display: flex; gap: 10px; align-items: flex-start; font-size: 14px; line-height: 1.4; color: #cbd5e1; }
.ad-li svg { flex-shrink: 0; margin-top: 2px; }
.ad-box { padding: 14px; border-radius: 16px; background: rgba(255,255,255,0.04); border: 1px solid rgba(255,255,255,0.1); font-size: 14px; line-height: 1.45; color: #cbd5e1; }
.ad-box.is-warn { background: rgba(251,191,36,0.08); border-color: rgba(251,191,36,0.45); }
.ad-store { min-height: 44px; padding: 0 10px; border-radius: 12px; display: flex; align-items: center; justify-content: center; text-align: center; border: 1px solid rgba(255,255,255,0.16); font-size: 13px; font-weight: 700; color: #f1f5f9; }
.ad-danger { min-height: 52px; margin-top: 6px; border-radius: 14px; background: #dc2626; color: #fff; font-weight: 800; font-size: 15px; display: flex; align-items: center; justify-content: center; gap: 10px; }
.ad-danger:disabled { opacity: .4; }
.ad-cancel { min-height: 48px; border-radius: 14px; border: 1px solid rgba(255,255,255,0.14); color: #e2e8f0; font-weight: 700; }
.ad-cancel:disabled, .ad-back:disabled { opacity: .4; }
.ad-in { min-height: 52px; border-radius: 12px; border: 1px solid rgba(255,255,255,0.16); background: #0b1220; color: #f1f5f9; padding: 0 14px; font-size: 17px; letter-spacing: 3px; outline: none; }
.ad-in:focus { border-color: #f87171; box-shadow: 0 0 0 3px rgba(248,113,113,0.2); }
.ad-spin { width: 18px; height: 18px; border-radius: 50%; border: 2.5px solid rgba(255,255,255,0.35); border-top-color: #fff; animation: ad-spin .8s linear infinite; }
@keyframes ad-spin { to { transform: rotate(360deg); } }
@media (prefers-reduced-motion: reduce) { .ad-spin { animation-duration: 2.4s; } }
</style>
