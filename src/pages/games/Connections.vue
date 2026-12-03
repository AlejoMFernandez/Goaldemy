<script>
import GameShell from '../../components/game/GameShell.vue'
import GamePreviewModal from '../../components/game/GamePreviewModal.vue'
import GameSummaryPopup from '../../components/game/GameSummaryPopup.vue'
import ScoreBug from '../../components/game/ScoreBug.vue'
import { getAllPlayers } from '../../services/players'
import { generateDailyBoard, generateRandomBoard } from '../../services/connections-sections'
import { getGameMetadata, gameSummaryBlurb } from '../../services/games'
import { isChallengeAvailable, startChallengeSession, completeChallengeSession, fetchLifetimeMaxStreak } from '../../services/game-modes'
import { captureLevelSnapshot } from '../../services/xp'
import { awardXpBatch } from '../../services/game-xp'
import { celebrateCorrect, celebrateGameWin, announceGameLoss, celebrateGameLevelUp, openSummary } from '../../services/game-celebrations'
import { playCorrectSound, playIncorrectSound } from '../../services/sounds'
import * as fx from '../../services/game-fx'

// Mismos 4 colores del moodboard 09 (sección 03): dorado, verde, celeste, lila.
const GROUP_COLORS = ['#fcd34d', '#4ade80', '#38bdf8', '#c4b5fd']
const GROUP_TEXT = ['#422006', '#052e16', '#03324a', '#2e1065']

function surname(name) {
  const w = (name || '').trim().split(' ')
  if (w.length < 2) return name || ''
  if (/^(júnior|junior|jr\.?)$/i.test(w[w.length - 1])) return w[0]
  return w.slice(1).join(' ')
}

