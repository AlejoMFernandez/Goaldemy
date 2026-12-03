<script setup>
import { computed } from 'vue'
import { notificationsState, removeNotification } from '../stores/notifications'
import { requestOpenChat } from '../stores/sidebar'
import UserAvatar from './common/UserAvatar.vue'

// Los mensajes de amigos van arriba (bajan como aviso del celular); el resto, abajo.
const items = computed(() => notificationsState.items.filter(n => n.type !== 'dm'))
const dms = computed(() => notificationsState.items.filter(n => n.type === 'dm'))

// Deslizar hacia arriba (o al costado) para descartar.
const drag = { id: null, x0: 0, y0: 0, el: null }
function onDown(n, e) { drag.id = n.id; drag.x0 = e.clientX; drag.y0 = e.clientY; drag.el = e.currentTarget; drag.moved = false }
function onMove(e) {
  if (!drag.el) return
  const dx = e.clientX - drag.x0, dy = Math.min(0, e.clientY - drag.y0)
  if (Math.abs(dx) > 6 || dy < -6) drag.moved = true
  drag.el.style.transform = `translate(${dx}px, ${dy}px)`
  drag.el.style.opacity = String(Math.max(0.2, 1 - (Math.abs(dx) + Math.abs(dy)) / 220))
}
function onUp(n) {
  if (!drag.el) return
  const el = drag.el
  const t = el.style.transform.match(/-?\d+(\.\d+)?/g) || ['0', '0']
  const far = Math.abs(+t[0]) > 90 || +t[1] < -40
  el.style.transform = ''; el.style.opacity = ''
  drag.el = null
  if (far) removeNotification(n.id)
}
function onDmClick(n) {
  if (drag.moved) { drag.moved = false; return }
  onToastClick(n)
}

const STYLES = {
  error: { ring: 'ring-red-400/30', bg: 'bg-red-500/10', text: 'text-red-300', border: 'border-red-500/20' },
  success: { ring: 'ring-emerald-400/30', bg: 'bg-emerald-500/10', text: 'text-emerald-300', border: 'border-emerald-500/20' },
  info: { ring: 'ring-cyan-400/30', bg: 'bg-cyan-500/10', text: 'text-cyan-300', border: 'border-cyan-500/20' },
  dm: { ring: 'ring-violet-400/30', bg: 'bg-violet-500/10', text: 'text-violet-300', border: 'border-violet-400/25' },
}
const styleFor = (type) => STYLES[type] || STYLES.info

const labelFor = (type) => {
  if (type === 'error') return 'Error'
  if (type === 'success') return 'Listo'
  return 'Info'
}

function onToastClick(n) {
  if (n.type !== 'dm') return
  if (n.peerId) requestOpenChat(n.peerId)
  removeNotification(n.id)
}
</script>

<template>
  <!-- Mensajes de amigos: arriba, dorado, con "Responder" -->
  <div class="dm-toasts" aria-live="polite">
    <transition-group name="dmt" tag="div" class="flex flex-col gap-2">
      <div v-for="n in dms" :key="n.id" class="dmt" role="button" tabindex="0" :aria-label="`Mensaje de ${n.title}: ${n.message}. Tocá para responder`"
        @click="onDmClick(n)" @keydown.enter="onToastClick(n)"
        @pointerdown="onDown(n, $event)" @pointermove="onMove" @pointerup="onUp(n)" @pointercancel="onUp(n)">
        <UserAvatar :size="40" :avatar-url="n.avatarUrl" :initial="n.initial" :frame-key="n.frameKey" :icon-glyph="n.iconGlyph" :icon-bg="n.iconBg" :level="n.level ?? null" :streak="n.streak || 0" class="shrink-0" />
        <div class="min-w-0 flex-1">
          <p class="dmt-name">{{ n.title }}</p>
          <p class="dmt-msg">{{ n.message }}</p>
        </div>
        <span class="dmt-cta">Responder</span>
        <i class="dmt-timer" aria-hidden="true"></i>
      </div>
    </transition-group>
  </div>

  <div class="fixed bottom-3 right-5 z-50 w-80 max-w-[90vw]">
    <!-- El gap va acá, directo en el tag que renderiza transition-group —
         antes estaba en un div contenedor de afuera que solo tenía UN hijo
         (el propio wrapper de transition-group), así que nunca hacía nada. -->
    <transition-group name="toast" tag="div" class="flex flex-col gap-3">
      <div
        v-for="n in items"
        :key="n.id"
        class="rounded-2xl backdrop-blur-xl p-3 shadow-2xl flex items-start gap-3 border bg-slate-900/85"
        :class="[styleFor(n.type).border, n.type === 'dm' ? 'cursor-pointer hover:border-violet-400/50 hover:bg-slate-900 transition' : '']"
        @click="onToastClick(n)"
      >
          <UserAvatar v-if="n.type === 'dm'" :size="32" :avatar-url="n.avatarUrl" :initial="n.initial" :frame-key="n.frameKey" :icon-glyph="n.iconGlyph" :icon-bg="n.iconBg" :level="n.level ?? null" :streak="n.streak || 0" class="shrink-0" />
          <div v-else class="shrink-0 w-8 h-8 rounded-full ring-1 grid place-items-center"
            :class="[styleFor(n.type).bg, styleFor(n.type).ring]"
          >
            <svg v-if="n.type === 'error'" class="w-4 h-4" :class="styleFor(n.type).text" viewBox="0 0 24 24" fill="none" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="1.75" d="M12 9v3.75m-9.303 3.376c-.866 1.5.217 3.374 1.948 3.374h14.71c1.73 0 2.813-1.874 1.948-3.374L13.949 3.378c-.866-1.5-3.032-1.5-3.898 0L2.697 16.126ZM12 15.75h.007v.008H12v-.008Z" />
            </svg>
            <svg v-else-if="n.type === 'success'" class="w-4 h-4" :class="styleFor(n.type).text" viewBox="0 0 24 24" fill="none" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="1.75" d="M9 12.75L11.25 15 15 9.75M21 12a9 9 0 11-18 0 9 9 0 0118 0Z" />
            </svg>
            <svg v-else class="w-4 h-4" :class="styleFor(n.type).text" viewBox="0 0 24 24" fill="none" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="1.75" d="M11.25 11.25l.041-.02a.75.75 0 011.063.852l-.708 2.836a.75.75 0 001.063.853l.041-.021M21 12a9 9 0 11-18 0 9 9 0 0118 0Zm-9-3.75h.008v.008H12V8.25Z" />
            </svg>
          </div>
          <div class="min-w-0 flex-1">
            <p class="text-xs font-semibold" :class="n.type === 'dm' ? 'text-violet-300' : styleFor(n.type).text">{{ n.type === 'dm' ? n.title : labelFor(n.type) }}</p>
            <p class="text-[13px] text-slate-200 whitespace-normal break-words leading-snug mt-0.5">{{ n.type === 'dm' ? n.message : n.title }}</p>
          </div>
        <button @click.stop="removeNotification(n.id)" class="shrink-0 text-slate-500 hover:text-slate-300 transition mt-0.5" aria-label="Cerrar">
          <svg class="w-3.5 h-3.5" viewBox="0 0 24 24" fill="none" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
          </svg>
        </button>
      </div>
    </transition-group>
  </div>
