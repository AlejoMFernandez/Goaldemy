<script setup>
/**
 * PANTALLA PREVIA DE NOTIFICACIONES (antes del permiso del sistema).
 * La monta services/push.js después de la primera partida terminada; nunca al
 * abrir la app. Emite done('yes' | 'later'). Recién con "Sí, avisame" se pide
 * el permiso real (así el "No" del sistema no se quema de entrada).
 */
import { ref, onMounted, onBeforeUnmount } from 'vue'
import { tap, success } from '../../services/haptics'

const emit = defineEmits(['done'])
const open = ref(false)
const yesBtn = ref(null)

function close(answer) {
  if (!open.value) return
  answer === 'yes' ? success() : tap()
  open.value = false
  emit('done', answer)
}
function onKey(e) { if (e.key === 'Escape') close('later') }
onMounted(() => {
  requestAnimationFrame(() => { open.value = true; setTimeout(() => yesBtn.value?.focus(), 350) })
  document.addEventListener('keydown', onKey)
})
onBeforeUnmount(() => document.removeEventListener('keydown', onKey))

const ITEMS = [
  { t: 'Racha en peligro', s: 'Te avisamos antes de que se corte.', c: '#fb923c', d: 'M12 3c1 4 5 5.5 5 10a5 5 0 01-10 0c0-2.5 1.5-3.5 2-5.5 1.5 1 2 2.5 2 3.5 1-1.5 1-4.5 1-8z' },
  { t: 'Sobre del día listo', s: 'Para que no te quede sin abrir.', c: '#fcd34d', d: 'M3 7l9 6 9-6M3 7v11h18V7M3 7h18' },
  { t: 'Te pasaron en el ranking', s: 'Y vas a querer recuperar el puesto.', c: '#a78bfa', d: 'M4 18l5-5 4 4 7-8M20 9V4h-5' },
]
</script>

<template>
  <div class="pp-root">
    <Transition name="pp-fade">
      <div v-if="open" class="pp-scrim" aria-hidden="true" @click="close('later')"></div>
    </Transition>
    <Transition name="pp-up">
      <section v-if="open" class="pp-sheet" role="dialog" aria-modal="true" aria-labelledby="pp-t" aria-describedby="pp-d">
        <div class="pp-glow" aria-hidden="true"></div>
        <div class="pp-hero" aria-hidden="true">
          <span class="pp-ring"></span>
          <span class="pp-bell">
            <svg width="38" height="38" viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M6 16V11a6 6 0 0112 0v5l2 2H4zM10 21h4"/></svg>
          </span>
          <span class="pp-dot">1</span>
        </div>

        <h2 id="pp-t" class="pp-title">¿TE AVISAMOS?</h2>
        <p id="pp-d" class="pp-sub">Sólo lo que importa, nada de spam. Lo cambiás cuando quieras en Ajustes.</p>

        <ul class="pp-list">
          <li v-for="(it, i) in ITEMS" :key="it.t" class="pp-item" :style="{ animationDelay: (0.12 + i * 0.08) + 's' }">
            <span class="pp-ic" :style="{ background: it.c + '26', color: it.c }">
              <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path :d="it.d"/></svg>
            </span>
            <span class="flex flex-col">
              <span class="text-[14px] font-bold text-white leading-tight">{{ it.t }}</span>
              <span class="text-[12.5px] text-slate-400">{{ it.s }}</span>
            </span>
          </li>
        </ul>

        <button ref="yesBtn" type="button" class="pp-yes" @click="close('yes')">SÍ, AVISAME</button>
        <button type="button" class="pp-later" @click="close('later')">Ahora no</button>
      </section>
    </Transition>
  </div>
</template>

