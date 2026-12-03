<script setup>
/**
 * SUBIR DE NIVEL / SUBIR DE RANGO (Moodboard 03 + cartas del 08)
 *
 * Acto RANGO (solo si cambió el rango): ¡GOL! que abre la ceremonia → la FORJA
 * (services/rank-forge.js, moodboard ascenso-forja: se calienta, se desarma, cae el
 * filo, cae el emblema, caen las estrellas, ¡PUM! con el nombre) → "Al llegar ganás"
 * (cartas del rango, boca abajo, se dan vuelta de a una) → próximo rango a la vista.
 * Tocar adelanta la forja. Con reduced-motion el escudo aparece entero.
 *
 * Acto NIVEL (diseño V4 aprobado: V4SubidaNivel): el escudo hexagonal con el
 * número (un ¡PUM! por nivel, ×2, ×3 si subiste varios), el escudo del rango
 * abajo, tu rango y el próximo, la barra completa y "Desbloqueaste": la
 * recompensa más rara como carta grande con su ícono REAL (level-rewards →
 * prize-card), dos cartas al costado y el XP y las ayudas como fichas chicas.
 * COBRAR cierra la escena (las recompensas de nivel ya quedaron en tu cuenta).
 *
 * Cola: resumen → logros → ESTO → cosméticos exclusivos (CosmeticUnlockOverlay
 * espera a que esta escena termine). Tocar el fondo adelanta la animación.
 */
import { ref, computed, watch, nextTick, onBeforeUnmount } from 'vue'
import { useRouter } from 'vue-router'
import { notificationsState, shiftLevelUpQueue, setLevelUpActive } from '@/stores/notifications'
import { TIERS, TIER_UNLOCKS, getTierForLevel, getNextTier } from '@/services/tiers'
import { prizesForLevelRange, tierPrizes, prizeFromCosmetic, PRIZE_TYPE_LABEL, RARITY_ORDER } from '@/services/prize-card'
import { getCosmetics, isLevelCosmetic } from '@/services/cosmetics'
import { revealPrizes } from '@/services/prize-reveal'
import { soundManager } from '@/services/sounds'
import { sparks, center, fxOnTop, reducedMotion } from '@/services/game-fx'
import PrizeCard from './PrizeCard.vue'
import PowerupIcon from './PowerupIcon.vue'
import CosmeticIcon from './CosmeticIcon.vue'
import CosmeticPreview from './CosmeticPreview.vue'
import { success as hapticSuccess, tap as hapticTap, heavy as hapticHeavy } from '@/services/haptics'
import { createForge, FORGE_SOUNDS } from '@/services/rank-forge'
import { RARITY } from '@/services/rarity'

const current = ref(null)
const stage = ref('level')      // 'rank' | 'level'
const rp = ref(0)               // fase del acto rango
const lp = ref(0)               // fase del acto nivel
const shownLevel = ref(0)       // número que se ve en el ¡PUM!
const pumKey = ref(0)           // re-dispara la animación del número
const bigPum = ref(false)
const flashKey = ref(0)
const rankFaceDown = ref([])    // por carta del rango
const rankCardEls = []
const numEl = ref(null)
const forgeRoot = ref(null)
const forgeCanvas = ref(null)
const stageEl = ref(null)
// Barra del acto nivel: se llena una vez por nivel (cada vuelta más rápida) y al
// llegar al 100 % suena el ¡PUM! y cambia el número.
const barPct = ref(0)
const barLevel = ref(0)         // nivel que se está completando (izquierda de la barra)
const barDone = ref(false)
let barRaf = 0
let timers = []
let cancelReveal = null
let forge = null

function T(fn, ms) { timers.push(setTimeout(fn, reducedMotion ? Math.min(ms, 60) : ms)) }
function clearTimers() { timers.forEach(clearTimeout); timers = []; cancelReveal?.(); cancelReveal = null; if (barRaf) cancelAnimationFrame(barRaf); barRaf = 0 }
function destroyForge() { const f = forge; forge = null; f?.destroy() }
onBeforeUnmount(() => { clearTimers(); destroyForge() })

const oldTier = computed(() => current.value ? getTierForLevel(current.value.oldLevel) : null)
const newTier = computed(() => current.value ? getTierForLevel(current.value.newLevel) : null)
const tierChanged = computed(() => !!(oldTier.value && newTier.value && oldTier.value.key !== newTier.value.key))
const nextTier = computed(() => current.value ? getNextTier(current.value.newLevel) : null)
const levelsUp = computed(() => current.value ? Math.max(1, current.value.newLevel - current.value.oldLevel) : 1)

// Catálogo REAL de cosméticos (tabla cosmetics, unlock_level): lo que el servidor de verdad
// otorgó entre el nivel anterior y el nuevo. El mapa de level-rewards.js es viejo (le faltaban
// Tiza, Pibe de potrero, Bufanda…) y queda solo de respaldo si el catálogo no cargó.
const dbCosmetics = ref(null)
async function loadDbCosmetics() {
  try { const list = await getCosmetics(); dbCosmetics.value = Array.isArray(list) && list.length ? list : null } catch { dbCosmetics.value = null }
}
const KIT_KEYS = new Set(Object.values(TIER_UNLOCKS).flatMap(t => [t.banner, t.frame, t.icon]))
const COSMETIC_KINDS = new Set(['icon', 'frame', 'banner', 'title'])
// Cartas ganadas en el acto nivel (sin las del rango si ya se mostraron en su acto)
const prizes = computed(() => {
  if (!current.value) return []
  const { oldLevel, newLevel } = current.value
  let all = prizesForLevelRange(oldLevel, newLevel)
  if (dbCosmetics.value) {
    const real = dbCosmetics.value
      .filter(c => isLevelCosmetic(c) && c.unlock_level > oldLevel && c.unlock_level <= newLevel && !KIT_KEYS.has(c.style_key))
      .map(c => ({ ...prizeFromCosmetic(c), level: Number(c.unlock_level) }))
    all = [...all.filter(p => !COSMETIC_KINDS.has(p.kind) || p.fromTier), ...real]
  }
  return tierChanged.value ? all.filter(p => p.kind !== 'tier' && !p.fromTier) : all
})
// Kit del rango con el copy acordado ("Ícono de rango Ícono"), desde prize-card.
const rankCards = computed(() => tierChanged.value ? tierPrizes(newTier.value) : [])
// Cartas = solo recompensas reales (cosméticos, rango, juegos). XP y ayudas van como fichas.
// Sin repetidos: subiendo varios niveles de una, el título del rango y el del nivel pueden ser el mismo.
const cardPrizes = computed(() => {
  const seen = new Set()
  return prizes.value.filter(p => {
    if (p.kind === 'xp' || p.kind === 'powerup') return false
    const k = `${p.kind}:${p.code || p.id || p.name}`
    if (seen.has(k)) return false
    seen.add(k)
    return true
  })
})
const xpTotal = computed(() => prizes.value.filter(p => p.kind === 'xp').reduce((a, p) => a + (Number(p.amount) || 0), 0))
const helpPrizes = computed(() => prizes.value.filter(p => p.kind === 'powerup'))
const hasUnlocks = computed(() => cardPrizes.value.length > 0 || xpTotal.value > 0 || helpPrizes.value.length > 0)
const xpShown = ref(0)

