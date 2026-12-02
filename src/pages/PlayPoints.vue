<script setup>
/**
 * JUGAR · LOS 14 JUEGOS (diseño V4 aprobado: V4Jugar)
 *
 * · Cabecera: volver al Inicio, "Los N juegos" y cuándo se reinicia la jornada.
 * · Resumen de la jornada (moodboard 10, fila 09): anillo jugados/total, ✓ y ✕,
 *   tira con el resultado de cada juego y los premios de hoy como pista con medallas.
 * · "Te quedan N" (más los bloqueados al final) y "Jugados hoy" con ✓ / ✕.
 * Los datos salen de useJornada (mismos services que el Inicio).
 */
import { computed, onMounted, ref } from 'vue'
import { RouterLink } from 'vue-router'
import { useJornada } from '../components/home/useJornada'
import GameCard from '../components/game/GameCard.vue'

const j = useJornada()
const { state } = j
onMounted(j.load)

const match = () => true

const todoShown = computed(() => j.todo.value.filter(match))
const lockedShown = computed(() => j.locked.value.filter(match))
const playedShown = computed(() => j.played.value.filter(match))
const playedWins = computed(() => playedShown.value.filter(g => j.resultOf(g.slug) === 'win').length)
const playedLosses = computed(() => playedShown.value.length - playedWins.value)

// "1 intento por juego": el límite real del día (PRO puede tener más)
const attempts = computed(() => {
  const r = j.todo.value.map(g => Number(state.availability[g.slug]?.remaining) || 0)
  return Math.max(1, ...r, 1)
})

// Anillo: ganados (verde) y perdidos (rojo) sobre el total de juegos
const ring = computed(() => {
  const n = Math.max(1, j.total.value)
  const w = (j.wins.value / n) * 100
  const l = w + (j.losses.value / n) * 100
  return { background: `conic-gradient(#4ade80 0 ${w}%, #f87171 ${w}% ${l}%, rgba(255,255,255,.08) ${l}% 100%)` }
})
// Tira: un cuadradito por juego con su resultado de hoy
const strip = computed(() => state.games.map(g => {
  const st = !j.unlocked(g.slug) ? 'lock' : !j.isPlayed(g.slug) ? 'todo' : j.resultOf(g.slug) === 'win' ? 'win' : 'loss'
  return { slug: g.slug, st, aria: `${g.name || g.slug}: ${({ lock: 'bloqueado', todo: 'por jugar', win: 'ganado', loss: 'perdido' })[st]}` }
}))
// Pista de premios: posición de cada medalla y cuánto está lleno
const trackFill = computed(() => Math.min(100, (j.wins.value / Math.max(1, j.total.value)) * 100))
const nextHint = computed(() => {
  const m = j.nextMilestone.value
  if (!m || m.got) return ''
  return m.left === 1 ? `Ganá 1 más para ${m.name}` : `Faltan ${m.left} para ${m.name}`
})

// Premios de hoy: cobrado (✓) · el próximo (dorado) · pendientes
const prizes = computed(() => {
  const next = j.nextMilestone.value
  return j.milestones.value.map(m => {
    const st = m.got ? 'done' : (next && next.at === m.at ? 'next' : '')
    return {
      ...m, st,
      x: (m.at / Math.max(1, j.total.value)) * 100,
      label: m.name,
      sub: m.got ? 'cobrado' : m.owned ? 'ya es tuyo' : `faltan ${m.left}`,
      aria: `Al ganar ${m.at}: ${m.name}${m.points ? `, +${m.points} XP` : ''}${m.got ? ', cobrado' : ''}`,
    }
  })
})
</script>