<style scoped>
.pp-root { position: fixed; inset: 0; z-index: 90; pointer-events: none; }
.pp-scrim { position: absolute; inset: 0; background: rgba(2,6,23,0.74); pointer-events: auto; }
.pp-sheet {
  position: absolute; left: 0; right: 0; bottom: 0; margin: 0 auto; width: 100%; max-width: 28rem; pointer-events: auto; overflow: hidden;
  display: flex; flex-direction: column; gap: 12px; color: #f1f5f9;
  padding: 26px 18px calc(18px + env(safe-area-inset-bottom, 0px));
  border-radius: 26px 26px 0 0; background: #0b1220; border-top: 1px solid rgba(255,255,255,0.12); box-shadow: 0 -24px 48px rgba(0,0,0,0.55);
}
@media (min-width: 640px) { .pp-sheet { bottom: 50%; transform: translateY(50%); border-radius: 26px; border: 1px solid rgba(255,255,255,0.12); } }
.pp-glow { position: absolute; inset: 0; pointer-events: none; background: radial-gradient(70% 38% at 50% 0%, rgba(16,185,129,0.26), transparent 72%); }
.pp-hero { position: relative; width: 84px; height: 84px; margin: 0 auto 4px; display: grid; place-items: center; }
.pp-ring { position: absolute; inset: 0; border-radius: 50%; border: 2px solid rgba(52,211,153,0.45); animation: pp-ring 2.2s ease-out infinite; }
.pp-bell { position: relative; width: 72px; height: 72px; border-radius: 24px; display: grid; place-items: center; background: linear-gradient(160deg, #34d399, #047857); box-shadow: 0 12px 28px rgba(16,185,129,0.4), inset 0 1px 0 rgba(255,255,255,0.3); animation: pp-ring-bell 1.6s ease-in-out .5s 2; transform-origin: 50% 10%; }
.pp-dot { position: absolute; top: 2px; right: 0; min-width: 24px; height: 24px; border-radius: 999px; background: #f43f5e; border: 2px solid #0b1220; font-size: 12px; font-weight: 800; line-height: 20px; text-align: center; color: #fff; }
.pp-title { position: relative; text-align: center; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 32px; line-height: 1; letter-spacing: .5px; color: #fff; }
.pp-sub { position: relative; text-align: center; font-size: 13.5px; color: #94a3b8; line-height: 1.4; margin-top: -4px; }
.pp-list { position: relative; display: flex; flex-direction: column; gap: 8px; margin: 4px 0; }
.pp-item { display: flex; align-items: center; gap: 12px; min-height: 54px; padding: 8px 12px; border-radius: 14px; background: rgba(255,255,255,0.04); border: 1px solid rgba(255,255,255,0.08); animation: pp-in .4s cubic-bezier(.16,1,.3,1) both; }
.pp-ic { flex-shrink: 0; width: 34px; height: 34px; border-radius: 11px; display: grid; place-items: center; }
.pp-yes { position: relative; min-height: 52px; border-radius: 14px; background: linear-gradient(180deg, #34d399, #059669); color: #022c22; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 21px; letter-spacing: .6px; box-shadow: 0 10px 22px rgba(16,185,129,0.35); transition: transform .12s ease; }
.pp-yes:active { transform: scale(.98); }
.pp-later { position: relative; min-height: 44px; color: #94a3b8; font-weight: 600; font-size: 14px; }
.pp-yes:focus-visible, .pp-later:focus-visible { outline: 2px solid #6ee7b7; outline-offset: 2px; }
@keyframes pp-ring { 0% { transform: scale(.85); opacity: .9; } 100% { transform: scale(1.35); opacity: 0; } }
@keyframes pp-ring-bell { 0%, 100% { rotate: 0deg; } 15% { rotate: 14deg; } 30% { rotate: -12deg; } 45% { rotate: 8deg; } 60% { rotate: -5deg; } 75% { rotate: 2deg; } }
@keyframes pp-in { from { opacity: 0; transform: translateY(10px); } to { opacity: 1; transform: none; } }
.pp-fade-enter-active, .pp-fade-leave-active { transition: opacity .24s ease; }
.pp-fade-enter-from, .pp-fade-leave-to { opacity: 0; }
.pp-up-enter-active { transition: transform .38s cubic-bezier(.16,1,.3,1), opacity .3s ease; }
.pp-up-leave-active { transition: transform .22s ease-in, opacity .22s ease-in; }
.pp-up-enter-from, .pp-up-leave-to { transform: translateY(48px); opacity: 0; }
@media (min-width: 640px) { .pp-up-enter-from, .pp-up-leave-to { transform: translateY(calc(50% + 24px)); } }
@media (prefers-reduced-motion: reduce) {
  .pp-ring, .pp-bell, .pp-item { animation: none; }
  .pp-up-enter-active, .pp-up-leave-active { transition: opacity .15s ease; }
  .pp-up-enter-from, .pp-up-leave-to { transform: none; }
  @media (min-width: 640px) { .pp-up-enter-from, .pp-up-leave-to { transform: translateY(50%); } }
}
</style>
