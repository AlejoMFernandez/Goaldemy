<script setup>
/**
 * HOJA DE REPORTE — reportar un mensaje o un usuario (Apple 1.2 / Google UGC).
 * Motivo obligatorio + texto opcional (máx. 500) + "bloquear también".
 * Hace la RPC report_content (services/moderation.js). El texto del mensaje
 * lo copia el servidor: acá no se manda.
 */
import { ref, computed, watch, nextTick, onBeforeUnmount } from 'vue'
import { REPORT_REASONS, reportContent, blockUser, isBlockedSync } from '../../services/moderation'
import { tap, success as hapticSuccess, error as hapticError } from '../../services/haptics'

const props = defineProps({
  open: { type: Boolean, default: false },
  source: { type: String, default: 'dm' },        // 'dm' | 'global_chat' | 'profile'
  userId: { type: String, default: null },
  userName: { type: String, default: 'este usuario' },
  messageId: { type: String, default: null },      // null = reportar al usuario
  messagePreview: { type: String, default: '' },
})
const emit = defineEmits(['close', 'done'])

const reason = ref('')
const details = ref('')
const alsoBlock = ref(true)
const busy = ref(false)
const err = ref('')
const sent = ref(false)
const reasonsEl = ref(null)

const isMessage = computed(() => !!props.messageId)
const alreadyBlocked = computed(() => isBlockedSync(props.userId))
const title = computed(() => isMessage.value ? 'Reportar mensaje' : `Reportar a ${props.userName}`)

watch(() => props.open, (v) => {
  if (!v) return
  reason.value = ''; details.value = ''; alsoBlock.value = true; err.value = ''; sent.value = false; busy.value = false
  document.addEventListener('keydown', onKey)
  nextTick(() => reasonsEl.value?.querySelector('input')?.focus())
}, { immediate: true })
watch(() => props.open, (v) => { if (!v) document.removeEventListener('keydown', onKey) })
onBeforeUnmount(() => document.removeEventListener('keydown', onKey))

function onKey(e) { if (e.key === 'Escape') close() }
function close() { if (!busy.value) emit('close') }

async function submit() {
  if (!reason.value || busy.value) return
  tap()
  busy.value = true; err.value = ''
  const res = await reportContent({
    source: props.source, userId: props.userId, messageId: props.messageId,
    reason: reason.value, details: details.value,
  })
  if (!res.ok) {
    busy.value = false
    err.value = res.unavailable ? 'Los reportes todavía no están disponibles. Escribinos por mail.' : res.error
    hapticError()
    return
  }
  let blocked = false
  if (alsoBlock.value && !alreadyBlocked.value && props.userId) {
    const b = await blockUser(props.userId)
    blocked = b.ok
  }
  busy.value = false
  sent.value = true
  hapticSuccess()
  emit('done', { blocked })
}
</script>

<template>
  <Teleport to="body">
    <Transition name="rs-fade">
      <div v-if="open" class="rs-scrim" aria-hidden="true" @click="close"></div>
    </Transition>
    <Transition name="rs-up">
      <section v-if="open" class="rs-sheet" role="dialog" aria-modal="true" aria-labelledby="rs-title">
        <span class="rs-grab" aria-hidden="true"></span>

        <template v-if="!sent">
          <h2 id="rs-title" class="font-display font-bold text-lg text-white">{{ title }}</h2>
          <p v-if="isMessage && messagePreview" class="rs-quote">“{{ messagePreview.length > 140 ? messagePreview.slice(0, 140) + '…' : messagePreview }}”</p>
          <p class="text-[13px] text-slate-400 leading-snug">Contanos qué pasó. Lo revisamos a mano y {{ userName }} no se entera de que fuiste vos.</p>

          <fieldset ref="reasonsEl" class="rs-reasons">
            <legend class="sr-only">Motivo</legend>
            <label v-for="r in REPORT_REASONS" :key="r.key" class="rs-reason" :class="reason === r.key ? 'is-on' : ''">
              <input v-model="reason" type="radio" name="rs-reason" :value="r.key" class="rs-radio" :disabled="busy" />
              <span>{{ r.label }}</span>
            </label>
          </fieldset>

          <label for="rs-details" class="text-xs font-bold text-slate-300">Detalle (opcional)</label>
          <textarea id="rs-details" v-model="details" class="rs-text" rows="3" maxlength="500" placeholder="¿Algo más que tengamos que saber?" :disabled="busy"></textarea>
          <span class="self-end text-[11px] text-slate-500">{{ details.length }}/500</span>

          <label v-if="userId && !alreadyBlocked" class="rs-check">
            <input v-model="alsoBlock" type="checkbox" :disabled="busy" />
            <span>Bloquear también a {{ userName }}</span>
          </label>

          <p v-if="err" class="text-sm text-red-400" role="alert">{{ err }}</p>

          <div class="grid grid-cols-2 gap-2 mt-1">
            <button type="button" class="rs-no" :disabled="busy" @click="close">Cancelar</button>
            <button type="button" class="rs-yes" :disabled="!reason || busy" @click="submit">{{ busy ? 'Enviando…' : 'Mandar reporte' }}</button>
          </div>
        </template>

        <template v-else>
          <div class="rs-ok" aria-hidden="true">
            <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12l5 5 9-10"/></svg>
          </div>
          <h2 id="rs-title" class="font-display font-bold text-lg text-white text-center">¡Gracias por avisar!</h2>
          <p class="text-[13px] text-slate-300 text-center leading-snug" role="status">
            Vamos a revisar el reporte. Si rompe las reglas, sacamos el contenido y podemos suspender la cuenta.
          </p>
          <button type="button" class="rs-yes mt-2" @click="emit('close')">Listo</button>
        </template>
      </section>
    </Transition>
  </Teleport>