// ── V4: carta grande (la más rara), dos al costado y el resto en fichas ──
const RARITY_LABEL = Object.fromEntries(Object.entries(RARITY).map(([k, r]) => [k, r.label]))
// Colores de la carta por rareza: todos salen de services/rarity.js (fuente única)
const RARITY_THEME = Object.fromEntries(Object.entries(RARITY).map(([k, r]) => [k, {
  c: r.c, soft: `rgb(${r.rgb} / .28)`, ring: `rgb(${r.rgb} / .65)`, dark: r.dark,
  spin: `conic-gradient(from 0deg,${r.c},${r.light},${r.dark},${r.c})`,
  bg: `linear-gradient(180deg, color-mix(in srgb, ${r.dark} 70%, #0b1220), #0b1220 70%, #060a14)`,
}]))
const theme = (p) => RARITY_THEME[p?.rarity] || RARITY_THEME.common
// Más rara primero; a igual rareza, el ícono manda (es la carta que mejor luce en grande)
const KIND_ORDER = { icon: 0, frame: 1, banner: 2, game: 3, tier: 4, title: 5 }
const sortedCards = computed(() => [...cardPrizes.value].sort((a, b) => (RARITY_ORDER[b.rarity] || 0) - (RARITY_ORDER[a.rarity] || 0) || (KIND_ORDER[a.kind] ?? 9) - (KIND_ORDER[b.kind] ?? 9)))
const heroPrize = computed(() => sortedCards.value[0] || null)
const sidePrizes = computed(() => sortedCards.value.slice(1, 3))
const morePrizes = computed(() => sortedCards.value.slice(3))
const typeLabel = (p) => (PRIZE_TYPE_LABEL[p?.kind] || 'Premio').toUpperCase()
const tierIndex = computed(() => newTier.value ? TIERS.findIndex(t => t.key === newTier.value.key) + 1 : 0)
const tierLine = computed(() => {
  if (!newTier.value) return ''
  const parts = [newTier.value.label, `${tierIndex.value} de ${TIERS.length}`]
  if (nextTier.value) parts.push(`${nextTier.value.label} en el Nv ${nextTier.value.minLevel}`)
  return parts.join(' · ')
})
function collect() { hapticTap(); dismiss() }
const combo = ref(0)

const vw = ref(typeof window !== 'undefined' ? window.innerWidth : 1024)
// Pantallas bajas (iPhone con la barra de Safari ≈ 660 px): todo más compacto para que entre sin scroll
const vh = ref(typeof window !== 'undefined' ? window.innerHeight : 900)
function onResize() { vw.value = window.innerWidth; vh.value = window.innerHeight }
const cardSize = computed(() => vh.value < 760 ? 96 : vw.value < 420 ? 104 : vw.value < 640 ? 120 : 140)
const upSize = computed(() => vw.value < 420 ? 84 : 96)
const sideArt = computed(() => sidePrizes.value.length > 1 ? (vh.value < 760 ? 40 : 46) : (vh.value < 760 ? 60 : 72))

function flash() { flashKey.value++ }

// ─── Acto RANGO ─────────────────────────────────────────────
function runRank() {
  stage.value = 'rank'; rp.value = 0
  destroyForge()
  rankFaceDown.value = rankCards.value.map(() => true)
  soundManager.preload(FORGE_SOUNDS)
  nextTick(() => {
    T(() => { rp.value = 1; flash(); soundManager.playBig('goal') }, 150)        // ¡GOL!
    T(startForge, 1300)                                                          // la forja
  })
}

function startForge() {
  rp.value = 2
  nextTick(() => {
    destroyForge()
    if (!forgeRoot.value || !forgeCanvas.value) { rp.value = 5; T(showRankCards, 300); return }
    const f = createForge({ root: forgeRoot.value, canvas: forgeCanvas.value, reduced: reducedMotion })
    forge = f
    f.play(oldTier.value.key, newTier.value.key).then(() => {
      if (forge !== f) return
      rp.value = 5                                                               // nombre estampado
      T(showRankCards, 500)
    })
  })
}

function showRankCards() {                                                       // "Al llegar ganás"
  rp.value = 6
  nextTick(() => {
    cancelReveal = revealPrizes(rankCards.value, i => { rankFaceDown.value[i] = false; hapticTap() }, i => rankCardEls[i], {
      startDelay: 400,
      onDone: () => { rp.value = 7 },
    })
  })
}

// ─── Acto NIVEL ─────────────────────────────────────────────
function pum(level, big) {
  shownLevel.value = level
  bigPum.value = big
  pumKey.value++
  soundManager.playBig(big ? 'pum' : 'pumSmall')
  if (big) {
    hapticHeavy()
    setTimeout(() => soundManager.play('levelUp'), 120)
    flash()
    nextTick(() => {
      const el = numEl.value
      if (el) { const c = center(el); sparks(c.x, c.y, 34, ['#fcd34d', '#fff', '#fde68a'], 160) }
      stageEl.value?.animate?.([
        { transform: 'translate(0,0)' }, { transform: 'translate(-14px,7px) rotate(-.4deg)' }, { transform: 'translate(12px,-8px) rotate(.4deg)' },
        { transform: 'translate(-8px,5px)' }, { transform: 'translate(5px,-3px)' }, { transform: 'translate(-2px,1px)' }, { transform: 'translate(0,0)' },
      ], { duration: 520, easing: 'ease-out' })
    })
  }
}

function countXp(to) {
  if (reducedMotion) { xpShown.value = to; return }
  const t0 = performance.now()
  const step = (t) => { const k = Math.min(1, (t - t0) / 700); xpShown.value = Math.round(to * (1 - Math.pow(1 - k, 3))); if (k < 1) requestAnimationFrame(step) }
  requestAnimationFrame(step)
}

function fillBar(from, to, dur, done) {
  if (reducedMotion) { barPct.value = to; done?.(); return }
  const t0 = performance.now()
  const step = (now) => {
    const k = Math.min(1, (now - t0) / dur)
    // Arranca firme y frena un poco antes del borde: se siente que "carga" y explota
    barPct.value = from + (to - from) * (1 - Math.pow(1 - k, 2.2))
    if (k < 1) barRaf = requestAnimationFrame(step)
    else { barRaf = 0; done?.() }
  }
  barRaf = requestAnimationFrame(step)
}

function runLevel() {
  stage.value = 'level'; lp.value = 0
  const from = current.value.oldLevel
  const to = current.value.newLevel
  shownLevel.value = from
  combo.value = 0; xpShown.value = 0
  barPct.value = 0; barLevel.value = from; barDone.value = false
  nextTick(() => {
    T(() => { lp.value = 1 }, 80)
    // Una vuelta de barra por nivel: la primera tranquila, las siguientes cada vez más
    // rápidas. Al tocar el 100 %: ¡PUM!, cambia el número y la barra arranca de nuevo.
    let idx = 0
    const lap = () => {
      idx++
      const lv = from + idx
      const last = lv >= to
      barLevel.value = lv - 1
      const dur = Math.max(380, Math.round(950 * Math.pow(0.7, idx - 1)))
      fillBar(0, 100, dur, () => {
        if (to - from > 1) combo.value = idx
        if (!last) {
          const el = numEl.value
          if (el) { const c = center(el); sparks(c.x, c.y, 14, ['#fcd34d', '#fff', '#fde68a'], 55) }
        }
        pum(lv, last)
        if (last) {
          barLevel.value = lv
          barDone.value = true
          lp.value = 2
          T(() => {
            lp.value = 3
            hapticSuccess()
            if (xpTotal.value) countXp(xpTotal.value)
            T(() => { lp.value = 4 }, cardPrizes.value.length ? 1500 : 700)
          }, 560)
        } else {
          T(() => { barPct.value = 0; lap() }, 230)
        }
      })
    }
    T(lap, 450)
  })
}

// Tocar el fondo (o "Ver todo"): adelanta todo (sin saltearse lo que se gana)
function skip() {
  if (stage.value === 'rank') {
    if (rp.value >= 7) return goToLevel()
    // Durante la forja, tocar la adelanta (deja el escudo ya forjado) y sigue el flujo normal.
    if (rp.value >= 2 && rp.value < 5 && forge?.skip()) return
    if (rp.value < 2) {                                                          // ¡GOL!: saltar directo a la forja ya hecha
      clearTimers(); startForge()
      nextTick(() => nextTick(() => forge?.skip()))
      return
    }
    clearTimers()
    rp.value = 7
    rankFaceDown.value = rankCards.value.map(() => false)
    return
  }
  if (lp.value >= 4) return dismiss()
  clearTimers()
  shownLevel.value = current.value.newLevel
  barPct.value = 100; barLevel.value = current.value.newLevel; barDone.value = true
  xpShown.value = xpTotal.value
  if (current.value.newLevel - current.value.oldLevel > 1) combo.value = current.value.newLevel - current.value.oldLevel
  lp.value = 4
}