export default {
  name: 'Connections',
  components: { GameShell, GamePreviewModal, GameSummaryPopup, ScoreBug },
  computed: {
    gameMetadata() { return getGameMetadata('connections') },
    selectedCount() { return this.selected.size },
    canVerify() { return this.selected.size === 4 && !this.gameOver && !this.busy },
  },
  data() {
    return {
      loading: true,
      allPlayers: [],
      groups: [],
      remainingPlayers: [],
      solvedGroups: [],
      selected: new Set(),
      mistakes: 0,
      maxMistakes: 3,
      gameOver: false,
      won: false,
      busy: false, // true mientras corre la animación de vuelo (bloquea clicks)
      almostGroup: null,
      almostTimer: null,
      tileRefs: {},
      solvedRows: {},
      // mode / challenge
      mode: 'normal',
      reviewMode: false,
      overlayOpen: false,
      availability: { available: true, reason: null },
      sessionId: null,
      // XP
      allowXp: true,
      xpEarned: 0,
      score: 0,
      corrects: 0,
      // summary / levels
      showSummary: false,
      lifetimeMaxStreak: 0,
      levelBefore: null,
      levelAfter: null,
      xpBeforeTotal: 0,
      xpAfterTotal: 0,
      beforePercent: 0,
      afterPercent: 0,
      progressShown: 0,
      xpToNextAfter: null,
      // difficulty
      selectedDifficulty: 'normal',
      difficultyConfig: null,
    }
  },
  mounted() {
    const mode = (this.$route.query.mode || '').toString().toLowerCase()
    if (mode === 'free') this.mode = 'free'
    else if (mode === 'challenge') this.mode = 'challenge'
    else if (mode === 'review') { this.mode = 'challenge'; this.reviewMode = true }
    else this.mode = 'normal'
    if (this.mode === 'free') this.allowXp = false

    this.load()

    if (this.reviewMode) {
      import('../../services/game-modes').then(async (mod) => {
        const last = await mod.fetchTodayLastSession('connections')
        if (last) {
          const m = last.metadata || {}
          this.score = Number(last.score_final || 0)
          this.corrects = Number(m.corrects || 0)
          const v = m.xpView || {}
          if (v.levelAfter != null) {
            this.levelBefore = v.levelBefore ?? null
            this.xpBeforeTotal = v.xpBeforeTotal ?? 0
            this.levelAfter = v.levelAfter ?? null
            this.xpAfterTotal = v.xpAfterTotal ?? 0
            this.beforePercent = v.beforePercent ?? 0
            this.afterPercent = v.afterPercent ?? 0
            this.xpToNextAfter = v.xpToNextAfter ?? null
            this.progressShown = this.afterPercent
          }
          try { this.lifetimeMaxStreak = Math.max(await mod.fetchLifetimeMaxStreak('connections') || 0, 0) } catch {}
          this.gameOver = true
          this.showSummary = true
        }
      }).catch(() => {})
    } else if (this.mode === 'challenge') {
      this.overlayOpen = true
      this.checkAvailability()
    }
  },
  methods: {
    surname,
    blurb() { return gameSummaryBlurb('connections') },
    backPath() { return this.mode === 'free' ? '/play/free' : '/play/points' },
    load() {
      // getAllPlayers() (roster completo): connections-sections.js aplica su
      // propia regla fija de fame 1-2, sin depender de la dificultad global.
      this.allPlayers = getAllPlayers()
      this.loading = false
      if (this.mode !== 'challenge') this.setupBoard(false)
    },
    setupBoard(daily) {
      const result = daily ? generateDailyBoard(this.allPlayers) : generateRandomBoard(this.allPlayers)
      if (!result) { this.gameOver = true; return }
      this.groups = result
      this.solvedGroups = []
      this.selected = new Set()
      this.mistakes = 0
      this.gameOver = false
      this.won = false
      this.busy = false
      this.xpEarned = 0
      this.score = 0
      this.corrects = 0
      this.tileRefs = {}
      this.solvedRows = {}
      const all = result.flatMap(g => g.players)
      this.remainingPlayers = [...all].sort(() => Math.random() - 0.5)
    },
    setTileRef(id, el) { if (el) this.tileRefs[id] = el },
    toggleSelect(player) {
      if (this.gameOver || this.busy) return
      const next = new Set(this.selected)
      if (next.has(player.id)) next.delete(player.id)
      else if (next.size < 4) next.add(player.id)
      this.selected = next
    },
    isSelected(player) { return this.selected.has(player.id) },
    clearSelection() { this.selected = new Set() },

    async verify() {
      if (this.selected.size !== 4 || this.gameOver || this.busy) return
      const selIds = [...this.selected]
      const match = this.groups.find(g => {
        const gIds = new Set(g.players.map(p => p.id))
        return selIds.every(id => gIds.has(id)) && gIds.size === 4
      })

      if (match) {
        this.busy = true
        await this.solveGroup(match)
        this.busy = false
      } else {
        playIncorrectSound()
        this.mistakes++
        const tiles = selIds.map(id => this.tileRefs[id]).filter(Boolean)
        tiles.forEach(t => { t.classList.remove('shake'); void t.offsetWidth; t.classList.add('shake') })

        if (this.almostTimer) clearTimeout(this.almostTimer)
        this.almostGroup = null
        const selSet = new Set(selIds)
        for (const g of this.groups) {
          const gIds = g.players.map(p => p.id)
          const overlap = gIds.filter(id => selSet.has(id)).length
          if (overlap === 3) { this.almostGroup = g.label; break }
        }
        if (this.almostGroup) {
          this.almostTimer = setTimeout(() => { this.almostGroup = null; this.almostTimer = null }, 1800)
        }

        if (this.mistakes >= this.maxMistakes) {
          this.gameOver = true
          this.won = false
          this.revealRemaining()
          setTimeout(() => announceGameLoss(), 200)
          if (this.mode === 'challenge') this.finishChallenge('loss')
        } else {
          setTimeout(() => { this.selected = new Set() }, 350)
        }
      }
    },

    // Vuela las 4 figuritas (60ms de diferencia) a su fila, después escribe el
    // nombre del grupo letra por letra y tira chispas (moodboard 09, sec. 03).
    async solveGroup(match) {
      const selIds = [...this.selected]
      const idx = this.solvedGroups.length
      const color = GROUP_COLORS[idx] || GROUP_COLORS[0]
      const textColor = GROUP_TEXT[idx] || GROUP_TEXT[0]
      const tiles = selIds.map(id => this.tileRefs[id]).filter(Boolean)
      const stage = this.$refs.stage

      // 1 · Se levantan juntas (Moodboard 10)
      if (!fx.reducedMotion) {
        tiles.forEach(el => el.classList.add('cx-lift'))
        await new Promise(r => setTimeout(r, 220))
      }
      this.solvedGroups.push({ ...match, color, textColor, revealedLabel: '', pending: true, stamp: false })
      this.selected = new Set()
      await this.$nextTick()

      const rowEl = this.$refs.solvedRows?.[this.solvedGroups.length - 1]
      let clones = []
      if (stage && rowEl && tiles.length === 4 && !fx.reducedMotion) {
        // 2 · Viajan grandes, en arco, hasta su lugar en la franja (que todavía no se ve)
        const stageRect = stage.getBoundingClientRect()
        const rowRect = rowEl.getBoundingClientRect()
        const slots = [...rowEl.querySelectorAll('.cx-band-p img')]
        await Promise.all(tiles.map((el, j) => new Promise((resolve) => {
          const r = el.getBoundingClientRect()
          const clone = el.cloneNode(true)
          clone.classList.remove('cx-lift', 'cx-tile-sel')
          clone.style.cssText = `position:absolute;left:${r.left - stageRect.left}px;top:${r.top - stageRect.top}px;width:${r.width}px;height:${r.height}px;z-index:30;margin:0;pointer-events:none;border-color:#fcd34d;box-shadow:0 14px 26px rgba(0,0,0,.5);`
          stage.appendChild(clone)
          clones.push(clone)
          el.style.visibility = 'hidden'
          const slot = slots[j]?.getBoundingClientRect()
          const tx = slot ? slot.left + slot.width / 2 : rowRect.left + rowRect.width * (j + 0.5) / 4
          const ty = rowRect.top + rowRect.height / 2
          const dx = tx - (r.left + r.width / 2)
          const dy = ty - (r.top + r.height / 2)
          const land = Math.min(1, (rowRect.height * 0.86) / r.height)
          const anim = clone.animate([
            { transform: 'translate(0,0) scale(1.06)' },
            { transform: `translate(${dx * 0.5}px, ${dy * 0.5 - 50}px) scale(${(1 + land) / 2}) rotate(${j % 2 ? 4 : -4}deg)`, offset: 0.5 },
            { transform: `translate(${dx}px, ${dy}px) scale(${land})` },
          ], { duration: 560, delay: j * 80, easing: 'cubic-bezier(.45,0,.25,1)', fill: 'forwards' })
          anim.onfinish = () => resolve()
        })))
        await new Promise(r => setTimeout(r, 120))
      } else {
        tiles.forEach(el => { el.style.visibility = 'hidden' })
      }

      playCorrectSound()
      celebrateCorrect()
      this.remainingPlayers = this.remainingPlayers.filter(p => !selIds.includes(p.id))
      const solved = this.solvedGroups[this.solvedGroups.length - 1]
      solved.pending = false
      // 3 · La franja se arma detrás y las fichas se funden en sus avatares
      clones.forEach((c, j) => {
        const t = getComputedStyle(c).transform
        const fade = c.animate([
          { transform: t === 'none' ? 'none' : t, opacity: 1 },
          { transform: `${t === 'none' ? '' : t} scale(.32)`, opacity: 0 },
        ], { duration: 320, delay: 140 + j * 50, easing: 'cubic-bezier(.5,0,.75,0)', fill: 'forwards' })
        fade.onfinish = () => c.remove()
      })
      this.corrects++
      let gained = 0
      if (this.allowXp) { gained = this.difficultyConfig?.xpPerGroup || 50; this.xpEarned += gained }
      this.score += 50

      await this.$nextTick()
      const finalRowEl = this.$refs.solvedRows?.[this.solvedGroups.length - 1]
      if (finalRowEl) {
        const c = fx.center(finalRowEl)
        fx.sparks(c.x, c.y, 16, [color, '#fff'], 80)
        if (gained > 0 && this.$refs.bug) {
          fx.flyTo({ from: finalRowEl, to: this.$refs.bug.xpEl(), html: `+${gained} XP`, className: 'gfx-xp', duration: 520 })
            .then(() => this.$refs.bug.bumpXp())
        }
      }
      // 3 · El nombre del grupo se arma letra por letra dentro de la franja.
      const label = match.label
      const per = Math.max(12, Math.min(30, Math.round(360 / Math.max(1, label.length))))
      for (let i = 0; i < label.length; i++) {
        solved.revealedLabel = label.slice(0, i + 1)
        // eslint-disable-next-line no-await-in-loop
        await new Promise((r) => setTimeout(r, fx.reducedMotion ? 0 : per))
      }
      // 4 · Cae el sello ¡Conexión!
      if (!fx.reducedMotion) {
        solved.stamp = true
        setTimeout(() => { solved.stamp = false }, 1300)
      }

      if (this.solvedGroups.length === 4) {
        this.won = true
        this.gameOver = true
        if (this.allowXp) this.xpEarned += (this.difficultyConfig?.xpCompletion || 150)
        setTimeout(() => celebrateGameWin(), 200)
        if (this.mode === 'challenge') this.finishChallenge('win')
      }
    },

    revealRemaining() {
      const solved = new Set(this.solvedGroups.flatMap(g => g.players.map(p => p.id)))
      for (const g of this.groups) {
        if (g.players.every(p => solved.has(p.id))) continue
        const idx = this.solvedGroups.length
        this.solvedGroups.push({ ...g, color: GROUP_COLORS[idx] || GROUP_COLORS[0], textColor: GROUP_TEXT[idx] || GROUP_TEXT[0], revealedLabel: g.label, pending: false })
      }
      this.remainingPlayers = []
    },
    async checkAvailability() { this.availability = await isChallengeAvailable('connections') },
    async startChallenge({ difficulty, config }) {
      if (!this.availability.available) return
      this.selectedDifficulty = difficulty
      this.difficultyConfig = config
      this.maxMistakes = config.mistakes
      try {
        try {
          const snap = await captureLevelSnapshot()
          this.levelBefore = snap.level
          this.xpBeforeTotal = snap.xpTotal
          this.beforePercent = snap.percent
        } catch {}
        this.sessionId = await startChallengeSession('connections', null, { difficulty: this.selectedDifficulty })
        this.overlayOpen = false
        this.setupBoard(true)
      } catch (e) { console.error('[Connections start]', e) }
    },
    async finishChallenge(result) {
      if (this.allowXp && this.xpEarned > 0) {
        await awardXpBatch({ gameCode: 'connections', totalXp: this.xpEarned, corrects: this.corrects, sessionId: this.sessionId }).catch(() => {})
      }
      try {
        await completeChallengeSession(this.sessionId, this.score, this.xpEarned, { result, corrects: this.corrects })
        const snap = await captureLevelSnapshot()
        this.levelAfter = snap.level
        this.xpAfterTotal = snap.xpTotal
        this.afterPercent = snap.percent
        this.xpToNextAfter = snap.xpToNext
        if ((this.levelAfter || 0) > (this.levelBefore || 0)) celebrateGameLevelUp(this.levelAfter, 500)
        await completeChallengeSession(this.sessionId, this.score, this.xpEarned, {
          xpView: { levelBefore: this.levelBefore, xpBeforeTotal: this.xpBeforeTotal, levelAfter: this.levelAfter, xpAfterTotal: this.xpAfterTotal, beforePercent: this.beforePercent, afterPercent: this.afterPercent, xpToNextAfter: this.xpToNextAfter, xpEarned: this.xpEarned }
        })
        this.lifetimeMaxStreak = Math.max(await fetchLifetimeMaxStreak('connections') || 0, 0)
        openSummary(this)
        import('../../services/game-modes').then(mod => mod.checkAndUnlockDailyWins('connections')).catch(() => {})
      } catch (e) { console.error('[Connections finish]', e) }
    },
  }
}
</script>

