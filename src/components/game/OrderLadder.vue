<script setup>
import { tap as hapticTap } from '../../services/haptics'
/**
 * OrderLadder — tablero único de los juegos de ORDENAR (Moodboard 04)
 *
 * · Nunca hay puestos vacíos: los jugadores arrancan ya ubicados (orden al azar)
 *   y solo se reordenan.
 * · Arrastre real con pointer events (dedo, mouse): la carta se levanta y las
 *   demás se corren solas. También se puede tocar dos cartas para cambiarlas,
 *   o usar teclado (Tab + flechas). Pulso corto de vibración al acomodar.
 * · Una metáfora por juego (prop `variant`):
 *     'stairs'   → la escalera (Valor de mercado, vertical)
 *     'team'     → la foto de equipo (Altura, horizontal): las siluetas crecen
 *                  a su altura real contra la regla al revelar
 *     'timeline' → la línea de tiempo (Edad, horizontal): cada carta deja caer
 *                  un pin en la línea según su edad
 * · Reveal de a uno con suspenso (de abajo hacia arriba / de atrás para
 *   adelante). Después, las cartas mal puestas VIAJAN a su lugar correcto y
 *   muestran cuántos puestos estaban corridas. Al terminar emite `done`.
 *
 * El juego sigue siendo el dueño del puntaje: le pasa `result` =
 * { correctness: bool[] por puesto, desiredOrder: idx[] } cuando comprueba.
 */
import { ref, computed, watch, nextTick, onBeforeUnmount } from 'vue'
import { soundManager } from '@/services/sounds'
import { reducedMotion, sparks, center } from '@/services/game-fx'

const props = defineProps({
  items: { type: Array, required: true },          // jugadores { id, name, image, ... }
  order: { type: Array, required: true },          // índices de items, puesto 0 = primero
  variant: { type: String, default: 'stairs' },    // 'stairs' | 'team' | 'timeline'
  metric: { type: Function, required: true },      // p => número a comparar
  format: { type: Function, default: v => String(v) }, // número → texto del dato
  startLabel: { type: String, default: '' },
  endLabel: { type: String, default: '' },
  locked: { type: Boolean, default: false },
  result: { type: Object, default: null },         // { correctness, desiredOrder }
  instant: { type: Boolean, default: false },      // revisión: mostrar el resultado sin animar
})
const emit = defineEmits(['update:order', 'done'])

// Celular angosto: la línea de tiempo va vertical (Moodboard 10); en pantallas anchas, horizontal.
// En la compu (≥1024) la escalera de Valor también va horizontal, como el lienzo.
const mm = (q) => (typeof window !== 'undefined' && window.matchMedia ? window.matchMedia(q) : null)
const mqN = mm('(max-width: 639px)'), mqW = mm('(min-width: 1024px)')
const narrow = ref(!!mqN?.matches)
const wide = ref(!!mqW?.matches)
const onN = (e) => { narrow.value = e.matches }, onW = (e) => { wide.value = e.matches }
mqN?.addEventListener?.('change', onN); mqW?.addEventListener?.('change', onW)
onBeforeUnmount(() => { mqN?.removeEventListener?.('change', onN); mqW?.removeEventListener?.('change', onW) })
const horizontal = computed(() => props.variant === 'team' || (props.variant === 'timeline' && !narrow.value) || (props.variant === 'stairs' && wide.value))
const vline = computed(() => props.variant === 'timeline' && !horizontal.value)

// Entrada en cascada SÓLO al aparecer el tablero: al reordenar, Vue mueve los nodos en
// el DOM y eso reiniciaba la animación (la carta "se teletransportaba" con un parpadeo).
const intro = ref(true)
let introTimer = null
function playIntro() {
  intro.value = true
  clearTimeout(introTimer)
  introTimer = setTimeout(() => { intro.value = false }, 900 + (props.items?.length || 5) * 70)
}
watch(() => props.items, playIntro, { immediate: true })
onBeforeUnmount(() => clearTimeout(introTimer))
const n = computed(() => props.order.length)
// 6+ cartas en fila (Difícil = 7) no entran en un celu de 375 px con el nombre
// completo: modo "apretado" con apellido solo y letra ≥ 12 px (ver CSS .is-crowded).
const crowded = computed(() => horizontal.value && n.value >= 6)
function cardName(p) {
  const name = (p?.name || '').trim()
  if (!crowded.value) return name
  const w = name.split(/\s+/)
  return w.length > 1 ? w.slice(1).join(' ') : name
}

// ── Orden que se ve (durante la animación final puede diferir de `order`) ──
const shown = ref([...props.order])
watch(() => props.order, (o) => { if (!travelling.value) shown.value = [...o] }, { deep: true })

// ── Rango del dato (para escalas de barras / siluetas / pines) ──
const values = computed(() => props.items.map(p => Number(props.metric(p)) || 0))
const vMin = computed(() => Math.min(...values.value))
const vMax = computed(() => Math.max(...values.value))
function norm(v) { const r = vMax.value - vMin.value; return r > 0 ? (v - vMin.value) / r : 1 }

