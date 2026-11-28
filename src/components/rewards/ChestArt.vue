<script setup>
/**
 * COFRE DEL VESTUARIO — arte SVG propio (madera, flejes metálicos y un escudo
 * con pelota al frente). La rareza sólo cambia el brillo que sale por la ranura
 * de la tapa y el aura (colores de services/rarity.js).
 *  state: 'idle' (respira) · 'shake' (tiembla, más fuerte cuanto más rara) · 'open' (la tapa salta)
 */
import { computed, useId } from 'vue'
import { rarityOf } from '../../services/rarity'

const props = defineProps({
  size: { type: Number, default: 120 },
  rarity: { type: String, default: '' },   // '' = sin revelar (brillo blanco tenue)
  state: { type: String, default: 'idle' },
})
const uid = 'ch' + useId().replace(/[^a-zA-Z0-9_-]/g, '')
const id = (n) => `${uid}-${n}`
const url = (n) => `url(#${id(n)})`
const r = computed(() => (props.rarity ? rarityOf(props.rarity) : { c: '#e2e8f0', light: '#ffffff', rgb: '226 232 240' }))
const level = computed(() => ({ common: 1, rare: 2, epic: 3, legendary: 4 }[props.rarity] || 1))
</script>

<template>
  <span class="chest" :class="['st-' + state, 'lv-' + level]" :style="{ width: size + 'px', height: size + 'px', '--rc': r.c, '--rl': r.light }" role="img" aria-label="Cofre">
    <span class="chest-aura" aria-hidden="true"></span>
    <svg viewBox="0 0 120 120" :width="size" :height="size" aria-hidden="true">
      <defs>
        <linearGradient :id="id('wood')" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" stop-color="#92400e" /><stop offset="1" stop-color="#451a03" />
        </linearGradient>
        <linearGradient :id="id('lid')" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" stop-color="#b45309" /><stop offset="1" stop-color="#78350f" />
        </linearGradient>
        <linearGradient :id="id('met')" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stop-color="#fef3c7" /><stop offset=".5" stop-color="#fbbf24" /><stop offset="1" stop-color="#b45309" />
        </linearGradient>
        <radialGradient :id="id('glow')" cx=".5" cy=".5" r=".5">
          <stop offset="0" :stop-color="r.light" /><stop offset=".6" :stop-color="r.c" stop-opacity=".8" /><stop offset="1" :stop-color="r.c" stop-opacity="0" />
        </radialGradient>
      </defs>
      <ellipse cx="60" cy="106" rx="40" ry="6" fill="#000" opacity=".35" />
      <!-- cuerpo -->
      <rect x="18" y="56" width="84" height="46" rx="6" :fill="url('wood')" stroke="#2a1003" stroke-width="2" />
      <path d="M18 70 H102 M18 86 H102" stroke="#2a1003" stroke-width="1.4" opacity=".5" />
      <rect x="28" y="56" width="8" height="46" :fill="url('met')" stroke="#78350f" stroke-width="1" />
      <rect x="84" y="56" width="8" height="46" :fill="url('met')" stroke="#78350f" stroke-width="1" />
      <!-- brillo de la ranura -->
      <rect class="chest-slit" x="20" y="52" width="80" height="6" rx="3" :fill="url('glow')" />
      <!-- tapa -->
      <g class="chest-lid">
        <path d="M16 56 V42 C16 26 34 18 60 18 C86 18 104 26 104 42 V56 Z" :fill="url('lid')" stroke="#2a1003" stroke-width="2" />
        <path d="M28 56 V36 C28 28 32 24 36 22 V56 Z" :fill="url('met')" stroke="#78350f" stroke-width="1" />
        <path d="M92 56 V36 C92 28 88 24 84 22 V56 Z" :fill="url('met')" stroke="#78350f" stroke-width="1" />
        <path d="M22 40 C30 28 46 24 60 24" fill="none" stroke="#fff" stroke-opacity=".22" stroke-width="2.4" stroke-linecap="round" />
      </g>
      <!-- escudo con pelota -->
      <path d="M60 46 L74 50 V62 C74 72 68 78 60 82 C52 78 46 72 46 62 V50 Z" :fill="url('met')" stroke="#78350f" stroke-width="1.6" />
      <circle cx="60" cy="63" r="8.5" fill="#fff" stroke="#1f2937" stroke-width="1.4" />
      <path d="M60 58.5 l4 2.9 -1.5 4.7 h-5 l-1.5 -4.7 z" fill="#1f2937" />
    </svg>
  </span>
</template>

<style scoped>
.chest { position: relative; display: inline-grid; place-items: center; }
.chest svg { position: relative; overflow: visible; }
.chest-aura {
  position: absolute; inset: 8%; border-radius: 50%; pointer-events: none;
  background: radial-gradient(circle, color-mix(in srgb, var(--rc) 55%, transparent), transparent 65%);
  opacity: .35; transition: opacity .3s ease;
}
.chest-slit { opacity: .55; transform-box: fill-box; transform-origin: center; }
.chest-lid { transform-box: view-box; }
.st-idle { animation: chest-breathe 2.6s ease-in-out infinite; }
.st-shake { animation: chest-shake .14s linear infinite; }
.st-shake.lv-2 { animation-duration: .11s; }
.st-shake.lv-3 { animation-duration: .09s; }
.st-shake.lv-4 { animation-duration: .07s; }
.st-shake .chest-aura { opacity: .8; animation: chest-aura .5s ease-in-out infinite alternate; }
.st-shake .chest-slit { opacity: 1; animation: chest-slit .3s ease-in-out infinite alternate; }
.st-open .chest-lid { transform-origin: 60px 56px; animation: chest-lid .45s cubic-bezier(.3,1.6,.5,1) forwards; }
.st-open .chest-aura { opacity: 1; transform: scale(1.4); transition: transform .4s ease, opacity .2s ease; }
.st-open .chest-slit { opacity: 1; }
@keyframes chest-breathe { 50% { transform: translateY(-3px) scale(1.02); } }
@keyframes chest-shake {
  0% { transform: translate(0, 0) rotate(0); } 25% { transform: translate(-2px, 1px) rotate(-2deg); }
  50% { transform: translate(2px, -1px) rotate(2deg); } 75% { transform: translate(-1px, -1px) rotate(-1deg); } 100% { transform: translate(0, 0) rotate(0); }
}
@keyframes chest-aura { to { transform: scale(1.18); } }
@keyframes chest-slit { to { transform: scaleY(1.8); } }
@keyframes chest-lid { to { transform: translateY(-26px) rotate(-18deg); } }
@media (prefers-reduced-motion: reduce) {
  .st-idle, .st-shake, .st-shake .chest-aura, .st-shake .chest-slit, .st-open .chest-lid { animation: none; }
  .st-open .chest-lid { transform: translateY(-26px) rotate(-18deg); }
}
</style>