<template>
  <GameShell title="Conexiones" :backPath="backPath()">
    <GamePreviewModal
      :open="overlayOpen && mode === 'challenge' && !reviewMode"
      gameName="Conexiones"
      gameDescription="Agrupá 16 jugadores en 4 grupos por rasgo compartido"
      gameType="puzzle"
      :mechanic="gameMetadata.mechanic"
      :videoUrl="gameMetadata.videoUrl"
      :tips="gameMetadata.tips"
      @close="overlayOpen = false"
      @start="startChallenge"
    />
    <div class="w-full max-w-xl lg:max-w-4xl mx-auto self-start mt-3">

      <div v-if="loading" class="text-center text-slate-300 py-12">
        <div class="inline-block animate-spin rounded-full h-8 w-8 border-b-2 border-amber-300"></div>
        <p class="mt-3">Cargando jugadores...</p>
      </div>

      <div v-else ref="stage" class="relative space-y-3">
        <ScoreBug ref="bug" :timed="false" cardsMode :corrects="solvedGroups.length" :target="4" :mistakes="mistakes" :maxMistakes="maxMistakes" :xp="xpEarned" />

        <!-- Solved groups -->
        <TransitionGroup name="solved" tag="div" class="space-y-2">
          <div v-for="(sg, i) in solvedGroups" :key="'sg-' + i" :ref="el => { if (el) solvedRows[i] = el }"
               class="cx-band" :class="{ 'is-pending': sg.pending, 'is-in': !sg.pending }"
               :style="{ background: sg.color, color: sg.textColor }">
            <div class="cx-band-lbl">{{ sg.revealedLabel }}</div>
            <div class="cx-band-ps">
              <span v-for="(p, k) in sg.players" :key="p.id" class="cx-band-p" :style="{ animationDelay: (260 + k * 60) + 'ms' }">
                <img :src="p.image" :alt="p.name" @error="e => e.target.style.visibility = 'hidden'" />
                <span>{{ surname(p.name) }}</span>
              </span>
            </div>
            <span v-if="sg.stamp" class="cx-stamp" aria-hidden="true">¡Conexión!</span>
          </div>
        </TransitionGroup>

        <!-- 4x4 grid -->
        <div v-if="remainingPlayers.length" class="cx-board grid grid-cols-4 gap-1.5 lg:gap-2.5">
          <button v-for="p in remainingPlayers" :key="p.id" :ref="el => setTileRef(p.id, el)"
                  :class="[
                    'cx-tile group relative rounded-xl overflow-hidden border-2 transition-all duration-150',
                    isSelected(p) ? 'cx-tile-sel' : 'border-white/10 hover:border-white/25',
                    gameOver ? 'pointer-events-none opacity-60' : busy ? 'pointer-events-none' : 'cursor-pointer active:scale-95'
                  ]"
                  @click="toggleSelect(p)">
            <img :src="p.image" :alt="p.name"
                 class="w-full h-full object-cover object-top"
                 @error="e => e.target.src = ''" />
            <div class="absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/90 via-black/55 to-transparent px-1.5 pt-5 pb-1 pointer-events-none">
              <span class="cx-nm text-white text-[10px] font-semibold leading-tight truncate block text-center">{{ surname(p.name) }}</span>
            </div>
            <div v-if="isSelected(p)"
                 class="absolute top-1.5 right-1.5 w-5 h-5 rounded-full bg-amber-300 flex items-center justify-center">
              <svg class="w-3 h-3 text-amber-950" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="3">
                <path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7" />
              </svg>
            </div>
          </button>
        </div>

        <!-- Almost feedback toast: no tapa la grilla, va debajo -->
        <Transition name="almost-toast">
          <div v-if="almostGroup"
               class="text-center rounded-lg bg-amber-500/20 border border-amber-400/30 px-4 py-2">
            <span class="text-amber-300 text-sm font-medium">¡Casi! 3 de 4 pertenecen a: {{ almostGroup }}</span>
          </div>
        </Transition>

        <!-- Controls -->
        <div v-if="!gameOver" class="cx-controls">
          <div class="cx-btns">
            <button class="fv-cta fv-cta--ghost" :disabled="!selectedCount || busy" @click="clearSelection">Deseleccionar</button>
            <button class="fv-cta" :disabled="!canVerify" @click="verify">Enviar {{ selectedCount }}/4</button>
          </div>
        </div>

        <!-- Game over message -->
        <div v-if="gameOver && !showSummary" class="text-center py-4">
          <div v-if="won" class="text-emerald-300 text-lg font-bold">Encontraste los 4 grupos</div>
          <div v-else class="text-red-300 text-lg font-bold">Se acabaron los intentos</div>
          <div class="text-slate-400 text-sm mt-1">{{ corrects }}/4 grupos encontrados &middot; Puntaje: {{ score }}</div>
          <button v-if="mode !== 'challenge'" @click="setupBoard(false)"
                  class="mt-3 rounded-full bg-white/10 hover:bg-white/15 border border-white/15 px-5 py-2 text-sm text-slate-200 transition">
            Jugar de nuevo
          </button>
        </div>

        <!-- Summary Popup -->
        <GameSummaryPopup
          :show="showSummary"
          :corrects="corrects"
          :score="score"
          :maxStreak="0"
          :lifetimeMaxStreak="lifetimeMaxStreak"
          :levelBefore="levelBefore"
          :levelAfter="levelAfter"
          :xpBeforeTotal="xpBeforeTotal"
          :xpAfterTotal="xpAfterTotal"
          :beforePercent="beforePercent"
          :afterPercent="afterPercent"
          :progressShown="progressShown"
          :xpToNextAfter="xpToNextAfter"
          :xpEarned="xpEarned"
          :difficulty="selectedDifficulty"
          :winThreshold="4"
          :backPath="backPath()"
          @close="showSummary = false"
        />
      </div>
    </div>
  </GameShell>