// ── Selección para "tocar dos" ──
const picked = ref(null) // posición seleccionada
const cardEls = ref({})  // idx → elemento
const boardEl = ref(null)

function vibrate() { hapticTap() }
function commit(newOrder) {
  emit('update:order', newOrder)
  shown.value = [...newOrder]
}
function swap(a, b) {
  const o = [...props.order]
  ;[o[a], o[b]] = [o[b], o[a]]
  commit(o); vibrate(); soundManager.play('click')
}
function move(from, to) {
  if (from === to) return
  const o = [...props.order]
  const [x] = o.splice(from, 1)
  o.splice(to, 0, x)
  commit(o)
}

// ── Arrastre con pointer events ──
let drag = null
const dragPos = ref(null)       // posición del que se arrastra
const shiftFor = ref({})        // posición → desplazamiento en px de las demás
const dragDelta = ref(0)
const dragTarget = ref(null)

function onPointerDown(e, pos) {
  if (props.locked || props.result) return
  if (e.button != null && e.button !== 0) return
  const el = e.currentTarget
  const rects = shown.value.map(i => cardEls.value[i]?.getBoundingClientRect())
  if (rects.some(r => !r)) return
  const r0 = rects[pos]
  const step = n.value > 1
    ? (horizontal.value ? rects[1].left - rects[0].left : rects[1].top - rects[0].top)
    : (horizontal.value ? r0.width : r0.height)
  drag = { pos, el, started: false, x0: e.clientX, y0: e.clientY, rects, step, target: pos, pointerId: e.pointerId }
  try { el.setPointerCapture(e.pointerId) } catch {}
}
function onPointerMove(e) {
  if (!drag) return
  const d = horizontal.value ? e.clientX - drag.x0 : e.clientY - drag.y0
  const other = horizontal.value ? e.clientY - drag.y0 : e.clientX - drag.x0
  if (!drag.started) {
    if (Math.abs(d) < 6 && Math.abs(other) < 6) return
    drag.started = true
    dragPos.value = drag.pos
    dragTarget.value = drag.pos
    picked.value = null
    soundManager.play('click')
  }
  e.preventDefault()
  // Límite: no sacar la carta del tablero
  const minD = -drag.pos * drag.step
  const maxD = (n.value - 1 - drag.pos) * drag.step
  const dd = Math.max(minD, Math.min(maxD, d))
  dragDelta.value = dd
  const target = Math.max(0, Math.min(n.value - 1, Math.round(drag.pos + dd / drag.step)))
  if (target !== drag.target) { drag.target = target; dragTarget.value = target; vibrate(); soundManager.play('tick') }
  const s = {}
  for (let k = 0; k < n.value; k++) {
    if (k === drag.pos) continue
    if (drag.pos < k && k <= target) s[k] = -drag.step
    else if (target <= k && k < drag.pos) s[k] = drag.step
    else s[k] = 0
  }
  shiftFor.value = s
}
function onPointerUp(e, pos) {
  if (!drag) return
  const d = drag
  drag = null
  try { d.el.releasePointerCapture(d.pointerId) } catch {}
  if (d.started) {
    const target = d.target
    dragPos.value = null
    dragTarget.value = null
    shiftFor.value = {}
    dragDelta.value = 0
    move(d.pos, target)
    if (target !== d.pos) vibrate()
    return
  }
  // Toque: seleccionar / cambiar
  if (picked.value == null) { picked.value = pos; soundManager.play('click') }
  else if (picked.value === pos) picked.value = null
  else { const a = picked.value; picked.value = null; swap(a, pos) }
}
function onKey(e, pos) {
  if (props.locked || props.result) return
  const back = horizontal.value ? 'ArrowLeft' : 'ArrowUp'
  const fwd = horizontal.value ? 'ArrowRight' : 'ArrowDown'
  if (e.key === back && pos > 0) { e.preventDefault(); move(pos, pos - 1); vibrate(); nextTick(() => focusPos(pos - 1)) }
  else if (e.key === fwd && pos < n.value - 1) { e.preventDefault(); move(pos, pos + 1); vibrate(); nextTick(() => focusPos(pos + 1)) }
  else if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); onPointerUp.call(null, e, pos) }
}
function focusPos(pos) { cardEls.value[shown.value[pos]]?.focus?.() }

// Número de puesto que se ve: durante el arrastre acompaña al lugar al que va cada carta
function rankAt(pos) {
  if (dragPos.value == null) return pos + 1
  if (pos === dragPos.value) return (dragTarget.value ?? pos) + 1
  const s = shiftFor.value[pos] || 0
  return pos + 1 + (s > 0 ? 1 : s < 0 ? -1 : 0)
}
// "38 años" → ['38', 'años'] para mostrar el número grande y la unidad chica
function splitVal(t) {
  const m = /^([^\d]*[\d.,]+)\s*(.*)$/.exec(t || '')
  return m ? [m[1], m[2]] : [t, '']
}
function cardStyle(pos) {
  if (dragPos.value === pos) {
    const t = horizontal.value ? `translateX(${dragDelta.value}px)` : `translateY(${dragDelta.value}px)`
    return { transform: `${t} scale(1.04)`, zIndex: 5, transition: 'none' }
  }
  const s = shiftFor.value[pos]
  if (s) return { transform: horizontal.value ? `translateX(${s}px)` : `translateY(${s}px)` }
  return null
}