</template>

<style scoped>
.rs-scrim { position: fixed; inset: 0; z-index: 80; background: rgba(2,6,23,0.72); }
.rs-sheet {
  position: fixed; left: 0; right: 0; bottom: 0; z-index: 81; margin: 0 auto; width: 100%; max-width: 32rem; max-height: 92dvh; overflow-y: auto;
  box-sizing: border-box; display: flex; flex-direction: column; gap: 10px;
  padding: 10px 16px calc(16px + env(safe-area-inset-bottom, 0px));
  border-radius: 24px 24px 0 0; background: #0f172a; border-top: 1px solid rgba(255,255,255,0.12); box-shadow: 0 -20px 40px rgba(0,0,0,0.5); color: #f1f5f9;
}
.rs-grab { align-self: center; width: 42px; height: 5px; border-radius: 999px; background: rgba(255,255,255,0.22); margin-bottom: 4px; }
.rs-quote { padding: 8px 12px; border-radius: 12px; background: #16213a; border: 1px solid rgba(255,255,255,0.08); font-size: 13px; color: #cbd5e1; overflow-wrap: anywhere; }
.rs-reasons { display: flex; flex-direction: column; gap: 6px; border: 0; padding: 0; margin: 0; }
.rs-reason { min-height: 44px; display: flex; align-items: center; gap: 10px; padding: 0 12px; border-radius: 12px; border: 1px solid rgba(255,255,255,0.1); background: rgba(255,255,255,0.03); font-size: 14px; font-weight: 600; }
.rs-reason.is-on { border-color: rgba(248,113,113,0.7); background: rgba(248,113,113,0.1); }
.rs-radio { width: 18px; height: 18px; accent-color: #f87171; }
.rs-text { border-radius: 12px; border: 1px solid rgba(255,255,255,0.14); background: #0b1220; color: #f1f5f9; padding: 10px 12px; font-size: 15px; outline: none; resize: vertical; }
.rs-text:focus { border-color: #f87171; }
.rs-check { min-height: 44px; display: flex; align-items: center; gap: 10px; font-size: 14px; font-weight: 600; color: #e2e8f0; }
.rs-check input { width: 20px; height: 20px; accent-color: #f87171; }
.rs-no { min-height: 48px; border-radius: 12px; border: 1px solid rgba(255,255,255,0.14); color: #e2e8f0; font-weight: 700; }
.rs-yes { min-height: 48px; border-radius: 12px; background: #dc2626; color: #fff; font-weight: 800; }
.rs-yes:disabled, .rs-no:disabled { opacity: .4; }
.rs-ok { align-self: center; width: 56px; height: 56px; border-radius: 50%; display: grid; place-items: center; background: rgba(34,197,94,0.15); color: #4ade80; margin-top: 6px; }
.rs-fade-enter-active, .rs-fade-leave-active { transition: opacity .2s ease; }
.rs-fade-enter-from, .rs-fade-leave-to { opacity: 0; }
.rs-up-enter-active { transition: transform .3s cubic-bezier(.16,1,.3,1), opacity .3s ease; }
.rs-up-leave-active { transition: transform .18s ease-in, opacity .18s ease-in; }
.rs-up-enter-from, .rs-up-leave-to { transform: translateY(40px); opacity: 0; }
@media (prefers-reduced-motion: reduce) {
  .rs-up-enter-active, .rs-up-leave-active { transition: opacity .12s ease; }
  .rs-up-enter-from, .rs-up-leave-to { transform: none; }
}
</style>
