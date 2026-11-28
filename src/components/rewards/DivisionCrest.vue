<script setup>
/**
 * ESCUDO DE DIVISIÓN de la liga semanal (Potrero → Gloria).
 *
 * Mismo lenguaje que el kit de rangos V4 (public/cosmetics/rank/*): fondo oscuro
 * con degradé radial, aro metálico doble y un emblema propio en el centro.
 * Acá la silueta es un escudo (no un medallón) para que no se confunda con el rango.
 *   1 Potrero  · pelota de trapo sobre dos piedras-arco (cobre)
 *   2 Barrio   · farol de la esquina (plata)
 *   3 Ascenso  · doble flecha que sube (esmeralda)
 *   4 Primera  · camiseta con estrella (celeste)
 *   5 Copa     · copa con asas (magenta)
 *   6 Gloria   · laurel + estrella sobre aro holo (oro)
 * Arriba lleva tantas estrellitas como el número de división.
 * Sin marcas reales: todo es arte propio.
 */
import { computed, useId } from 'vue'
import { divisionOf } from '../../services/league-week'

const props = defineProps({
  division: { type: [Number, String], default: 1 },
  size: { type: Number, default: 72 },
  locked: { type: Boolean, default: false },
  glow: { type: Boolean, default: true },
})

const uid = 'dc' + useId().replace(/[^a-zA-Z0-9_-]/g, '')
const id = (n) => `${uid}-${n}`
const url = (n) => `url(#${id(n)})`

const d = computed(() => divisionOf(props.division))
const tier = computed(() => d.value.tier)
const SHIELD = 'M60 5 L107 19 V60 C107 93 87 114 60 127 C33 114 13 93 13 60 V19 Z'
const SHIELD_IN = 'M60 13 L99 25 V60 C99 88 82 106 60 117 C38 106 21 88 21 60 V25 Z'
// Hojas del laurel (rama izquierda; la derecha es el espejo): [x, y, ángulo]
const LEAVES = [[-19, 17, 35], [-25, 5, 70], [-25, -8, 100], [-20, -19, 125]]
const stars = computed(() => {
  const n = tier.value
  const gap = 9
  const x0 = 60 - ((n - 1) * gap) / 2
  return Array.from({ length: n }, (_, i) => x0 + i * gap)
})
</script>