</template>

<style scoped>
.dm-toasts {
  position: fixed; z-index: 60; left: 10px; right: 10px; top: calc(env(safe-area-inset-top, 0px) + 8px);
  pointer-events: none;
}
@media (min-width: 1024px) { .dm-toasts { left: auto; right: 112px; top: 84px; width: 360px; } }
.dmt {
  pointer-events: auto; position: relative; overflow: hidden; touch-action: pan-y;
  display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-radius: 16px; cursor: pointer;
  background: #141a38; border: 1px solid rgba(252, 211, 77, .35); box-shadow: 0 14px 30px rgba(0, 0, 0, .5);
  transition: transform .2s ease, opacity .2s ease, border-color .2s;
}
.dmt:hover { border-color: rgba(252, 211, 77, .7); }
.dmt:focus-visible { outline: 3px solid #fcd34d; outline-offset: 2px; }
.dmt-name { font-weight: 800; font-size: 13.5px; color: #fff; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.dmt-msg { font-size: 13px; color: #cbd5e1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.dmt-cta { flex-shrink: 0; min-height: 36px; padding: 0 10px; display: inline-flex; align-items: center; border-radius: 10px; background: rgba(252, 211, 77, .12); color: #fcd34d; font-weight: 800; font-size: 12px; }
.dmt-timer { position: absolute; left: 0; bottom: 0; height: 2px; width: 100%; background: #fcd34d; transform-origin: left; animation: dmt-timer 6s linear forwards; opacity: .6; }
@keyframes dmt-timer { to { transform: scaleX(0); } }
.dmt-enter-active { transition: opacity .35s, transform .45s cubic-bezier(.22, 1.2, .36, 1); }
.dmt-leave-active { transition: opacity .2s ease, transform .25s ease; }
.dmt-enter-from, .dmt-leave-to { opacity: 0; transform: translateY(-24px) scale(.96); }
.dmt-move { transition: transform .3s cubic-bezier(.16, 1, .3, 1); }
@media (prefers-reduced-motion: reduce) {
  .dmt-timer { animation: none; }
  .dmt-enter-active, .dmt-leave-active { transition: opacity .15s; }
  .dmt-enter-from, .dmt-leave-to { transform: none; }
}

.toast-enter-active {
  transition: opacity 0.35s cubic-bezier(0.16, 1, 0.3, 1), transform 0.35s cubic-bezier(0.16, 1, 0.3, 1);
}
.toast-leave-active {
  transition: opacity 0.2s ease, transform 0.2s ease;
}
.toast-move {
  transition: transform 0.3s cubic-bezier(0.16, 1, 0.3, 1);
}
.toast-enter-from {
  opacity: 0;
  transform: translateY(8px);
}
.toast-leave-to {
  opacity: 0;
  transform: translateX(12px);
}
</style>
