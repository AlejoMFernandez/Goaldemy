<script setup>
/**
 * AJUSTES DE NOTIFICACIONES PUSH — bloque para la hoja de Ajustes.
 * Se engancha con una línea en SettingsSheet. Si no hay soporte (web/PWA,
 * VITE_PUSH_ENABLED apagado, plugin ausente) no renderiza nada.
 *   · Permiso sin pedir → botón "Activar avisos" (pide el permiso del sistema).
 *   · Permiso negado    → texto de cómo activarlo desde el celu.
 *   · Permiso dado      → un switch por tipo (racha, sobre, ranking).
 */
import { ref, onMounted } from 'vue'
import { pushSupported, pushPermission, enablePush, getPushPrefs, setPushPref, PUSH_KINDS, DENIED_HELP } from '../../services/push'
import { tap } from '../../services/haptics'

const supported = pushSupported()
const perm = ref('prompt')
const prefs = ref({})
const busy = ref(false)

async function refresh() {
  perm.value = await pushPermission()
  if (perm.value === 'granted') prefs.value = await getPushPrefs()
}
onMounted(() => { if (supported) refresh() })

async function activate() {
  if (busy.value) return
  tap()
  busy.value = true
  perm.value = await enablePush()
  if (perm.value === 'granted') prefs.value = await getPushPrefs()
  busy.value = false
}
function toggle(key) {
  tap()
  const v = !prefs.value[key]
  prefs.value = { ...prefs.value, [key]: v }
  setPushPref(key, v)
}
</script>

<template>
  <div v-if="supported && perm !== 'unsupported'" class="ps" role="group" aria-labelledby="ps-t">
    <div class="ps-head">
      <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#94a3b8" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 16V11a6 6 0 0112 0v5l2 2H4zM10 21h4"/></svg>
      <span id="ps-t" class="flex-1 text-sm font-semibold">Avisos en el celu</span>
      <button v-if="perm === 'prompt'" type="button" class="ps-on" :disabled="busy" @click="activate">{{ busy ? 'Activando…' : 'Activar' }}</button>
    </div>
    <p v-if="perm === 'denied'" class="ps-help">Los avisos están apagados. {{ DENIED_HELP }}</p>
    <template v-else-if="perm === 'granted'">
      <div v-for="k in PUSH_KINDS" :key="k.key" class="ps-row">
        <span class="flex-1 flex flex-col">
          <span class="text-[13.5px] font-semibold text-slate-100">{{ k.label }}</span>
          <span class="text-[11.5px] text-slate-500">{{ k.sub }}</span>
        </span>
        <button type="button" role="switch" :aria-checked="!!prefs[k.key]" :aria-label="k.label" class="ps-switch" @click="toggle(k.key)">
          <span class="ps-track" :class="prefs[k.key] ? 'is-on' : ''"><span class="ps-knob"></span></span>
        </button>
      </div>
    </template>
  </div>
</template>

<style scoped>
.ps { border-radius: 16px; background: rgba(255,255,255,0.04); border: 1px solid rgba(255,255,255,0.08); overflow: hidden; color: #f1f5f9; }
.ps-head { min-height: 52px; padding: 0 8px 0 12px; display: flex; align-items: center; gap: 10px; }
.ps-on { min-height: 44px; min-width: 44px; padding: 0 16px; border-radius: 12px; background: linear-gradient(180deg, #34d399, #059669); color: #022c22; font-weight: 800; font-size: 13px; }
.ps-on:disabled { opacity: .6; }
.ps-help { padding: 0 12px 12px 40px; font-size: 12.5px; color: #94a3b8; line-height: 1.4; }
.ps-row { min-height: 52px; padding: 4px 8px 4px 40px; display: flex; align-items: center; gap: 10px; border-top: 1px solid rgba(255,255,255,0.06); }
.ps-switch { width: 60px; height: 44px; display: grid; place-items: center; flex-shrink: 0; }
.ps-track { position: relative; width: 46px; height: 28px; border-radius: 999px; background: #334155; display: block; transition: background .18s ease; }
.ps-track.is-on { background: linear-gradient(90deg, #22c55e, #4ade80); }
.ps-knob { position: absolute; top: 3px; left: 3px; width: 22px; height: 22px; border-radius: 50%; background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,0.4); transition: transform .18s ease; }
.is-on .ps-knob { transform: translateX(18px); }
.ps-switch:focus-visible, .ps-on:focus-visible { outline: 2px solid #6ee7b7; outline-offset: 2px; border-radius: 12px; }
@media (prefers-reduced-motion: reduce) { .ps-track, .ps-knob { transition: none; } }
</style>
