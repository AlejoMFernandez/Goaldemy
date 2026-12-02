<script setup>
// Widget de Cloudflare Turnstile. En modo "managed" casi siempre pasa solo
// (no muestra nada); si Cloudflare duda, aparece la casilla para tocar.
// Emite el token cuando está listo y null cuando vence o falla.
import { onMounted, onBeforeUnmount, ref } from 'vue'
import { TURNSTILE_SITE_KEY, loadTurnstile } from '../../services/captcha'

const emit = defineEmits(['token'])
const el = ref(null)
const failed = ref(false)
let widgetId = null

onMounted(async () => {
  const ts = await loadTurnstile()
  if (!ts || !el.value) { failed.value = true; emit('token', null); return }
  widgetId = ts.render(el.value, {
    sitekey: TURNSTILE_SITE_KEY,
    theme: 'dark',
    size: 'flexible',
    appearance: 'interaction-only',
    language: 'es',
    action: 'auth',
    callback: (t) => { failed.value = false; emit('token', t) },
    'expired-callback': () => { emit('token', null); try { ts.reset(widgetId) } catch {} },
    'error-callback': () => { failed.value = true; emit('token', null) },
  })
})

onBeforeUnmount(() => {
  try { if (widgetId != null) window.turnstile?.remove(widgetId) } catch {}
})

/** Los tokens son de un solo uso: hay que pedir otro después de cada intento. */
function reset() {
  emit('token', null)
  try { if (widgetId != null) window.turnstile?.reset(widgetId) } catch {}
}
defineExpose({ reset })
</script>

<template>
  <div class="ts-wrap">
    <div ref="el" class="ts-box" />
    <p v-if="failed" class="ts-fail" role="status">
      No pudimos cargar la verificación anti-bots. Revisá tu conexión y recargá la página.
    </p>
  </div>
</template>

<style scoped>
.ts-wrap { width: 100%; }
.ts-box:empty { display: none; }
.ts-box { display: flex; justify-content: center; }
.ts-fail { margin: 0; font-size: 12px; line-height: 1.4; color: rgb(252 165 165); text-align: center; }
</style>