// ── Reveal ──
const revealed = ref({})   // idx → true (ya mostró su dato)
const verdict = ref({})    // idx → 'ok' | 'bad'
const offBy = ref({})      // idx → puestos corridos
const counters = ref({})   // idx → valor mostrado (cuenta)
const travelling = ref(false)
const settled = ref(false) // ya viajaron a su lugar
let timers = []
function T(fn, ms) { timers.push(setTimeout(fn, reducedMotion ? 0 : ms)) }
onBeforeUnmount(() => timers.forEach(clearTimeout))

function countUp(idx, target, ms = 380) {
  if (reducedMotion) { counters.value = { ...counters.value, [idx]: target }; return }
  const t0 = performance.now()
  const step = (t) => {
    const k = Math.min(1, (t - t0) / ms)
    counters.value = { ...counters.value, [idx]: target * (1 - Math.pow(1 - k, 3)) }
    if (k < 1) requestAnimationFrame(step)
  }
  requestAnimationFrame(step)
}

function runReveal(res) {
  timers.forEach(clearTimeout); timers = []
  revealed.value = {}; verdict.value = {}; offBy.value = {}; counters.value = {}; settled.value = false
  const order = [...props.order]
  const desired = res.desiredOrder || []
  // posición correcta de cada item (con empates: el puesto que el juego marcó como correcto)
  const correctPos = {}
  desired.forEach((idx, p) => { correctPos[idx] = p })
  order.forEach((idx, p) => { if (res.correctness?.[p]) correctPos[idx] = p })
  if (props.instant) {
    order.forEach((idx, p) => {
      revealed.value[idx] = true
      verdict.value[idx] = res.correctness?.[p] ? 'ok' : 'bad'
      counters.value[idx] = values.value[idx]
      if (!res.correctness?.[p]) offBy.value[idx] = Math.abs(p - (correctPos[idx] ?? p))
    })
    return
  }
  // De atrás para adelante: el último puesto primero, la tensión sube hasta el 1°
  const seq = order.map((idx, p) => ({ idx, p })).reverse()
  let t = 250
  seq.forEach(({ idx, p }, k) => {
    T(() => {
      revealed.value = { ...revealed.value, [idx]: true }
      countUp(idx, values.value[idx])
      soundManager.play('tick')
    }, t)
    T(() => {
      const ok = !!res.correctness?.[p]
      verdict.value = { ...verdict.value, [idx]: ok ? 'ok' : 'bad' }
      soundManager.play(ok ? 'correct' : 'incorrect')
      const el = cardEls.value[idx]
      if (ok && el) { const c = center(el); sparks(c.x, c.y, 8, ['#4ade80', '#fff'], 40) }
    }, t + 420)
    t += k === seq.length - 1 ? 700 : 560 // el primer puesto se hace esperar
  })
  const wrong = order.filter((idx, p) => !res.correctness?.[p])
  if (wrong.length) {
    // El error enseña: las mal puestas viajan a su lugar y dicen cuántos puestos estaban corridas
    T(() => {
      const off = {}
      order.forEach((idx, p) => { if (!res.correctness?.[p]) off[idx] = Math.abs(p - (correctPos[idx] ?? p)) })
      offBy.value = off
      travelling.value = true
      const finalOrder = [...order]
      for (const idx of order) finalOrder[correctPos[idx] ?? order.indexOf(idx)] = idx
      // si hubo empates raros y quedó un hueco, respetar el orden deseado
      shown.value = finalOrder.every(x => x != null) && new Set(finalOrder).size === order.length ? finalOrder : [...desired]
      soundManager.play('swoosh')
    }, t + 300)
    T(() => { settled.value = true; emit('done') }, t + 1300)
  } else {
    T(() => { settled.value = true; soundManager.play('win'); emit('done') }, t + 500)
  }
}
watch(() => props.result, (r) => { if (r) nextTick(() => runReveal(r)) }, { immediate: true })
// Nueva ronda: limpiar
watch(() => props.items, () => {
  timers.forEach(clearTimeout); timers = []
  revealed.value = {}; verdict.value = {}; offBy.value = {}; counters.value = {}
  travelling.value = false; settled.value = false; picked.value = null
  shown.value = [...props.order]
})

function valueText(idx) {
  const v = counters.value[idx]
  if (v == null) return ''
  return props.format(Math.abs(values.value[idx] - v) < 0.001 ? values.value[idx] : Math.round(v))
}
function posOf(idx) { return shown.value.indexOf(idx) }

// Línea de tiempo: diferencia entre extremos (dato curioso)
const spread = computed(() => vMax.value - vMin.value)
</script>