</template>

<style scoped>
/* ── Moodboard 10: el grupo se funde en su franja ── */
.cx-lift { transform: translateY(-8px) scale(1.06) !important; box-shadow: 0 0 0 3px var(--play-400, #fcd34d), 0 16px 26px rgba(0,0,0,.5) !important; }
.cx-band { position: relative; border-radius: 16px; padding: 10px 14px; display: flex; flex-direction: column; justify-content: center; gap: 8px; min-height: 76px; transform-origin: center; }
.cx-band.is-pending { opacity: 0; }
.cx-band.is-in { animation: cx-band .45s cubic-bezier(.22, 1.2, .36, 1) both; }
@keyframes cx-band { 0% { opacity: 0; transform: scaleX(.3); } 60% { opacity: 1; transform: scaleX(1.04); } 100% { transform: scaleX(1); } }
.cx-band-lbl { min-height: 1.1em; font-family: var(--font-shout); font-style: italic; font-weight: 800; font-size: 19px; line-height: 1; text-transform: uppercase; letter-spacing: .02em; }
.cx-band-ps { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 6px; }
.cx-band-p { display: flex; align-items: center; gap: 5px; min-width: 0; font-size: 11px; font-weight: 700; animation: cx-pop .4s cubic-bezier(.22, 1.2, .36, 1) both; }
.cx-band-p img { width: 24px; height: 24px; border-radius: 50%; object-fit: cover; object-position: top; flex: none; background: #0c1230; box-shadow: 0 0 0 1.5px rgba(0,0,0,.2); }
.cx-band-p span { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
@media (min-width: 640px) { .cx-band-lbl { font-size: 22px; } .cx-band-p { font-size: 13px; } .cx-band-p img { width: 30px; height: 30px; } }
@keyframes cx-pop { from { opacity: 0; transform: translateY(8px) scale(.6); } to { opacity: 1; transform: none; } }
.cx-stamp { position: absolute; right: -6px; top: -14px; padding: 5px 10px; border-radius: 8px; background: #0b1024; border: 2px solid currentColor; color: #4ade80; font-family: var(--font-shout); font-style: italic; font-weight: 800; font-size: 18px; text-transform: uppercase; pointer-events: none; animation: cx-stamp 1.3s cubic-bezier(.22, 1.2, .36, 1) both; }
@keyframes cx-stamp { 0% { opacity: 0; transform: scale(2.4) rotate(-14deg); } 18% { opacity: 1; transform: scale(.9) rotate(-8deg); } 26%, 80% { opacity: 1; transform: scale(1) rotate(-8deg); } 100% { opacity: 0; transform: scale(1) rotate(-8deg); } }
.cx-controls { display: flex; flex-direction: column; gap: 12px; }
.cx-mistakes { display: flex; align-items: center; justify-content: center; gap: 8px; }
.cx-mistakes .k { font-size: 11px; font-weight: 800; letter-spacing: .12em; text-transform: uppercase; color: #8b93b8; }
.cx-mistakes i { width: 12px; height: 12px; border-radius: 50%; background: rgba(255,255,255,.18); transition: background .3s; }
.cx-mistakes i.on { background: #f87171; }
.cx-btns { display: flex; gap: 8px; }
.cx-btns .fv-cta--ghost { flex: 1; }
.cx-btns .fv-cta:not(.fv-cta--ghost) { flex: 1.6; }
@media (prefers-reduced-motion: reduce) { .cx-band.is-in, .cx-band-p, .cx-stamp { animation: none; } }

.shake {
  animation: shake 400ms ease-in-out;
}
@keyframes shake {
  0%, 100% { transform: translateX(0); }
  20% { transform: translateX(-6px); }
  40% { transform: translateX(6px); }
  60% { transform: translateX(-4px); }
  80% { transform: translateX(4px); }
}

.cx-tile { background: radial-gradient(75% 65% at 50% 30%, #2a3470, #0c1230); aspect-ratio: 1; }
/* Compu: fichas apaisadas que entran en el alto de la pantalla (14" incluida) */
@media (min-width: 1024px) {
  .cx-tile { aspect-ratio: auto; height: clamp(84px, calc((100vh - 330px) / 4), 150px); }
  .cx-nm { font-size: 13px; }
  .cx-band { min-height: 64px; }
}
.cx-tile { transition: transform 200ms cubic-bezier(.34,1.56,.64,1), box-shadow 200ms, border-color 150ms; }
.cx-tile-sel { border-color: var(--play-400, #fcd34d); transform: translateY(-4px) scale(1.04); box-shadow: 0 0 0 3px var(--play-400, #fcd34d), 0 10px 20px rgba(0,0,0,.5); z-index: 10; }

.solved-enter-active {
  transition: all 350ms ease;
}
.solved-enter-from {
  opacity: 0;
  transform: translateY(12px) scale(0.96);
}
.solved-leave-active {
  transition: all 200ms ease;
}
.solved-leave-to {
  opacity: 0;
  transform: scale(0.95);
}

.solved-row {
  transition: opacity 200ms ease;
}

.almost-toast-enter-active { transition: all 250ms ease-out; }
.almost-toast-leave-active { transition: all 200ms ease-in; }
.almost-toast-enter-from { opacity: 0; transform: translateY(8px); }
.almost-toast-leave-to { opacity: 0; transform: translateY(-4px); }
</style>