<template>
  <svg :width="size" :height="Math.round(size * 132 / 120)" viewBox="0 0 120 132" role="img"
    :aria-label="`División ${d.name}`" class="dcrest" :class="{ 'is-locked': locked }"
    :style="glow && !locked ? { filter: `drop-shadow(0 0 ${Math.round(size / 9)}px ${d.c}66)` } : null">
    <defs>
      <radialGradient :id="id('bg')" cx=".5" cy=".38" r=".75">
        <stop offset="0" :stop-color="d.dark" stop-opacity=".9" />
        <stop offset="1" :stop-color="d.bg" />
      </radialGradient>
      <linearGradient :id="id('met')" x1="20" y1="8" x2="100" y2="128" gradientUnits="userSpaceOnUse">
        <template v-if="tier === 6">
          <stop offset="0" stop-color="#fef3c7" /><stop offset=".4" stop-color="#fbbf24" /><stop offset=".7" stop-color="#22d3ee" /><stop offset="1" stop-color="#e879f9" />
        </template>
        <template v-else>
          <stop offset="0" :stop-color="d.light" /><stop offset=".5" :stop-color="d.c" /><stop offset="1" :stop-color="d.dark" />
        </template>
      </linearGradient>
      <linearGradient :id="id('emb')" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" :stop-color="d.light" /><stop offset="1" :stop-color="d.c" />
      </linearGradient>
    </defs>

    <path :d="SHIELD" :fill="url('bg')" />
    <path :d="SHIELD" fill="none" :stroke="url('met')" stroke-width="4.5" stroke-linejoin="round" />
    <path :d="SHIELD_IN" fill="none" :stroke="url('met')" stroke-width="1.3" opacity=".75" stroke-linejoin="round" />
    <!-- brillo superior -->
    <path d="M24 28 L60 17 L96 28" fill="none" stroke="#fff" stroke-opacity=".18" stroke-width="2" stroke-linecap="round" />

    <!-- estrellas = número de división -->
    <g :fill="url('emb')">
      <path v-for="(x, i) in stars" :key="i" :transform="`translate(${x} 34)`" d="M0 -3.6 L1.06 -1.1 L3.6 -1.1 L1.6 .5 L2.3 3 L0 1.5 L-2.3 3 L-1.6 .5 L-3.6 -1.1 L-1.06 -1.1 Z" />
    </g>

    <g :transform="'translate(60 74)'" :fill="url('emb')" :stroke="d.bg" stroke-width="1.6" stroke-linejoin="round" stroke-linecap="round">
      <!-- 1 POTRERO: pelota de trapo + piedras -->
      <template v-if="tier === 1">
        <ellipse cx="-24" cy="20" rx="7" ry="4.5" />
        <ellipse cx="24" cy="20" rx="7" ry="4.5" />
        <circle cx="0" cy="0" r="17" />
        <path d="M0 -7 L6.7 -2.2 L4.1 5.7 H-4.1 L-6.7 -2.2 Z" :fill="d.bg" stroke="none" />
        <path d="M0 -7 V-16 M6.7 -2.2 L15.5 -5 M4.1 5.7 L9.5 13.5 M-4.1 5.7 L-9.5 13.5 M-6.7 -2.2 L-15.5 -5" fill="none" :stroke="d.bg" stroke-width="1.8" />
        <!-- costura de trapo -->
        <path d="M-12 -11 l2.5 1 M11 -12 l-1.5 2.4 M13 8 l-2.6 .4" fill="none" :stroke="d.bg" stroke-width="1.2" opacity=".7" />
      </template>
      <!-- 2 BARRIO: farol -->
      <template v-else-if="tier === 2">
        <rect x="-2.5" y="-2" width="5" height="26" rx="1.5" />
        <path d="M-9 24 H9 L7 20 H-7 Z" />
        <path d="M-11 -6 H11 L8 -20 H-8 Z" />
        <path d="M-6 -24 H6 L8 -20 H-8 Z" />
        <path d="M-3 -18 H3 V-8 H-3 Z" :fill="d.bg" stroke="none" opacity=".55" />
        <path d="M-13 -6 H13" fill="none" />
      </template>
      <!-- 3 ASCENSO: doble flecha -->
      <template v-else-if="tier === 3">
        <path d="M0 -24 L20 -4 H9 V2 H-9 V-4 H-20 Z" />
        <path d="M0 -2 L20 18 H9 V24 H-9 V18 H-20 Z" opacity=".75" />
      </template>
      <!-- 4 PRIMERA: camiseta con estrella -->
      <template v-else-if="tier === 4">
        <path d="M-8 -20 Q0 -15 8 -20 L22 -14 L27 -2 L18 2 L16 -2 V22 H-16 V-2 L-18 2 L-27 -2 L-22 -14 Z" />
        <path d="M-8 -20 Q0 -14 8 -20" fill="none" :stroke="d.bg" stroke-width="2" />
        <path transform="translate(0 4) scale(1.5)" d="M0 -5 L1.5 -1.5 L5 -1.5 L2.2 .7 L3.2 4.2 L0 2.1 L-3.2 4.2 L-2.2 .7 L-5 -1.5 L-1.5 -1.5 Z" :fill="d.bg" stroke="none" />
      </template>
      <!-- 5 COPA: copa con asas -->
      <template v-else-if="tier === 5">
        <path d="M-15 -22 H15 V-8 C15 4 8 10 0 11 C-8 10 -15 4 -15 -8 Z" />
        <path d="M-15 -17 C-27 -17 -25 2 -11 2 M15 -17 C27 -17 25 2 11 2" fill="none" :stroke="url('emb')" stroke-width="4" />
        <path d="M-3 11 H3 V17 H-3 Z" />
        <path d="M-12 24 H12 L9 17 H-9 Z" />
        <path d="M-8 -17 V-8" fill="none" stroke="#fff" stroke-opacity=".5" stroke-width="2.4" />
      </template>
      <!-- 6 GLORIA: laurel + estrella -->
      <template v-else>
        <g fill="none" :stroke="url('met')" stroke-width="3.4">
          <path d="M-6 24 C-26 16 -28 -6 -18 -22" />
          <path d="M6 24 C26 16 28 -6 18 -22" />
        </g>
        <g :fill="url('met')" stroke="none">
          <ellipse v-for="(l, i) in LEAVES" :key="'l' + i" :transform="`translate(${l[0]} ${l[1]}) rotate(${l[2]})`" rx="7" ry="3.2" />
          <ellipse v-for="(l, i) in LEAVES" :key="'r' + i" :transform="`translate(${-l[0]} ${l[1]}) rotate(${-l[2]})`" rx="7" ry="3.2" />
        </g>
        <path transform="scale(2.6)" d="M0 -5 L1.5 -1.5 L5 -1.5 L2.2 .7 L3.2 4.2 L0 2.1 L-3.2 4.2 L-2.2 .7 L-5 -1.5 L-1.5 -1.5 Z" stroke-width=".6" />
      </template>
    </g>

    <!-- candado (división todavía no alcanzada) -->
    <g v-if="locked" transform="translate(60 74)">
      <circle r="16" fill="#0b1220" fill-opacity=".85" />
      <rect x="-7" y="-2" width="14" height="11" rx="2.5" fill="#94a3b8" />
      <path d="M-4.5 -2 V-6 a4.5 4.5 0 0 1 9 0 V-2" fill="none" stroke="#94a3b8" stroke-width="2.4" />
    </g>
  </svg>
</template>

<style scoped>
.dcrest { display: block; flex-shrink: 0; overflow: visible; }
.dcrest.is-locked { filter: grayscale(.85) brightness(.7); }
</style>