<template>
  <div class="olad" :class="[`v-${variant}`, { horiz: horizontal, vline, intro, 'is-crowded': crowded, 'is-locked': locked || !!result, 'is-dragging': dragPos != null }]" :style="{ '--n': n }">
    <div v-if="!horizontal" class="olad-end top" aria-hidden="true">
      <svg v-if="vline" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><circle cx="12" cy="12" r="9" /><path d="M12 7v5l3 2" /></svg>
      <svg v-else width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d="M12 4l9 14H3z" /></svg>
      <span>{{ startLabel }}</span>
    </div>
    <div v-else class="olad-ends" aria-hidden="true"><span>{{ startLabel }}</span><span>{{ endLabel }}</span></div>

    <div ref="boardEl" class="olad-board" role="listbox" :aria-label="`${startLabel} a ${endLabel}`">
      <!-- regla de la foto de equipo -->
      <div v-if="variant === 'team'" class="olad-ruler" aria-hidden="true"><i v-for="k in 8" :key="k"></i></div>

      <TransitionGroup name="olad" tag="div" class="olad-list">
        <div
          v-for="(idx, pos) in shown" :key="items[idx]?.id ?? idx"
          :ref="el => { if (el) cardEls[idx] = el }"
          class="olad-card"
          :class="[verdict[idx] ? 'is-' + verdict[idx] : '', { 'is-picked': picked === pos, 'is-drag': dragPos === pos, 'is-rev': revealed[idx] }]"
          :style="[cardStyle(pos), { '--i': pos }, variant === 'stairs' ? { '--step': pos } : null]"
          role="option" :aria-selected="picked === pos" tabindex="0"
          :aria-label="`${pos + 1}. ${items[idx]?.name}${revealed[idx] ? ', ' + format(values[idx]) : ''}`"
          @pointerdown="onPointerDown($event, pos)"
          @pointermove="onPointerMove"
          @pointerup="onPointerUp($event, pos)"
          @pointercancel="onPointerUp($event, pos)"
          @keydown="onKey($event, pos)"
        >
          <!-- ESCALERA -->
          <template v-if="variant === 'stairs'">
            <span class="rk">{{ rankAt(pos) }}</span>
            <img :src="items[idx]?.image" :alt="''" class="ph" draggable="false" />
            <span class="who">
              <span class="nm">{{ items[idx]?.name }}</span>
              <span v-if="items[idx]?.teamName" class="club"><img v-if="items[idx]?.teamLogo" :src="items[idx].teamLogo" alt="" draggable="false" />{{ items[idx].teamName }}</span>
            </span>
            <b v-if="revealed[idx]" class="val flap">{{ valueText(idx) }}</b>
            <svg v-else-if="!result" class="grip" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><circle cx="9" cy="6" r="1.6" /><circle cx="15" cy="6" r="1.6" /><circle cx="9" cy="12" r="1.6" /><circle cx="15" cy="12" r="1.6" /><circle cx="9" cy="18" r="1.6" /><circle cx="15" cy="18" r="1.6" /></svg>
          </template>

          <!-- FOTO DE EQUIPO -->
          <template v-else-if="variant === 'team'">
            <span class="fig" :style="{ '--h': revealed[idx] ? (0.55 + norm(values[idx]) * 0.45) : 0.72 }">
              <img :src="items[idx]?.image" :alt="''" class="head" draggable="false" />
              <i class="body"></i>
              <i v-if="revealed[idx]" class="mark" aria-hidden="true"></i>
            </span>
            <span class="nm">{{ cardName(items[idx]) }}</span>
            <b class="val"><template v-if="revealed[idx]">{{ splitVal(valueText(idx))[0] }}<small>{{ splitVal(valueText(idx))[1] }}</small></template><template v-else>?</template></b>
          </template>

          <!-- LÍNEA DE TIEMPO vertical (celular) -->
          <template v-else-if="vline">
            <i class="tl-dot" aria-hidden="true"></i>
            <img :src="items[idx]?.image" :alt="''" class="ph" draggable="false" />
            <span class="who">
              <span class="nm">{{ items[idx]?.name }}</span>
              <span v-if="items[idx]?.teamName" class="club"><img v-if="items[idx]?.teamLogo" :src="items[idx].teamLogo" alt="" draggable="false" />{{ items[idx].teamName }}</span>
            </span>
            <b class="val" :class="{ stamp: revealed[idx] }">{{ revealed[idx] ? valueText(idx) : '????' }}</b>
          </template>

          <!-- LÍNEA DE TIEMPO -->
          <template v-else>
            <img :src="items[idx]?.image" :alt="''" class="ph" draggable="false" />
            <span class="nm">{{ cardName(items[idx]) }}</span>
            <b class="val" :class="{ stamp: revealed[idx] }"><template v-if="revealed[idx]">{{ splitVal(valueText(idx))[0] }}<small>{{ splitVal(valueText(idx))[1] }}</small></template><template v-else>?</template></b>
          </template>

          <span v-if="offBy[idx] && settled" class="off" :title="`Estaba ${offBy[idx]} ${offBy[idx] === 1 ? 'puesto' : 'puestos'} corrida`">↕ {{ offBy[idx] }}</span>
          <span v-if="verdict[idx]" class="tick" aria-hidden="true">{{ verdict[idx] === 'ok' ? '✓' : '✕' }}</span>
        </div>
      </TransitionGroup>

      <!-- eje de la línea de tiempo con los pines -->
      <div v-if="variant === 'timeline' && horizontal" class="olad-axis" aria-hidden="true">
        <i class="line"></i>
        <span v-for="idx in shown" :key="'pin' + idx" class="pin" :class="[{ in: revealed[idx] }, verdict[idx] ? 'is-' + verdict[idx] : '']" :style="{ left: (4 + (1 - norm(values[idx])) * 92) + '%' }">
          <img :src="items[idx]?.image" alt="" />
        </span>
      </div>
    </div>

    <div v-if="!horizontal" class="olad-end bot" aria-hidden="true">
      <svg v-if="!vline" width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d="M12 20L3 6h18z" /></svg>
      <span>{{ endLabel }}</span>
    </div>

    <p v-if="variant === 'timeline' && settled && spread > 0" class="olad-fact">Entre el más veterano y el más joven hay <b>{{ format(spread) }}</b> de diferencia.</p>
    <p v-else-if="!result && !locked" class="olad-hint">{{ variant === 'team' ? 'Tocá uno y después otro para cambiarlos · o arrastrá' : 'Arrastrá o tocá dos para cambiarlos' }}</p>
  </div>