function goToLevel() { clearTimers(); destroyForge(); runLevel() }

function showNext() {
  clearTimers()
  if (notificationsState.suppressOverlays) return
  if (notificationsState.proWelcome) return
  // Los logros van antes que el nivel (cola: resumen → logros → nivel → cosméticos).
  // Nunca se pisan: si hay un logro en pantalla o esperando, el nivel espera a que termine.
  if (notificationsState.achievementActive || notificationsState.achievementQueue.length > 0) {
    if (!current.value) setLevelUpActive(false)
    return
  }
  // Una carta de desbloqueo ya en pantalla (ej. detectada al abrir la app) no se pisa:
  // la subida espera a que la cierres.
  if (!current.value && notificationsState.cosmeticActive) return
  const item = shiftLevelUpQueue()
  if (!item) { current.value = null; setLevelUpActive(false); fxOnTop(false); return }
  // Varias subidas encoladas seguidas → una sola escena de oldLevel al máximo
  let merged = { ...item }
  while (notificationsState.levelUpQueue.length && notificationsState.levelUpQueue[0].oldLevel <= merged.newLevel) {
    const n = shiftLevelUpQueue()
    merged = { ...merged, newLevel: Math.max(merged.newLevel, n.newLevel), xpBonus: (merged.xpBonus || 0) + (n.xpBonus || 0) }
  }
  if (!current.value) fxOnTop(true)
  dbCosmetics.value = null
  loadDbCosmetics()
  current.value = merged
  setLevelUpActive(true)
  window.addEventListener('resize', onResize)
  if (tierChanged.value) runRank()
  else runLevel()
}

const router = useRouter()
function goCamino() {
  collect()
  router.push('/camino')
}

function dismiss() {
  clearTimers()
  destroyForge()
  current.value = null
  rp.value = 0; lp.value = 0
  window.removeEventListener('resize', onResize)
  fxOnTop(false)
  if (notificationsState.levelUpQueue.length === 0) setLevelUpActive(false)
  T(showNext, 400)
}

watch(() => notificationsState.levelUpQueue.length, (len) => {
  if (len > 0 && !current.value) showNext()
})
watch(() => notificationsState.suppressOverlays, (suppressed) => {
  if (!suppressed && notificationsState.levelUpQueue.length > 0 && !current.value) setTimeout(showNext, 600)
})
watch(() => notificationsState.proWelcome, (pw) => {
  if (!pw && notificationsState.levelUpQueue.length > 0 && !current.value) setTimeout(showNext, 400)
})
watch(() => notificationsState.cosmeticActive, (active) => {
  if (!active && notificationsState.levelUpQueue.length > 0 && !current.value) setTimeout(showNext, 400)
})
// Cuando termina la escena del logro (o se vacía la cola), sigue el nivel
watch(() => notificationsState.achievementActive, (active) => {
  if (!active && notificationsState.levelUpQueue.length > 0 && !current.value) setTimeout(showNext, 500)
})
watch(() => notificationsState.achievementQueue.length, (len) => {
  if (len === 0 && !notificationsState.achievementActive && notificationsState.levelUpQueue.length > 0 && !current.value) setTimeout(showNext, 500)
})
</script>