<template>
  <section class="jg" aria-label="Los juegos de hoy">
    <!-- Cabecera -->
    <header class="jg-head">
      <RouterLink to="/" class="jg-back" aria-label="Volver al Inicio">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7" /></svg>
      </RouterLink>
      <h1 class="jg-title">Los {{ state.games.length || 14 }} juegos</h1>
      <span class="jg-reset" :class="{ soon: j.lastHour.value }">
        <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" aria-hidden="true"><circle cx="12" cy="13" r="8" /><path d="M12 9v4l3 2" /></svg>
        se reinicia en <span class="tabular-nums">{{ j.resetText.value }}</span>
      </span>
    </header>

    <!-- Resumen de la jornada (moodboard 10 · fila 09) -->
    <section class="jg-sum" aria-label="Resumen de la jornada">
      <div class="jg-sum-top">
        <div class="jg-ring" :style="ring" role="img" :aria-label="`Jugaste ${j.played.value.length} de ${j.total.value}`">
          <div class="in">
            <span class="n">{{ state.loading ? '–' : j.played.value.length }}</span>
            <span class="of">de {{ state.loading ? '–' : j.total.value }}</span>
          </div>
        </div>
        <div class="jg-wl">
          <div class="wl w"><span class="ic" aria-hidden="true">✓</span><b>{{ state.loading ? '–' : j.wins.value }}</b><span class="t">{{ j.wins.value === 1 ? 'ganado' : 'ganados' }}</span></div>
          <div class="wl l"><span class="ic" aria-hidden="true">✕</span><b>{{ state.loading ? '–' : j.losses.value }}</b><span class="t">{{ j.losses.value === 1 ? 'perdido' : 'perdidos' }}</span></div>
        </div>
        <div class="jg-strip" :style="{ '--n': strip.length }">
          <span v-for="(g, i) in strip" :key="g.slug" class="sq" :class="'is-' + g.st" :style="{ animationDelay: (i * 30) + 'ms' }" role="img" :aria-label="g.aria">
            <template v-if="g.st === 'win'">✓</template><template v-else-if="g.st === 'loss'">✕</template><template v-else-if="g.st === 'lock'">–</template>
          </span>
        </div>
      </div>
      <div v-if="prizes.length" class="jg-prz">
        <div class="jg-prz-h"><span class="lb gold">PREMIOS DE HOY</span><span class="lb">{{ nextHint }}</span></div>
        <div class="jg-track">
          <i class="rail"></i>
          <i class="fill" :style="{ width: trackFill + '%' }"></i>
          <div v-for="p in prizes" :key="p.code" class="md" :class="'is-' + (p.st || 'idle')" :style="{ left: p.x + '%' }" :aria-label="p.aria" role="img">
            <span class="dot">
              <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" aria-hidden="true"><circle cx="12" cy="9" r="6" /><path d="M8.5 14L7 22l5-3 5 3-1.5-8" /></svg>
            </span>
          </div>
        </div>
        <div class="jg-prz-names">
          <div v-for="p in prizes" :key="'n' + p.code" class="pn" :class="'is-' + (p.st || 'idle')" aria-hidden="true">
            <span class="at">{{ p.at }}</span><span class="nm">{{ p.label }}</span>
          </div>
        </div>
      </div>
    </section>

    <!-- Esqueleto -->
    <div v-if="state.loading" class="jg-grid" aria-busy="true" aria-label="Preparando la jornada">
      <div v-for="k in 9" :key="k" class="sk"></div>
    </div>

    <template v-else>
      <!-- Te quedan -->
      <template v-if="todoShown.length || lockedShown.length">
        <div class="jg-h">
          <h2>Te quedan <span class="g">{{ todoShown.length }}</span></h2>
          <span class="aside">{{ attempts }} {{ attempts === 1 ? 'intento' : 'intentos' }} por juego</span>
        </div>
        <div class="jg-grid">
          <div v-for="(g, i) in todoShown" :key="g.slug" class="cell" :style="{ animationDelay: (i * 40) + 'ms' }">
            <GameCard :data-game-slug="g.slug" :game="g" :unlocked="true" :user-level="state.level"
              :availability="state.availability[g.slug]" :streak="state.streaks[g.slug] || 0" :to="j.toChallenge(g.slug)" />
          </div>
          <div v-for="g in lockedShown" :key="g.slug" class="cell">
            <GameCard :game="g" :unlocked="false" :unlock-level="j.getGameUnlockLevel(g.slug)" :user-level="state.level" />
          </div>
        </div>
      </template>

      <!-- Jugados hoy -->
      <template v-if="playedShown.length">
        <div class="jg-h">
          <h2>Jugados hoy</h2>
          <span class="wl"><span class="w">{{ playedWins }} {{ playedWins === 1 ? 'ganado' : 'ganados' }}</span><span class="sep"> · </span><span class="l">{{ playedLosses }} {{ playedLosses === 1 ? 'perdido' : 'perdidos' }}</span></span>
        </div>
        <div class="jg-grid">
          <div v-for="g in playedShown" :key="g.slug" class="cell">
            <GameCard :data-game-slug="g.slug" :game="g" :unlocked="true" :user-level="state.level"
              :availability="state.availability[g.slug]" :streak="state.streaks[g.slug] || 0" :to="j.toChallenge(g.slug)" />
          </div>
        </div>
      </template>
    </template>
  </section>