</template>

<style scoped>
.olad { display: grid; gap: 10px; user-select: none; -webkit-user-select: none; }
.olad-ends { display: flex; justify-content: space-between; align-items: baseline; font-family: var(--font-shout); font-style: italic; font-weight: 800; text-transform: uppercase; font-size: 22px; line-height: 1; color: #8b93b8; padding: 0 4px; }
.olad-ends span:first-child { color: #fcd34d; }
.v-timeline .olad-ends span:last-child { color: #a78bfa; }
@media (min-width: 1024px) { .olad-ends { font-size: 30px; } }
.olad-board { position: relative; }
.olad-list { display: flex; flex-direction: column; gap: 8px; }
.horiz .olad-list { flex-direction: row; gap: clamp(4px, 1.4vw, 10px); }
.olad-card { position: relative; touch-action: none; cursor: grab; outline: none; transition: transform .22s cubic-bezier(.2, .8, .2, 1), box-shadow .2s, border-color .2s, background .2s; }
.is-locked .olad-card { cursor: default; }
.is-dragging .olad-card.is-drag { cursor: grabbing; box-shadow: 0 16px 34px rgba(0, 0, 0, .55), 0 0 0 2px #fcd34d; }
.olad-card:focus-visible { box-shadow: 0 0 0 2px #fcd34d; }
.olad-card.is-picked { box-shadow: 0 0 0 2px #fcd34d, 0 12px 26px rgba(0, 0, 0, .45); }
/* Entrada en cascada (Moodboard 10): nada aparece de golpe */
.olad.intro .olad-card { animation: olad-deal .5s cubic-bezier(.22, 1.2, .36, 1) both; animation-delay: calc(var(--i, 0) * 70ms); }
@keyframes olad-deal { from { opacity: 0; translate: 0 16px; scale: .94; } to { opacity: 1; translate: 0 0; scale: 1; } }
/* Extremos de las verticales: grandes y claros (Más caro / Más barato) */
.olad-end { display: flex; align-items: center; gap: 8px; padding: 0 4px; font-family: var(--font-shout); font-weight: 800; font-style: italic; text-transform: uppercase; font-size: 26px; line-height: 1; letter-spacing: .01em; }
.olad-end.top { color: #fcd34d; }
.olad-end.bot { color: #8b93b8; }
.vline .olad-end.bot { color: #a78bfa; }
.olad-move { transition: transform .55s cubic-bezier(.34, 1.25, .64, 1); }
.olad-card .tick { position: absolute; top: -7px; right: -7px; width: 22px; height: 22px; border-radius: 50%; display: grid; place-items: center; font-weight: 900; font-size: 12px; animation: olad-pop .35s cubic-bezier(.34, 1.56, .64, 1) both; }
.olad-card.is-ok .tick { background: #4ade80; color: #052e16; }
.olad-card.is-bad .tick { background: #ef4444; color: #fff; }
.olad-card.is-bad { animation: olad-shake .4s ease; }
.olad-card .off { position: absolute; bottom: -8px; left: 50%; transform: translateX(-50%); z-index: 2; white-space: nowrap; font-family: var(--font-bug); font-weight: 800; font-size: 12px; letter-spacing: .04em; padding: 2px 8px; border-radius: 999px; background: #0b1024; color: #fca5a5; border: 1px solid rgba(239, 68, 68, .5); animation: olad-pop .35s cubic-bezier(.34, 1.56, .64, 1) both; }
@keyframes olad-pop { from { transform: translateX(var(--tx, 0)) scale(.3); opacity: 0; } to { transform: translateX(var(--tx, 0)) scale(1); opacity: 1; } }
.olad-card .off { --tx: -50%; }
@keyframes olad-shake { 20%, 60% { translate: -4px 0; } 40%, 80% { translate: 4px 0; } }

/* ── ESCALERA ── */
.v-stairs .olad-card, .olad.vline .olad-card { display: flex; align-items: center; gap: 10px; min-height: 64px; padding: 8px 12px 8px 8px; border-radius: 14px; border: 1.5px solid rgba(255, 255, 255, .10); background: linear-gradient(90deg, #18204a, #111735); overflow: visible; }
.v-stairs .olad-card { margin-left: calc(var(--step, 0) * clamp(4px, 1.6vw, 10px)); }
.v-stairs .olad-card .rk { flex: none; width: 30px; height: 48px; border-radius: 10px; display: grid; place-items: center; font-family: var(--font-bug); font-weight: 800; font-size: 24px; background: rgba(252, 211, 77, .12); color: #fcd34d; }
.v-stairs .olad-card .ph, .olad.vline .olad-card .ph { flex: none; width: 48px; height: 48px; border-radius: 12px; object-fit: cover; background: rgba(255, 255, 255, .06); pointer-events: none; }
.olad-card .who { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 3px; }
.v-stairs .olad-card .nm, .olad.vline .olad-card .nm { font-family: var(--font-title, inherit); font-weight: 700; font-size: 16px; line-height: 1.1; color: #fff; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.olad-card .club { display: flex; align-items: center; gap: 6px; font-size: 12px; color: #9aa3c0; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.olad-card .club img { width: 16px; height: 16px; object-fit: contain; flex: none; }
.olad-card .grip { flex: none; color: #5b6388; }
.v-stairs .olad-card .val { flex: none; font-family: var(--font-bug); font-weight: 800; font-size: 18px; font-variant-numeric: tabular-nums; }
/* Precio tipo cartel de aeropuerto: se da vuelta al revelarse */
.v-stairs .olad-card .val.flap { padding: 5px 10px; border-radius: 8px; background: #000; color: #fcd34d; letter-spacing: .04em; animation: olad-flap .55s cubic-bezier(.22, 1.2, .36, 1) both; }
@keyframes olad-flap { 0% { transform: rotateX(90deg); } 60% { transform: rotateX(-12deg); } 100% { transform: rotateX(0); } }
.v-stairs .olad-card.is-ok, .olad.vline .olad-card.is-ok { border-color: #4ade80; background: linear-gradient(90deg, rgba(74, 222, 128, .14), #111735); }
.v-stairs .olad-card.is-bad, .olad.vline .olad-card.is-bad { border-color: #ef4444; background: linear-gradient(90deg, rgba(239, 68, 68, .14), #111735); }
@media (max-width: 420px) { .v-stairs .olad-card, .olad.vline .olad-card { min-height: 60px; gap: 8px; } .v-stairs .olad-card .ph, .olad.vline .olad-card .ph { width: 44px; height: 44px; } .v-stairs .olad-card .nm, .olad.vline .olad-card .nm { font-size: 15px; } }

/* ── ESCALERA horizontal (compu): el más caro a la izquierda sobre el escalón más alto ── */
.v-stairs.horiz .olad-list { display: flex; flex-direction: row; align-items: flex-end; gap: 14px; }
.v-stairs.horiz .olad-card { flex: 1 1 0; min-width: 0; margin-left: 0; flex-direction: column; align-items: stretch; gap: 8px; padding: 12px 12px 0; min-height: 0; border-radius: 16px; overflow: hidden; }
.v-stairs.horiz .olad-card .ph { width: 100%; height: clamp(90px, calc(100vh - 560px), 150px); aspect-ratio: auto; border-radius: 12px; object-position: top; }
.v-stairs.horiz .olad-card .who { gap: 4px; }
.v-stairs.horiz .olad-card .nm { font-size: 17px; }
.v-stairs.horiz .olad-card .grip { display: none; }
.v-stairs.horiz .olad-card .val { align-self: stretch; text-align: center; font-size: 22px; }
.v-stairs.horiz .olad-card .rk { order: 10; width: auto; margin: 4px -12px 0; height: calc(132px - var(--step, 0) * 18px); border-radius: 0; font-size: 40px; line-height: 1; background: linear-gradient(180deg, rgba(252, 211, 77, .2), rgba(252, 211, 77, .04)); border-top: 2px solid rgba(252, 211, 77, .5); }

/* ── LÍNEA DE TIEMPO vertical (celular) ── */
.olad.vline .olad-board { padding-left: 40px; }
.olad.vline .olad-board::before { content: ""; position: absolute; left: 14px; top: 6px; bottom: 6px; width: 4px; border-radius: 2px; background: linear-gradient(180deg, #fcd34d, #a78bfa); }
.olad.vline .olad-card .tl-dot { position: absolute; left: -34px; top: 50%; width: 18px; height: 18px; margin-top: -9px; border-radius: 50%; background: #0b1024; border: 3px solid rgba(255, 255, 255, .35); }
.olad.vline .olad-card.is-picked .tl-dot, .olad.vline .olad-card.is-drag .tl-dot { border-color: #fcd34d; }
.olad.vline .olad-card.is-ok .tl-dot { border-color: #4ade80; } .olad.vline .olad-card.is-bad .tl-dot { border-color: #ef4444; }
.olad.vline .olad-card .val { flex: none; font-family: var(--font-bug); font-weight: 800; font-size: 20px; letter-spacing: .06em; color: rgba(255, 255, 255, .35); font-variant-numeric: tabular-nums; }
.olad.vline .olad-card .nm { display: block; width: auto; min-height: 0; text-align: left; -webkit-line-clamp: unset; }
.olad.vline .olad-card .val { display: block; min-height: 0; line-height: 1.1; }
.olad.vline .olad-card .val.stamp { color: #0b1024; font-size: 18px; }
/* Sello con el dato al revelar */
.olad-card .val.stamp { color: #0b1024; background: #f1f5f9; padding: 4px 10px; border-radius: 8px; letter-spacing: 0; box-shadow: 0 6px 14px rgba(0, 0, 0, .4); animation: olad-stamp .5s cubic-bezier(.22, 1.2, .36, 1) both; }
.v-timeline.horiz .olad-card .val.stamp { display: grid; color: #0b1024; }
.olad-card .val.stamp small { color: #475569; }
@keyframes olad-stamp { 0% { opacity: 0; transform: scale(2) rotate(-12deg); } 60% { opacity: 1; transform: scale(.92) rotate(-5deg); } 100% { transform: scale(1) rotate(-4deg); } }

/* ── FOTO DE EQUIPO ── */
.v-team .olad-board { padding-left: 22px; background: linear-gradient(180deg, #1a2250, #0d1330); border: 1px solid rgba(255, 255, 255, .08); border-radius: 20px; padding-top: 14px; padding-bottom: 8px; padding-right: 8px; }
.olad-ruler { position: absolute; left: 6px; top: 14px; bottom: 62px; width: 10px; display: flex; flex-direction: column; justify-content: space-between; border-right: 2px solid rgba(255, 255, 255, .22); }
.olad-ruler i { display: block; height: 2px; background: rgba(255, 255, 255, .22); }
.olad-ruler i:nth-child(odd) { width: 60%; margin-left: 40%; }
.v-team .olad-list { align-items: flex-end; min-height: calc(clamp(150px, 34vw, 220px) + 64px); }
.v-team .olad-card { flex: 1 1 0; min-width: 0; display: grid; justify-items: center; gap: 4px; padding: 6px 2px 8px; border-radius: 16px; border: 2px solid rgba(255, 255, 255, .08); background: rgba(7, 10, 26, .35); }
.v-team .olad-card.is-picked, .v-team .olad-card:focus-visible { border-color: #fcd34d; background: rgba(252, 211, 77, .10); box-shadow: none; }
.v-team .fig { --h: .72; position: relative; width: min(100%, 64px); height: calc(clamp(150px, 34vw, 220px) * var(--h)); display: flex; flex-direction: column; align-items: center; transition: height .7s cubic-bezier(.34, 1.3, .64, 1); }
.v-team .fig .head { flex: none; width: 70%; aspect-ratio: 1; border-radius: 50%; object-fit: cover; box-shadow: 0 0 0 2px rgba(255, 255, 255, .25); pointer-events: none; }
.v-team .fig .body { flex: 1; width: 62%; margin-top: 3px; border-radius: 14px 14px 4px 4px; background: linear-gradient(180deg, rgba(255, 255, 255, .26), rgba(255, 255, 255, .06)); }
.v-team .olad-card.is-picked .fig .body { background: linear-gradient(180deg, rgba(252, 211, 77, .5), rgba(252, 211, 77, .1)); }
.v-team .fig .mark { position: absolute; top: -3px; left: -14%; right: -14%; border-top: 2px dashed rgba(252, 211, 77, .7); }
.v-team .olad-card.is-ok .fig .body { background: linear-gradient(180deg, #4ade80, #15803d); }
.v-team .olad-card.is-bad .fig .body { background: linear-gradient(180deg, #f87171, #991b1b); }
.v-team .nm, .v-timeline .nm { width: 100%; text-align: center; font-size: 11px; font-weight: 600; color: #e2e8f0; line-height: 1.15; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; min-height: 2.3em; }
.v-team .val, .v-timeline .val { display: grid; justify-items: center; min-height: 2.1em; line-height: 1; font-family: var(--font-bug); font-weight: 800; font-size: 17px; color: #fde68a; font-variant-numeric: tabular-nums; }
.v-team .val small, .v-timeline .val small { font-size: 10px; letter-spacing: .08em; text-transform: uppercase; color: #c9a94a; margin-top: 2px; }
.horiz .olad-card .off { top: -8px; bottom: auto; left: -6px; --tx: 0; }
/* 6-7 cartas en fila en celu: menos aire, apellido a 12 px, valor a 14 px.
   Cada carta sigue midiendo ≥ 44 px de ancho (toque). */
@media (max-width: 480px) {
  .is-crowded .olad-list { gap: 3px; }
  .is-crowded .olad-card { padding-left: 1px; padding-right: 1px; min-width: 44px; }
  .is-crowded .nm { font-size: 12px; letter-spacing: -0.01em; overflow-wrap: anywhere; hyphens: auto; }
  .is-crowded .val { font-size: 14px; }
  .is-crowded .val small { font-size: 9px; letter-spacing: .04em; }
  .v-team.is-crowded .olad-board { padding-left: 16px; }
  .v-team.is-crowded .olad-ruler { left: 3px; width: 8px; }
  .v-team.is-crowded .fig { width: 100%; }
}
/* Escalera con 7 en pantallas bajas: filas de 44 px */
@media (max-height: 700px) {
  .v-stairs .olad-list { gap: 6px; }
  .v-stairs .olad-card { min-height: 44px; padding-top: 4px; padding-bottom: 4px; }
  .v-stairs .olad-card .ph { width: 32px; height: 32px; }
}

.v-team .val { color: #fde68a; }
@media (min-width: 1024px) {
  .v-team .olad-board { padding-left: 34px; padding-right: 14px; }
  .v-team .olad-ruler { left: 12px; width: 14px; }
  .v-team { --figmax: clamp(180px, calc(100vh - 430px), 330px); }
  .v-team .olad-list { gap: 18px; min-height: calc(var(--figmax) + 80px); }
  .v-team .fig { width: min(100%, 110px); height: calc(var(--figmax) * var(--h)); }
  .v-team .olad-card { padding: 10px 6px 12px; }
  .v-team .nm { font-family: var(--font-title, inherit); font-weight: 700; font-size: 15px; }
  .v-team .val { font-size: 24px; }
}

/* ── LÍNEA DE TIEMPO ── */
.v-timeline .olad-card { flex: 1 1 0; min-width: 0; display: grid; justify-items: center; gap: 6px; padding: 10px 6px; border-radius: 16px; border: 1.5px solid rgba(255, 255, 255, .10); background: linear-gradient(180deg, #1a2250, #111735); }
.v-timeline .olad-card .ph { width: min(100%, 52px); aspect-ratio: 1; border-radius: 50%; object-fit: cover; box-shadow: 0 0 0 2px rgba(255, 255, 255, .15); pointer-events: none; }
.v-timeline .olad-card.is-ok { border-color: #4ade80; }
.v-timeline .olad-card.is-bad { border-color: #ef4444; }
.olad-axis { position: relative; height: 54px; margin-top: 12px; }
.olad-axis .line { position: absolute; left: 0; right: 0; top: 33px; height: 6px; border-radius: 3px; background: linear-gradient(90deg, #fcd34d, #a78bfa); }
@media (min-width: 1024px) {
  .v-timeline.horiz .olad-list { gap: 16px; }
  .v-timeline.horiz .olad-card { padding: 14px 10px 16px; border-radius: 18px; gap: 8px; }
  .v-timeline.horiz .olad-card .ph { width: min(100%, 120px); aspect-ratio: 4 / 5; border-radius: 14px; object-position: top; box-shadow: none; background: rgba(255, 255, 255, .05); }
  .v-timeline.horiz .nm { font-family: var(--font-title, inherit); font-weight: 700; font-size: 16px; }
  .v-timeline.horiz .val { font-size: 26px; }
  .v-timeline.horiz .val.stamp { padding: 6px 12px; }
}
.olad-axis .pin { position: absolute; top: 0; width: 28px; margin-left: -14px; display: grid; justify-items: center; opacity: 0; transform: translateY(-18px); transition: opacity .3s, transform .45s cubic-bezier(.34, 1.56, .64, 1), left .5s; }
.olad-axis .pin.in { opacity: 1; transform: none; }
.olad-axis .pin img { width: 24px; height: 24px; border-radius: 50%; object-fit: cover; border: 2px solid #fff; }
.olad-axis .pin::after { content: ""; width: 2px; height: 12px; background: #fff; }
.olad-axis .pin.is-ok img { border-color: #4ade80; } .olad-axis .pin.is-bad img { border-color: #ef4444; }
.olad-fact { margin: 0; text-align: center; font-size: 13px; color: #c5cbe8; animation: olad-in .4s ease both; }
.olad-fact b { color: #fcd34d; }
@keyframes olad-in { from { opacity: 0; transform: translateY(6px); } to { opacity: 1; transform: none; } }
.olad-hint { margin: 0; text-align: center; font-size: 12px; color: #5b6388; }

@media (prefers-reduced-motion: reduce) {
  .olad-card, .olad-card .val, .olad-move, .v-team .fig, .olad-axis .pin { transition: none !important; }
  .olad-card, .olad-card .val, .olad-card .tick, .olad-card .off, .olad-card.is-bad { animation: none !important; }
}
</style>