<template>
  <Teleport to="body">
    <Transition name="lvo-fade">
      <div v-if="current" class="lvo" @click.self="skip">
        <div class="lvo-bg" @click="skip"></div>
        <div :key="'f' + flashKey" class="lvo-flash" :class="{ on: flashKey > 0 }" aria-hidden="true"></div>

        <!-- ═══════════ ACTO 1 · ASCENSO DE RANGO ═══════════ -->
        <div v-if="stage === 'rank'" ref="stageEl" class="lvo-stage" :class="{ idle: rp >= 7 }" @click.self="skip">
          <div v-if="rp === 1" class="lvo-gol" aria-live="polite">
            <span class="g">¡G</span><span class="o">OOO</span><span class="g">L!</span>
          </div>

          <template v-if="rp >= 2">
            <p class="lvo-kick" :class="{ in: rp >= 2 }">¡Ascendiste de rango!</p>
            <div ref="forgeRoot" class="lvo-forge">
              <div class="forge">
                <div id="rays" class="rays" aria-hidden="true"></div>
                <div id="wrap" class="wrap"><svg id="sv" viewBox="0 0 120 140" role="img" :aria-label="'Escudo ' + newTier?.label"></svg></div>
                <div class="name" aria-live="polite">
                  <div id="nk" class="k">Nuevo rango</div>
                  <div id="nn" class="n"></div>
                  <div id="nl" class="l"></div>
                </div>
              </div>
              <div class="fx" aria-hidden="true"><div id="flash" class="flash"></div><canvas ref="forgeCanvas"></canvas></div>
            </div>

            <div v-if="rp >= 6" class="lvo-block">
              <p class="lvo-h">Al llegar ganás</p>
              <div class="lvo-cards">
                <PrizeCard
                  v-for="(p, i) in rankCards" :key="'rk' + i"
                  :ref="el => { rankCardEls[i] = el?.$el || el }"
                  :prize="p" :size="cardSize" :face-down="rankFaceDown[i]" :state="rankFaceDown[i] ? '' : 'new'"
                  class="lvo-deal" :style="{ animationDelay: (i * 0.12) + 's' }"
                />
              </div>
            </div>

            <div v-if="rp >= 7" class="lvo-next">
              <template v-if="nextTier">
                <img :src="nextTier.image" alt="" />
                <span>Próximo rango: <b>{{ nextTier.label }}</b> en el nivel {{ nextTier.minLevel }}</span>
              </template>
              <span v-else>Llegaste al rango máximo. ¡Sos el GOAT!</span>
            </div>
            <button v-if="rp >= 7" type="button" class="lvo-btn" @click="goToLevel">Seguir</button>
          </template>
        </div>

        <!-- ═══════════ ACTO 2 · SUBIDA DE NIVEL (V4) ═══════════ -->
        <div v-else ref="stageEl" class="lv4" role="dialog" aria-modal="true" :aria-label="`Subiste al nivel ${current.newLevel}`" @click.self="skip">
          <div class="lv4-rays" aria-hidden="true"><div></div></div>

          <!-- Cuerpo con scroll propio: el botón de abajo queda en su franja y nunca tapa nada -->
          <div class="lv4-body" @click.self="skip">
          <div class="lv4-head" @click="skip">
            <p class="lv4-kick" :class="{ in: lp >= 1 }">{{ levelsUp > 1 ? `¡SUBISTE ${levelsUp} NIVELES!` : '¡SUBISTE DE NIVEL!' }}</p>
            <!-- El número gigante que golpea la pantalla (el ¡PUM! del moodboard 03, pedido de Alejo) -->
            <div ref="numEl" class="lvo-num lv4-pum" :class="{ big: bigPum }">
              <span class="nv">NIVEL</span>
              <span :key="pumKey" class="n" :class="bigPum ? 'pum' : 'pum-s'">{{ shownLevel }}</span>
              <span v-if="bigPum" :key="'s' + pumKey" class="shock" aria-hidden="true"></span>
              <span v-if="bigPum" :key="'t' + pumKey" class="shock s2" aria-hidden="true"></span>
              <span v-if="combo > 1 && lp < 3" :key="'c' + combo" class="lvo-combo">×{{ combo }}</span>
            </div>
            <span class="lv4-tier" :class="{ in: lp >= 2 }"><img v-if="newTier?.image" :src="newTier.image" alt="" class="lv4-tier-ic" />{{ tierLine }}</span>
            <div class="lv4-bar" :class="{ in: lp >= 1, done: barDone }">
              <span class="a">{{ barDone ? current.newLevel : barLevel }}</span>
              <span class="track"><i :style="{ width: barPct + '%' }"></i><b>{{ barDone ? `¡Nivel ${current.newLevel}!` : `Nivel ${barLevel} → ${barLevel + 1}` }}</b></span>
              <span class="ok" :class="{ on: barDone }" aria-hidden="true"><svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="3.6" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.5 4.5L19 7.5" /></svg></span>
            </div>
          </div>

          <section v-if="lp >= 3 && hasUnlocks" class="lv4-un" aria-label="Recompensas desbloqueadas">
            <div class="lv4-h"><span></span><b>DESBLOQUEASTE</b><span></span></div>

            <!-- Cada cosmético como se va a ver en tu perfil: banners a lo ancho, bordes con tu
                 ícono adentro, íconos con tu borde, títulos debajo de tu nombre. El más raro primero. -->
            <div v-if="sortedCards.length" class="lv5-grid" :class="{ many: sortedCards.length > 4 }">
              <div v-for="(p, i) in sortedCards" :key="'pv' + i" class="pv" :class="['k-' + p.kind, { hero: i === 0 }]"
                :style="{ animationDelay: (0.15 + i * 0.12) + 's', '--rc': theme(p).c, '--rg': theme(p).ring }">
                <span v-if="i === 0" class="spin" :style="{ background: theme(p).spin }" aria-hidden="true"></span>
                <div class="in" :style="{ background: `radial-gradient(80% 55% at 50% 30%, ${theme(p).soft}, transparent 70%), ${theme(p).bg}` }">
                  <span class="new">NUEVO</span>
                  <div class="stage">
                    <CosmeticPreview :prize="p" :avatar="i === 0 ? (vh < 760 ? 84 : 100) : (sortedCards.length > 4 || vh < 760 ? 52 : 68)" />
                  </div>
                  <span class="meta">
                    <span class="k">{{ typeLabel(p) }}</span>
                    <span class="nm">{{ p.name }}</span>
                    <span class="rr" :style="{ background: theme(p).c }">{{ (RARITY_LABEL[p.rarity] || 'Común').toUpperCase() }}</span>
                  </span>
                </div>
              </div>
            </div>

            <div v-if="xpTotal || helpPrizes.length" class="lv4-chips" :style="{ '--n': (xpTotal ? 1 : 0) + helpPrizes.length }">
              <div v-if="xpTotal" class="chip" style="border-color: rgba(34,211,238,0.35)">
                <span class="ci" style="background: linear-gradient(135deg,#34d399,#22d3ee,#818cf8)"><b>XP</b></span>
                <span class="cv"><b style="color:#a5f3fc">+{{ xpShown.toLocaleString('es-AR') }}</b><small>XP</small></span>
              </div>
              <div v-for="(h, i) in helpPrizes" :key="'h' + i" class="chip" style="border-color: rgba(167,139,250,0.35)" :style="{ animationDelay: (0.2 + i * 0.1) + 's' }">
                <span class="ci" style="background: linear-gradient(160deg,#a78bfa,#6d28d9); color:#fff"><PowerupIcon :type="h.powerup" :size="20" /></span>
                <span class="cv"><b style="color:#ddd6fe">{{ h.name.replace(/ ×\d+$/, '') }}</b><small>ayuda ×{{ h.count || 1 }}</small></span>
              </div>
            </div>
          </section>
          </div>

          <div class="lv4-go">
            <button v-if="lp >= 4" type="button" class="go" @click="collect">
              <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="#1c1206" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="8" width="18" height="13" rx="2" /><path d="M3 12h18M12 8v13M12 8c-2-4-6-4-6-1.5S9 8 12 8zM12 8c2-4 6-4 6-1.5S15 8 12 8z" /></svg>{{ hasUnlocks ? 'COBRAR' : 'SEGUIR' }}
            </button>
            <button v-else type="button" class="skip" @click="skip">Tocá para adelantar</button>
            <button v-if="lp >= 4" type="button" class="camino" @click="goCamino">Ver el camino de niveles</button>
          </div>
        </div>
      </div>
    </Transition>
  </Teleport>
</template>

<style scoped>
.lvo { position: fixed; inset: 0; z-index: 60; overflow-y: auto; display: grid; place-items: center; padding: 24px 16px; }
.lvo-bg { position: fixed; inset: 0; background: radial-gradient(80% 60% at 50% 35%, rgba(18, 26, 70, .82), rgba(2, 4, 12, .97) 70%); -webkit-backdrop-filter: blur(10px) saturate(.6) brightness(.6); backdrop-filter: blur(10px) saturate(.6) brightness(.6); }
.lvo-flash { position: fixed; inset: 0; pointer-events: none; background: radial-gradient(50% 50% at 50% 40%, rgba(255, 244, 200, .9), rgba(255, 244, 200, 0) 70%); opacity: 0; }
.lvo-flash.on { animation: lvo-flash .55s ease-out; }
@keyframes lvo-flash { 0% { opacity: .95; } 100% { opacity: 0; } }
/* Escenario de alto fijo, centrado en la pantalla: el contenido crece hacia abajo sin que salte todo */
.lvo-stage { position: relative; width: min(100%, 760px); min-height: min(660px, calc(100vh - 48px)); display: flex; flex-direction: column; justify-content: flex-start; align-items: center; text-align: center; gap: 12px; padding-top: clamp(8px, 3vh, 80px); }