</template>

<style scoped>
.jg { --pad: 14px; position: relative; max-width: 640px; margin: -40px auto 0; padding: 0 0 24px; display: flex; flex-direction: column; gap: 12px; color: #f1f5f9; }
.jg::before { content: ""; position: absolute; left: 50%; top: -40px; width: 100vw; height: 240px; transform: translateX(-50%); background: radial-gradient(90% 100% at 50% 0%, rgba(16, 185, 129, .16), transparent 70%); pointer-events: none; z-index: -1; }
@media (max-width: 639px) { .jg { margin-left: -10px; margin-right: -10px; } }

/* cabecera */
.jg-head { height: 56px; display: flex; align-items: center; gap: 4px; margin-left: -10px; }
.jg-back { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; color: #e2e8f0; flex: none; }
.jg-back:active { background: rgba(255, 255, 255, .06); }
.jg-title { flex: 1; min-width: 0; margin: 0; font-family: var(--font-display); font-weight: 700; font-size: 22px; white-space: nowrap; }
.jg-reset { display: flex; align-items: center; gap: 5px; padding: 5px 10px; border-radius: 999px; background: rgba(255, 255, 255, .06); border: 1px solid rgba(255, 255, 255, .08); font-family: var(--font-bug); font-weight: 700; font-size: 14px; color: #cbd5e1; white-space: nowrap; }
.jg-reset.soon { background: rgba(239, 68, 68, .18); border-color: rgba(248, 113, 113, .45); color: #fecaca; }

/* resumen de la jornada */
.jg-sum { border-radius: 22px; padding: 16px; background: linear-gradient(180deg, #151c3f, #0c1230); border: 1px solid rgba(252, 211, 77, .22); display: flex; flex-direction: column; gap: 14px; animation: jg-in .4s ease-out both; }
.jg-sum-top { display: grid; grid-template-columns: auto 1fr; gap: 14px 16px; align-items: center; }
.lb { font-size: 10.5px; font-weight: 800; letter-spacing: 1.2px; color: #94a3b8; }
.lb.gold { color: #fcd34d; }
.jg-ring { width: 104px; height: 104px; border-radius: 50%; display: grid; place-items: center; transition: background .6s; }
.jg-ring .in { width: 82px; height: 82px; border-radius: 50%; background: #0d1330; display: flex; flex-direction: column; align-items: center; justify-content: center; }
.jg-ring .n { font-family: var(--font-bug); font-weight: 800; font-size: 38px; line-height: .9; font-variant-numeric: tabular-nums; }
.jg-ring .of { font-family: var(--font-bug); font-weight: 700; font-size: 14px; color: #94a3b8; }
.jg-wl { display: flex; flex-direction: column; gap: 8px; }
.wl { display: flex; align-items: center; gap: 10px; }
.wl .ic { width: 30px; height: 30px; border-radius: 50%; display: grid; place-items: center; font-weight: 900; font-size: 15px; flex: none; }
.wl.w .ic { background: #4ade80; color: #052e16; } .wl.l .ic { background: #f87171; color: #3b0a0a; }
.wl b { font-family: var(--font-bug); font-weight: 800; font-size: 32px; line-height: 1; font-variant-numeric: tabular-nums; }
.wl .t { font-size: 11px; font-weight: 800; letter-spacing: 1.2px; text-transform: uppercase; color: #94a3b8; }
.jg-strip { grid-column: 1 / -1; display: grid; grid-template-columns: repeat(7, minmax(0, 1fr)); gap: 5px; }
.sq { aspect-ratio: 1; border-radius: 9px; display: grid; place-items: center; font-weight: 900; font-size: 13px; background: rgba(255, 255, 255, .04); border: 1px solid rgba(255, 255, 255, .10); color: #94a3b8; animation: jg-in .32s ease-out both; }
.sq.is-win { background: rgba(74, 222, 128, .22); border-color: rgba(74, 222, 128, .6); color: #4ade80; }
.sq.is-loss { background: rgba(248, 113, 113, .18); border-color: rgba(248, 113, 113, .55); color: #f87171; }
.sq.is-lock { background: rgba(255, 255, 255, .02); border-color: rgba(255, 255, 255, .06); color: #64748b; }
.jg-prz { display: flex; flex-direction: column; gap: 10px; padding-top: 12px; border-top: 1px solid rgba(255, 255, 255, .07); }
.jg-prz-h { display: flex; justify-content: space-between; gap: 8px; }
.jg-track { position: relative; height: 46px; margin: 0 22px; }
.jg-track .rail, .jg-track .fill { position: absolute; left: 0; top: 16px; height: 8px; border-radius: 4px; }
.jg-track .rail { right: 0; background: rgba(255, 255, 255, .08); }
.jg-track .fill { background: linear-gradient(90deg, #4ade80, #fcd34d); transition: width .8s cubic-bezier(.22, 1.2, .36, 1); }
.md { position: absolute; top: 0; width: 40px; margin-left: -20px; }
.md .dot { width: 40px; height: 40px; border-radius: 50%; display: grid; place-items: center; background: #141a38; border: 3px solid rgba(255, 255, 255, .18); color: #94a3b8; }
.jg-prz-names { display: flex; gap: 4px; }
.pn { flex: 1; min-width: 0; display: flex; flex-direction: column; align-items: center; text-align: center; gap: 1px; }
.pn .at { font-family: var(--font-bug); font-weight: 800; font-size: 16px; line-height: 1; color: #94a3b8; }
.pn .nm { font-size: 10px; font-weight: 700; line-height: 1.15; color: #94a3b8; overflow-wrap: anywhere; }
.pn.is-done .at, .pn.is-done .nm { color: #4ade80; }
.pn.is-next .at, .pn.is-next .nm { color: #fcd34d; }
.md.is-done .dot { background: #4ade80; border-color: #86efac; color: #052e16; }
.md.is-next .dot { background: #fcd34d; border-color: #fde68a; color: #2a1700; animation: md-pulse 1.6s ease infinite; }
@keyframes md-pulse { 0%, 100% { box-shadow: 0 0 0 0 rgba(252, 211, 77, .55); } 50% { box-shadow: 0 0 0 8px rgba(252, 211, 77, 0); } }
@media (min-width: 560px) { .md { width: 48px; margin-left: -24px; } .md .dot { width: 48px; height: 48px; } .jg-track { height: 52px; } .jg-track .rail, .jg-track .fill { top: 20px; } }
@media (min-width: 900px) {
  .jg-sum-top { grid-template-columns: auto auto 1fr; }
  .jg-strip { grid-column: auto; grid-template-columns: repeat(min(var(--n), 14), minmax(0, 1fr)); }
}
@media (prefers-reduced-motion: reduce) { .jg-sum, .sq, .md.is-next .dot { animation: none; } .jg-track .fill { transition: none; } }

/* grillas */
.jg-h { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; margin-top: 2px; }
.jg-h h2 { margin: 0; font-family: var(--font-display); font-weight: 700; font-size: 17px; }
.jg-h .g { color: #4ade80; }
.jg-h .aside { font-size: 12px; color: #64748b; }
.jg-h .wl { font-family: var(--font-bug); font-weight: 800; font-size: 14px; }
.jg-h .wl .w { color: #4ade80; } .jg-h .wl .l { color: #f87171; } .jg-h .wl .sep { color: #475569; }
.jg-grid { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 10px 8px; align-items: start; }
@media (min-width: 560px) { .jg-grid { grid-template-columns: repeat(4, minmax(0, 1fr)); } }
.cell { animation: jg-in .32s ease-out both; }
@keyframes jg-in { from { opacity: 0; transform: translateY(8px); } to { opacity: 1; transform: none; } }
.jg-empty { margin: 8px 0; text-align: center; font-size: 13px; color: #64748b; }
.sk { aspect-ratio: 4 / 5; border-radius: 14px; background: linear-gradient(100deg, rgba(255, 255, 255, .04) 30%, rgba(255, 255, 255, .09) 50%, rgba(255, 255, 255, .04) 70%) 0 0 / 300% 100%; animation: sk 1.3s linear infinite; }
@keyframes sk { from { background-position: 100% 0; } to { background-position: -50% 0; } }
@media (prefers-reduced-motion: reduce) { .cell, .sk { animation: none; } }
</style>