.lvo-kick { margin: 0; font-family: var(--font-bug); font-weight: 800; text-transform: uppercase; letter-spacing: .18em; font-size: 14px; color: #fcd34d; opacity: 0; transform: translateY(6px); transition: opacity .4s, transform .4s; }
.lvo-kick.in { opacity: 1; transform: none; }

/* ¡PUM! */
.lvo-num { position: relative; display: grid; justify-items: center; gap: 10px; }
.lvo-num .nv { font-family: var(--font-bug); font-weight: 800; text-transform: uppercase; letter-spacing: .32em; font-size: 20px; line-height: 1; color: #cbd5e1; padding-left: .32em; }
.lvo-num .n { font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: clamp(80px, min(30vw, 24vh), 210px); line-height: .9; color: #fff; font-variant-numeric: tabular-nums; }
.lvo-num.big .n { color: #fde68a; text-shadow: 0 6px 0 #b45309, 0 0 44px rgba(252, 211, 77, .6); }
.n.pum-s { animation: lvo-pums .38s cubic-bezier(.34, 1.56, .64, 1); }
.n.pum { animation: lvo-pum .6s cubic-bezier(.16, 1, .3, 1); }
@keyframes lvo-pums { 0% { transform: scale(1.35); opacity: .4; } 100% { transform: none; opacity: 1; } }
@keyframes lvo-pum { 0% { transform: scale(3); opacity: 0; filter: blur(12px); } 45% { transform: scale(.92); opacity: 1; filter: none; } 100% { transform: none; } }
.lvo-num .shock.s2 { animation-delay: .12s; border-width: 2px; border-color: #fff; }
.lv4-pum { margin-top: 6px; }
.lv4-pum .n { font-size: clamp(110px, min(30vw, 26vh), 220px); }
.lv4-tier-ic { width: 22px; height: 26px; object-fit: contain; vertical-align: -6px; margin-right: 6px; }
.lvo-num .shock { position: absolute; left: 50%; top: 58%; width: 120px; height: 120px; margin: -60px 0 0 -60px; border-radius: 50%; border: 4px solid #fcd34d; opacity: 0; animation: lvo-shock .7s ease-out; pointer-events: none; }
@keyframes lvo-shock { 0% { opacity: .9; transform: scale(.3); } 100% { opacity: 0; transform: scale(3.6); } }
.lvo-combo { position: absolute; right: -8px; top: 4px; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 34px; line-height: 1; color: #fde68a; text-shadow: 0 3px 0 #b45309, 0 0 18px rgba(252, 211, 77, .7); transform: rotate(-8deg); animation: lvo-combo .45s cubic-bezier(.34, 1.56, .64, 1) both; }
@keyframes lvo-combo { from { transform: rotate(-8deg) scale(2.4); opacity: 0; } to { transform: rotate(-8deg); opacity: 1; } }
.lvo-chips { display: flex; flex-wrap: wrap; justify-content: center; gap: 10px; }
.lvo-chip { display: inline-flex; align-items: center; gap: 8px; padding: 8px 16px; border-radius: 999px; font-family: var(--font-bug); font-weight: 800; text-transform: uppercase; letter-spacing: .06em; font-size: 16px; animation: lvo-in .4s ease both; }
.lvo-chip.xp { background: rgba(252, 211, 77, .12); border: 1.5px solid rgba(252, 211, 77, .5); color: #fde68a; }
.lvo-chip.xp b { font-size: 26px; line-height: 1; color: #fcd34d; font-variant-numeric: tabular-nums; }
.lvo-chip.help { background: rgba(56, 189, 248, .1); border: 1.5px solid rgba(56, 189, 248, .45); color: #bae6fd; }
.lvo-range { font-family: var(--font-bug); font-weight: 800; font-size: 18px; padding: 3px 12px; border-radius: 999px; background: rgba(252, 211, 77, .12); border: 1px solid rgba(252, 211, 77, .4); color: #fde68a; animation: lvo-in .4s ease both; }

/* bloques de cartas */
.lvo-block { width: 100%; display: grid; gap: 12px; justify-items: center; animation: lvo-in .45s ease both; }
.lvo-h { margin: 0; font-family: var(--font-bug); font-weight: 800; text-transform: uppercase; letter-spacing: .14em; font-size: 13px; color: #94a3b8; }
.lvo-cards { display: flex; flex-wrap: wrap; justify-content: center; gap: 18px 14px; padding-bottom: 8px; }
.lvo-deal { animation: lvo-deal .45s cubic-bezier(.16, 1, .3, 1) both; }
@keyframes lvo-deal { from { opacity: 0; transform: translateY(50px) scale(.7); } to { opacity: 1; transform: none; } }
/* "Desbloqueaste" una carta a la vez (RarityReveal) */
.lvo-unlock-one { width: 100%; cursor: default; }
.lvo-unlock-one.can { cursor: pointer; }
.lvo-unlock-one :deep(.rr) { height: 330px; }
.lvo-dots { display: flex; gap: 6px; justify-content: center; }
.lvo-dots i { width: 7px; height: 7px; border-radius: 50%; background: rgba(255, 255, 255, .18); transition: background .25s, transform .25s; }
.lvo-dots i.on { background: #fcd34d; transform: scale(1.15); }
.lvo-skip-hint { margin: -4px 0 0; min-height: 16px; font-size: 12px; color: #94a3b8; animation: lvo-in .3s ease both; }
.lvo-all { font-family: var(--font-bug); font-weight: 700; font-size: 12px; letter-spacing: .06em; text-transform: uppercase; color: #8b93b8; background: none; border: 1px solid rgba(255, 255, 255, .12); border-radius: 999px; padding: 7px 16px; cursor: pointer; }
.lvo-all:hover { color: #fff; border-color: rgba(255, 255, 255, .25); }
@keyframes lvo-in { from { opacity: 0; transform: translateY(10px); } to { opacity: 1; transform: none; } }
.lvo-rail { display: flex; gap: 10px; overflow-x: auto; max-width: 100%; padding: 6px 4px 12px; scrollbar-width: thin; }
.lvo-up { display: grid; justify-items: center; gap: 8px; flex: none; animation: lvo-in .4s ease both; }
.lvo-up .lv { font-family: var(--font-bug); font-weight: 800; font-size: 13px; letter-spacing: .06em; text-transform: uppercase; color: #94a3b8; }
.lvo-up .more { font-size: 11px; color: #64748b; margin-top: -6px; }
.lvo-up.nx .lv { color: #fcd34d; }
.lvo-up.nx :deep(.pcard) { animation: lvo-float 2s ease-in-out infinite; }
@keyframes lvo-float { 0%, 100% { transform: translateY(0); } 50% { transform: translateY(-5px); } }

.lvo-btn { margin-top: 6px; font-family: var(--font-bug); font-weight: 800; text-transform: uppercase; letter-spacing: .1em; font-size: 18px; padding: 12px 38px; border-radius: 14px; border: 0; cursor: pointer; color: #141005; background: linear-gradient(180deg, #fde68a, #f59e0b); box-shadow: 0 10px 26px rgba(245, 158, 11, .35); animation: lvo-in .4s ease both; }
.lvo-btn:active { transform: scale(.96); }
.lvo-skip { margin: 4px 0 0; font-size: 12px; color: #64748b; }

/* ¡GOL! */
.lvo-gol { font-family: var(--font-shout); font-weight: 800; font-style: italic; text-transform: uppercase; font-size: clamp(76px, 20vw, 170px); line-height: 1; color: #fff; text-shadow: 0 6px 0 #b45309, 0 0 50px rgba(252, 211, 77, .6); animation: lvo-gol 1.15s cubic-bezier(.16, 1, .3, 1) both; white-space: nowrap; }
.lvo-gol .o { color: #fde68a; animation: lvo-stretch 1.1s ease-out both; }
@keyframes lvo-gol { 0% { transform: scale(2.6) rotate(-4deg); opacity: 0; filter: blur(10px); } 30% { transform: scale(1) rotate(-4deg); opacity: 1; filter: none; } 80% { transform: scale(1.05) rotate(-4deg); opacity: 1; } 100% { transform: scale(1.6) rotate(-4deg); opacity: 0; } }
@keyframes lvo-stretch { 0% { letter-spacing: -.08em; } 60% { letter-spacing: .06em; } 100% { letter-spacing: .03em; } }

/* FORJA (moodboard ascenso-forja). El SVG se arma por partes en rank-forge.js */
.lvo-forge { position: relative; width: min(100%, 360px); }
.forge { position: relative; height: clamp(330px, 48vh, 390px); }
.forge .rays { position: absolute; left: 50%; top: 38%; width: 170%; aspect-ratio: 1; translate: -50% -50%; border-radius: 50%; background: repeating-conic-gradient(from 0deg, var(--glow, #fcd34d) 0 7deg, transparent 7deg 20deg); -webkit-mask: radial-gradient(closest-side, #000 15%, transparent 72%); mask: radial-gradient(closest-side, #000 15%, transparent 72%); opacity: 0; pointer-events: none; animation: lvo-spin 18s linear infinite; }
.forge .rays.holo { background: repeating-conic-gradient(from 0deg, #f0abfc 0 6deg, transparent 6deg 12deg, #a5f3fc 12deg 18deg, transparent 18deg 24deg, #fde68a 24deg 30deg, transparent 30deg 36deg); }
@keyframes lvo-spin { to { rotate: 360deg; } }
/* Escena terminada (botón Seguir): nada queda quieto. Los rayos siguen girando y laten,
   el escudo flota con su brillo, y las cartas respiran con un destello que las recorre. */
.lvo-stage.idle .forge .rays { animation: lvo-spin 9s linear infinite, lvo-raypulse 2.6s ease-in-out infinite; }
@keyframes lvo-raypulse { 0%, 100% { filter: brightness(.85); } 50% { filter: brightness(1.45); } }
.lvo-stage.idle #sv { animation: lvo-bob 3.4s ease-in-out infinite; }
@keyframes lvo-bob { 0%, 100% { transform: translateY(0); filter: drop-shadow(0 0 10px var(--glow, #fcd34d)); } 50% { transform: translateY(-7px); filter: drop-shadow(0 0 22px var(--glow, #fcd34d)); } }
.lvo-stage.idle .lvo-deal { animation: lvo-deal .45s cubic-bezier(.16, 1, .3, 1) both, lvo-cardbob 3s ease-in-out infinite; }
.lvo-stage.idle .lvo-deal:nth-child(2) { animation-delay: 0s, .5s; }
.lvo-stage.idle .lvo-deal:nth-child(3) { animation-delay: 0s, 1s; }
.lvo-stage.idle .lvo-deal:nth-child(4) { animation-delay: 0s, 1.5s; }
@keyframes lvo-cardbob { 0%, 100% { translate: 0 0; } 50% { translate: 0 -5px; } }
.lvo-stage.idle .lvo-btn { animation: lvo-in .4s ease both, lvo-btnglow 2.2s ease-in-out .6s infinite; }
@keyframes lvo-btnglow { 0%, 100% { box-shadow: 0 10px 26px rgba(245, 158, 11, .35); } 50% { box-shadow: 0 10px 34px rgba(245, 158, 11, .7), 0 0 0 4px rgba(253, 230, 138, .18); } }
@media (prefers-reduced-motion: reduce) {
  .lvo-stage.idle .forge .rays, .lvo-stage.idle #sv, .lvo-stage.idle .lvo-deal, .lvo-stage.idle .lvo-btn { animation: none; }
}
.forge .wrap { position: absolute; left: 50%; top: 38%; width: min(52%, 180px); translate: -50% -50%; }
.forge #sv { width: 100%; overflow: visible; display: block; filter: drop-shadow(0 14px 26px rgba(0, 0, 0, .55)); }
.forge .name { position: absolute; left: 0; right: 0; bottom: 0; text-align: center; pointer-events: none; }
.forge .name .k { font: 600 13px var(--font-sans); color: #93a0bf; opacity: 0; }
.forge .name .n { font: 800 clamp(44px, 12vw, 64px)/.95 var(--font-shout); letter-spacing: .02em; color: #fff; opacity: 0; text-shadow: 0 0 30px var(--glow, #fcd34d), 0 4px 0 rgba(0, 0, 0, .35); }
.forge .name .l { font: 600 17px var(--font-shout); color: var(--glow, #fcd34d); opacity: 0; letter-spacing: .04em; }
.lvo-forge .fx { position: fixed; inset: 0; pointer-events: none; z-index: 3; }
.lvo-forge .fx canvas { position: absolute; inset: 0; width: 100%; height: 100%; }
.lvo-forge .flash { position: absolute; inset: 0; background: #fff; opacity: 0; mix-blend-mode: screen; }
.lvo-next { display: flex; align-items: center; gap: 10px; font-size: 14px; color: #cbd5e1; animation: lvo-in .4s ease both; }
.lvo-next img { width: 40px; height: 40px; flex: none; object-fit: contain; filter: grayscale(.4) brightness(.8); }
.lvo-next b { color: #fcd34d; }

.lvo-fade-enter-active { transition: opacity .3s ease; }
.lvo-fade-leave-active { transition: opacity .25s ease; }
.lvo-fade-enter-from, .lvo-fade-leave-to { opacity: 0; }


/* ═══ Acto nivel V4 ═══ */
.lv4 { position: fixed; inset: 0; z-index: 1; display: flex; flex-direction: column; align-items: center; overflow: hidden; color: #f1f5f9;
  background: radial-gradient(80% 42% at 50% 24%, rgba(99, 102, 241, .45), transparent 72%), #0b1220; padding: env(safe-area-inset-top, 0px) 0 0; }
.lv4-rays { position: absolute; left: 50%; top: 210px; width: 760px; height: 760px; margin: -380px 0 0 -380px; pointer-events: none; }
.lv4-rays div { width: 100%; height: 100%; border-radius: 50%; background: repeating-conic-gradient(from 0deg, rgba(199, 210, 254, .10) 0deg 7deg, transparent 7deg 20deg); -webkit-mask-image: radial-gradient(circle, #000 18%, transparent 62%); mask-image: radial-gradient(circle, #000 18%, transparent 62%); animation: lv4-rays 28s linear infinite; }
@keyframes lv4-rays { to { transform: rotate(360deg); } }
.lv4-body { position: relative; flex: 1 1 auto; min-height: 0; width: 100%; overflow-x: hidden; overflow-y: auto; overscroll-behavior: contain; display: flex; flex-direction: column; align-items: center; padding-bottom: 8px; }
.lv4-head { position: relative; flex: none; width: 100%; max-width: 430px; display: flex; flex-direction: column; align-items: center; padding-top: 34px; }
.lv4-kick { margin: 0; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 26px; letter-spacing: 1.5px; color: #fde68a; text-shadow: 0 2px 0 rgba(120, 53, 15, .8); opacity: 0; transform: translateY(6px); transition: opacity .4s, transform .4s; }
.lv4-kick.in { opacity: 1; transform: none; }
.lv4-badge { position: relative; margin-top: 14px; width: 176px; height: 196px; animation: lv4-pop .6s cubic-bezier(.2, .9, .3, 1.2) .1s both; }
@keyframes lv4-pop { 0% { transform: scale(.4); opacity: 0; } 65% { transform: scale(1.08); opacity: 1; } 100% { transform: scale(1); } }
.lv4-badge .glow { position: absolute; inset: -26px; border-radius: 50%; background: radial-gradient(circle, rgba(165, 180, 252, .65), transparent 65%); animation: lv4-glow 2.4s ease-in-out infinite; }
@keyframes lv4-glow { 0%, 100% { opacity: .55; } 50% { opacity: 1; } }
.lv4-badge .rim, .lv4-badge .face { position: absolute; clip-path: polygon(50% 0, 100% 22%, 100% 74%, 50% 100%, 0 74%, 0 22%); }
.lv4-badge .rim { inset: 0; background: linear-gradient(180deg, #eef2ff, #c7d2fe 40%, #818cf8); }
.lv4-badge .face { inset: 7px; background: radial-gradient(90% 70% at 50% 25%, #a5b4fc 0%, #818cf8 30%, #4f46e5 70%, #312e81 100%); overflow: hidden; display: flex; flex-direction: column; align-items: center; justify-content: center; }
.lv4-badge .hl { position: absolute; left: 0; right: 0; top: 0; height: 46%; background: linear-gradient(180deg, rgba(255, 255, 255, .28), rgba(255, 255, 255, 0)); }
.lv4-badge .shine, .lv4-cards .shine { position: absolute; top: -10%; bottom: -10%; left: 0; width: 38%; background: linear-gradient(90deg, transparent, rgba(255, 255, 255, .5), transparent); animation: lv4-shine 3.4s ease-in-out 1s infinite; transform: translateX(-140%) skewX(-18deg); z-index: 2; }
@keyframes lv4-shine { 0%, 35% { transform: translateX(-140%) skewX(-18deg); } 75%, 100% { transform: translateX(260%) skewX(-18deg); } }
.lv4-badge .nv { position: relative; font-family: var(--font-bug); font-weight: 800; font-size: 22px; letter-spacing: 4px; color: #e0e7ff; margin-top: 6px; }
.lv4-badge .n { position: relative; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 104px; line-height: .82; color: #fff; text-shadow: 0 4px 0 #312e81, 0 0 24px rgba(199, 210, 254, .6); font-variant-numeric: tabular-nums; }
.lv4-badge .crest { position: absolute; left: 50%; bottom: -16px; margin-left: -19px; width: 38px; height: 44px; object-fit: contain; filter: drop-shadow(0 4px 6px rgba(0, 0, 0, .5)); }
.lv4-badge .lvo-combo { right: -18px; top: 18px; }
.lv4-tier { margin-top: 24px; padding: 0 16px; text-align: center; font-size: 13px; font-weight: 600; color: #a5b4fc; opacity: 0; transition: opacity .4s; }
.lv4-tier.in, .lv4-bar.in { opacity: 1; }
.lv4-bar { margin-top: 12px; width: 300px; max-width: calc(100% - 32px); display: flex; align-items: center; gap: 8px; opacity: 0; transition: opacity .4s .1s; }
.lv4-bar .a { font-family: var(--font-bug); font-weight: 800; font-size: 15px; color: #94a3b8; }
.lv4-bar .track { position: relative; flex: 1; height: 16px; border-radius: 999px; background: rgba(255, 255, 255, .08); border: 1px solid rgba(199, 210, 254, .4); overflow: hidden; display: block; }
.lv4-bar .track i { display: block; width: 0; height: 100%; background: linear-gradient(90deg, #34d399, #22d3ee, #818cf8); box-shadow: 0 0 12px rgba(34, 211, 238, .55); }
.lv4-bar.done .track { border-color: rgba(252, 211, 77, .7); box-shadow: 0 0 14px rgba(252, 211, 77, .35); }
.lv4-bar.done .track i { background: linear-gradient(90deg, #fde68a, #fbbf24); }
.lv4-bar .track b { position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; font-family: var(--font-bug); font-weight: 800; font-size: 12px; text-shadow: 0 1px 2px #000; white-space: nowrap; }
.lv4-bar .ok { width: 22px; height: 22px; border-radius: 50%; background: #22c55e; display: grid; place-items: center; flex: none; opacity: 0; transform: scale(.4); transition: opacity .25s, transform .35s cubic-bezier(.34, 1.56, .64, 1); }
.lv4-bar .ok.on { opacity: 1; transform: none; }

.lv4-un { position: relative; flex: none; width: calc(100% - 32px); max-width: 398px; margin-top: 20px; display: flex; flex-direction: column; gap: 10px; animation: lv4-in .4s ease both; }
@keyframes lv4-in { from { opacity: 0; transform: translateY(14px) scale(.96); } to { opacity: 1; transform: none; } }
.lv4-h { display: flex; align-items: center; gap: 10px; }
.lv4-h span { flex: 1; height: 1px; background: linear-gradient(90deg, transparent, rgba(199, 210, 254, .4)); }
.lv4-h span:last-child { background: linear-gradient(90deg, rgba(199, 210, 254, .4), transparent); }
.lv4-h b { font-family: var(--font-bug); font-weight: 800; font-size: 15px; letter-spacing: 2px; color: #c7d2fe; }
.lv4-cards { display: grid; grid-template-columns: 186px minmax(0, 1fr); gap: 10px; }
.lv4-cards.solo { grid-template-columns: 200px; justify-content: center; }
.hero { position: relative; height: 226px; border-radius: 20px; padding: 2px; overflow: hidden; animation: lv4-hero .7s cubic-bezier(.2, .9, .3, 1.2) .15s both; }
@keyframes lv4-hero { 0% { opacity: 0; transform: translateY(22px) scale(.8) rotate(-4deg); } 70% { opacity: 1; transform: translateY(-3px) scale(1.04) rotate(1deg); } 100% { opacity: 1; transform: none; } }
.hero .spin { position: absolute; left: 50%; top: 50%; width: 340px; height: 340px; margin: -170px 0 0 -170px; display: block; animation: lv4-rays 6s linear infinite; }
.hero .in { position: relative; height: 100%; box-sizing: border-box; border-radius: 18px; overflow: hidden; display: flex; flex-direction: column; align-items: center; padding-top: 10px; }
.hero .new { position: absolute; left: 10px; top: 10px; z-index: 3; padding: 2px 7px; border-radius: 6px; background: #fbbf24; color: #1c1206; font-family: var(--font-bug); font-weight: 800; font-size: 12px; letter-spacing: 1px; }
.hero .art { position: relative; margin-top: 14px; width: 120px; height: 120px; box-sizing: border-box; border-radius: 22px; border: 3px solid; overflow: hidden; display: grid; place-items: center; background: rgba(0, 0, 0, .25); animation: lv4-float 3s ease-in-out 1.3s infinite; }
@keyframes lv4-float { 0%, 100% { transform: translateY(0); } 50% { transform: translateY(-4px); } }
.hero .art > :not(.ttl) { max-width: 100%; max-height: 100%; }
.hero .art.bare { border: 0; background: none; box-shadow: none !important; overflow: visible; }
.hero .art .ttl { padding: 8px; text-align: center; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 22px; line-height: 1; text-transform: uppercase; }
.hero .k { position: relative; margin-top: 10px; font-size: 10px; font-weight: 800; letter-spacing: 1.6px; color: #e9d5ff; }
.hero .nm { position: relative; max-width: 92%; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 26px; line-height: .95; text-transform: uppercase; color: #fff; text-shadow: 0 2px 0 rgba(0, 0, 0, .4); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.hero .rr { position: relative; margin-top: 4px; padding: 1px 9px; border-radius: 6px; font-family: var(--font-bug); font-weight: 800; font-size: 13px; letter-spacing: 1.2px; color: #fff; }
.side { display: flex; flex-direction: column; gap: 10px; min-width: 0; }
/* Cartas al costado: mismo formato que la grande (marco que gira, NUEVO, arte con borde, tipo, nombre, rareza) */
.sc { position: relative; flex: 1; min-height: 0; border-radius: 16px; padding: 2px; overflow: hidden; animation: lv4-in .4s cubic-bezier(.2, .9, .3, 1.15) both; min-width: 0; }
.sc .spin { position: absolute; left: 50%; top: 50%; width: 300px; height: 300px; margin: -150px 0 0 -150px; display: block; animation: lv4-rays 6s linear infinite; }
.sc .in { position: relative; height: 100%; box-sizing: border-box; border-radius: 14px; overflow: hidden; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 6px; padding: 22px 8px 10px; }
.sc .new { position: absolute; left: 8px; top: 8px; z-index: 3; padding: 1px 6px; border-radius: 5px; background: #fbbf24; color: #1c1206; font-family: var(--font-bug); font-weight: 800; font-size: 10px; letter-spacing: .8px; }
.sc .art { position: relative; flex: none; box-sizing: border-box; border-radius: 14px; border: 2px solid; overflow: hidden; display: grid; place-items: center; background: rgba(0, 0, 0, .25); }
.sc .art.bare { border: 0; background: none; box-shadow: none !important; overflow: visible; }
.sc .art .ttl { padding: 6px 8px; max-width: 130px; text-align: center; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 16px; line-height: 1; text-transform: uppercase; color: #fff; }
.sc .txt { display: flex; flex-direction: column; align-items: center; gap: 2px; min-width: 0; max-width: 100%; }
.sc .k { font-size: 9px; font-weight: 800; letter-spacing: 1.4px; color: #e9d5ff; }
.sc .nm { max-width: 100%; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 19px; line-height: .95; text-transform: uppercase; color: #fff; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.sc .rr { margin-top: 2px; padding: 0 7px; border-radius: 5px; font-family: var(--font-bug); font-weight: 800; font-size: 10px; letter-spacing: 1px; color: #fff; }
/* Dos cartas al costado: arte a la izquierda y texto a la derecha (entran las dos en el alto de la grande) */
.side.two .sc .in { flex-direction: row; justify-content: flex-start; gap: 8px; padding: 8px 8px 8px 10px; }
.side.two .sc .new { left: auto; right: 6px; top: 6px; font-size: 9px; padding: 0 5px; }
.side.two .sc .txt { align-items: flex-start; }
.side.two .sc .nm { font-size: 16px; }
.side.two .sc .art .ttl { font-size: 11px; max-width: 64px; padding: 4px; }
.lv4-more { display: flex; gap: 8px; justify-content: center; flex-wrap: wrap; }
/* Desbloqueados: grilla de 2 columnas; banners y la carta principal a lo ancho */
.lv5-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
.pv { position: relative; border-radius: 16px; padding: 2px; overflow: hidden; animation: lv4-in .45s cubic-bezier(.2, .9, .3, 1.15) both; min-width: 0; box-shadow: 0 0 14px var(--rg), 0 8px 18px rgba(0, 0, 0, .45); background: var(--rc); }
.pv.hero, .pv.k-banner { grid-column: span 2; }
/* Muchos premios de una (subir varios niveles): cartas más chicas y, si hay ancho, 3 por fila */
.lv5-grid.many .pv:not(.hero) .in { gap: 5px; padding: 22px 6px 8px; }
.lv5-grid.many .pv:not(.hero) .nm { font-size: 15px; }
.lv5-grid.many .pv:not(.hero) .stage { min-height: 52px; }
@media (min-width: 560px) {
  .lv5-grid.many { grid-template-columns: repeat(3, minmax(0, 1fr)); }
  .lv5-grid.many .pv.hero, .lv5-grid.many .pv.k-banner { grid-column: span 3; }
}
.pv.hero { box-shadow: 0 0 26px var(--rg), 0 12px 28px rgba(0, 0, 0, .5); animation: lv4-hero .7s cubic-bezier(.2, .9, .3, 1.2) .15s both; }
.pv .spin { position: absolute; left: 50%; top: 50%; width: 560px; height: 560px; margin: -280px 0 0 -280px; display: block; animation: lv4-rays 6s linear infinite; }
.pv .in { position: relative; height: 100%; box-sizing: border-box; border-radius: 14px; overflow: hidden; display: flex; flex-direction: column; align-items: center; gap: 8px; padding: 26px 10px 12px; }
.pv.k-banner .in { padding: 26px 10px 12px; }
.pv .new { position: absolute; left: 8px; top: 8px; z-index: 3; padding: 1px 6px; border-radius: 5px; background: #fbbf24; color: #1c1206; font-family: var(--font-bug); font-weight: 800; font-size: 10px; letter-spacing: .8px; }
.pv .stage { width: 100%; display: grid; place-items: center; min-height: 64px; }
.pv.hero .stage { animation: lv4-float 3s ease-in-out 1.3s infinite; }
.pv .meta { display: flex; flex-direction: column; align-items: center; gap: 3px; min-width: 0; max-width: 100%; text-align: center; }
.pv .k { font-size: 9px; font-weight: 800; letter-spacing: 1.4px; color: #e9d5ff; text-transform: uppercase; }
.pv .nm { max-width: 100%; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 18px; line-height: 1; text-transform: uppercase; color: #fff; overflow-wrap: anywhere; }
.pv.hero .nm { font-size: 24px; }
.pv .rr { margin-top: 2px; padding: 0 7px; border-radius: 5px; font-family: var(--font-bug); font-weight: 800; font-size: 10px; letter-spacing: 1px; color: #fff; }

.lv4-chips { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 8px; }
.chip { height: 50px; box-sizing: border-box; border-radius: 14px; padding: 0 8px; background: rgba(255, 255, 255, .05); border: 1px solid; display: flex; align-items: center; gap: 8px; min-width: 0; animation: lv4-in .4s cubic-bezier(.2, .9, .3, 1.15) .5s both; }
.chip .ci.pc { background: none !important; box-shadow: none; overflow: visible; }
.chip.more .cv b { font-size: 15px; color: #fff; }
.chip .ci { width: 32px; height: 32px; flex-shrink: 0; border-radius: 10px; box-shadow: inset 0 1px 0 rgba(255, 255, 255, .4); display: grid; place-items: center; }
.chip .ci b { font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 15px; line-height: 1; color: #0b1220; }
.chip .cv { display: flex; flex-direction: column; min-width: 0; }
.chip .cv b { font-family: var(--font-bug); font-weight: 800; font-size: 19px; line-height: 1; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.chip .cv small { font-size: 10px; font-weight: 700; color: #94a3b8; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.lv4-go { position: relative; flex: none; width: calc(100% - 32px); max-width: 398px; padding: 10px 0 calc(10px + env(safe-area-inset-bottom, 0px)); display: flex; flex-direction: column; align-items: center; }
.lv4-go .go { width: 100%; min-height: 62px; border: 0; border-radius: 16px; background: linear-gradient(180deg, #fcd34d 0%, #f59e0b 100%); border-bottom: 4px solid #b45309; color: #1c1206; display: flex; align-items: center; justify-content: center; gap: 10px; font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 30px; letter-spacing: 1.5px; cursor: pointer; animation: lv4-in .35s ease both, lv4-pulse 2s ease-in-out 1s infinite; }
.lv4-go .go:active { transform: translateY(2px); border-bottom-width: 2px; }
@keyframes lv4-pulse { 0%, 100% { box-shadow: 0 0 0 0 rgba(251, 191, 36, .5); } 50% { box-shadow: 0 0 0 10px rgba(251, 191, 36, 0); } }
.lv4-go .camino { min-height: 44px; padding: 0 16px; border: 0; background: none; color: #a5b4fc; font-size: 13px; font-weight: 700; cursor: pointer; }
.lv4-go .skip { min-height: 44px; padding: 0 16px; border: 0; background: none; color: #64748b; font-size: 13px; cursor: pointer; }
/* Pantallas bajas (iPhone con la barra de Safari ≈ 660 px útiles): escudo, cartas y botón más chicos */
@media (max-height: 760px) {
  .lvo { padding: 12px 16px; }
  .lvo-stage { gap: 8px; padding-top: 4px; min-height: 0; }
  .forge { height: 268px; }
  .forge .wrap { width: min(44%, 150px); }
  .forge .name .n { font-size: 44px; }
  .lvo-block { gap: 8px; }
  .lvo-cards { gap: 10px; padding-bottom: 4px; }
  .lvo-next { font-size: 13px; }
  .lvo-btn { margin-top: 2px; padding: 10px 34px; }
  .lv4-head { padding-top: 14px; }
  .lv4-kick { font-size: 22px; }
  .lv4-badge { margin-top: 8px; width: 122px; height: 136px; }
  .lv4-badge .glow { inset: -18px; }
  .lv4-badge .face { inset: 5px; }
  .lv4-badge .nv { font-size: 15px; letter-spacing: 3px; margin-top: 4px; }
  .lv4-badge .n { font-size: 70px; }
  .lv4-badge .crest { width: 30px; height: 35px; margin-left: -15px; bottom: -13px; }
  .lv4-tier { margin-top: 18px; font-size: 12px; }
  .lv4-bar { margin-top: 8px; }
  .lv4-un { margin-top: 12px; gap: 8px; }
  .lv4-h b { font-size: 13px; }
  .lv4-cards { grid-template-columns: 158px minmax(0, 1fr); gap: 8px; }
  .lv4-cards.solo { grid-template-columns: 172px; }
  .hero { height: 176px; }
  .hero .in { padding-top: 6px; }
  .hero .art { margin-top: 18px; width: 84px; height: 84px; border-radius: 18px; }
  .hero .nm { font-size: 21px; }
  .hero .k { margin-top: 6px; }
  .side, .lv4-chips { gap: 8px; }
  .chip { height: 44px; }
  .lv4-go .go { min-height: 52px; font-size: 26px; }
  .lv4-go .camino { min-height: 44px; }
}
@media (prefers-reduced-motion: reduce) {
  .lvo *, .lvo-flash.on { animation-duration: .01ms !important; animation-iteration-count: 1 !important; }
  .lv4-rays div, .hero .spin, .sc .spin, .lv4-badge .shine, .lv4-cards .shine { display: none; }
}
</style>
