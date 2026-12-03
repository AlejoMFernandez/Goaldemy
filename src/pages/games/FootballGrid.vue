<script>
import GameShell from '../../components/game/GameShell.vue'
import GamePreviewModal from '../../components/game/GamePreviewModal.vue'
import GameSummaryPopup from '../../components/game/GameSummaryPopup.vue'
import ScoreBug from '../../components/game/ScoreBug.vue'
import PlayerSearch from '../../components/game/PlayerSearch.vue'
import { getAllPlayersAsync } from '../../services/players'
import { isChallengeAvailable, startChallengeSession, completeChallengeSession } from '../../services/game-modes'
import { captureLevelSnapshot } from '../../services/xp'
import { awardXpBatch } from '../../services/game-xp'
import { getAuthUser } from '../../services/auth'
import { setPendingGuestClaim } from '../../services/guest-play'
import { celebrateCorrect, celebrateGameWin, announceGameLoss, celebrateGameLevelUp, openSummary } from '../../services/game-celebrations'
import { playCorrectSound, playIncorrectSound } from '../../services/sounds'
import { createDailyRng } from '../../services/seeded-random'
import { getGameMetadata } from '../../services/games'
import { countryCodeFromName, countryNameEs } from '../../services/countries'
import * as fx from '../../services/game-fx'

function surname(name) {
  const w = (name || '').trim().split(' ')
  if (w.length < 2) return name || ''
  if (/^(júnior|junior|jr\.?)$/i.test(w[w.length - 1])) return w[0]
  return w.slice(1).join(' ')
}

function generateGrid(allPlayers, rng) {
  const teamCounts = {}
  allPlayers.forEach(p => { if (p.teamName) teamCounts[p.teamName] = (teamCounts[p.teamName] || 0) + 1 })
  const validTeams = Object.keys(teamCounts).filter(t => teamCounts[t] >= 5)
  const shuffledTeams = validTeams.sort(() => rng() - 0.5)
  const rowTeams = shuffledTeams.slice(0, 3)
  if (rowTeams.length < 3) return null

  const colCountries = []
  const usedCountries = new Set()
  for (let attempts = 0; attempts < 50 && colCountries.length < 3; attempts++) {
    const countries = {}
    allPlayers.forEach(p => {
      if (rowTeams.includes(p.teamName) && p.cname && !usedCountries.has(p.cname)) {
        countries[p.cname] = (countries[p.cname] || 0) + 1
      }
    })
    const viable = Object.entries(countries)
      .filter(([country]) => {
        const teamsWithCountry = rowTeams.filter(team =>
          allPlayers.some(p => p.teamName === team && p.cname === country)
        )
        return teamsWithCountry.length >= 2
      })
      .sort(() => rng() - 0.5)
    if (viable.length) {
      const [country] = viable[0]
      colCountries.push(country)
      usedCountries.add(country)
    }
  }
  if (colCountries.length < 3) return null

  const rows = rowTeams.map(team => ({ type: 'team', value: team, label: team }))
  const cols = colCountries.map(country => {
    const sample = allPlayers.find(p => p.cname === country)
    return { type: 'country', value: country, label: countryNameEs(country), ccode: sample?.ccode || '' }
  })

  for (let r = 0; r < 3; r++) {
    for (let c = 0; c < 3; c++) {
      const valid = allPlayers.some(p => p.teamName === rows[r].value && p.cname === cols[c].value)
      if (!valid) return null
    }
  }
  return { rows, cols }
}

function validatePlayer(player, rowConstraint, colConstraint) {
  const matchRow = rowConstraint.type === 'team' ? player.teamName === rowConstraint.value
    : rowConstraint.type === 'country' ? player.cname === rowConstraint.value
    : false
  const matchCol = colConstraint.type === 'team' ? player.teamName === colConstraint.value
    : colConstraint.type === 'country' ? player.cname === colConstraint.value
    : false
  return matchRow && matchCol
}

export default {
  name: 'FootballGrid',
  components: { GameShell, GamePreviewModal, GameSummaryPopup, ScoreBug, PlayerSearch },
  data() {
    return {
      gridIntro: true,
      loading: true,
      allPlayers: [],
      gridConfig: null,
      cells: Array.from({ length: 3 }, () => Array.from({ length: 3 }, () => ({ player: null, guessesLeft: 3, failed: false, inLine: false }))),
      usedPlayerIds: new Set(),
      activeCell: null,
      stampKey: null, // "r-c" de la celda recién llenada (para que sólo ella gire)
      toastMsg: '',
      cellRefs: {},
      // mode
      mode: 'normal',
      reviewMode: false,
      overlayOpen: false,
      sessionId: null,
      availability: { available: true, reason: null },
      showSummary: false,
      // scoring
      score: 0,
      corrects: 0,
      xpEarned: 0,
      allowXp: true,
      // XP progress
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
  computed: {
    gameMetadata() { return getGameMetadata('football-grid') },
    isGuest() { return !getAuthUser()?.id },
    gameFinished() {
      if (!this.gridConfig) return false
      return this.cells.every(row => row.every(c => c.player || c.failed))
    },
    guessesPerCell() { return this.difficultyConfig?.guessesPerCell || 3 },
  },
  watch: {
    gameFinished(fin) {
      if (fin && this.mode === 'challenge') this.endChallenge()
    }
  },
  async mounted() {
    const mode = (this.$route.query.mode || '').toString().toLowerCase()
    if (mode === 'free') this.mode = 'free'
    else if (mode === 'challenge') this.mode = 'challenge'
    else if (mode === 'review') { this.mode = 'challenge'; this.reviewMode = true }
    else this.mode = 'normal'
    if (this.mode === 'free') this.allowXp = false

    this.allPlayers = await getAllPlayersAsync()

    if (this.reviewMode) {
      import('../../services/game-modes').then(async (mod) => {
        const last = await mod.fetchTodayLastSession('football-grid')
        if (last) {
          const m = last.metadata || {}
          this.corrects = m.corrects || 0
          this.score = m.score || 0
          this.xpEarned = m.xpEarned || 0
          this.showSummary = true
        }
      }).catch(() => {})
      this.loading = false
    } else if (this.mode === 'challenge') {
      this.overlayOpen = true
      this.checkAvailability()
      this.loading = false
    } else {
      this.initGrid()
    }
  },
  methods: {
    surname,
    setCellRef(r, c, el) { if (el) this.cellRefs[`${r}-${c}`] = el },
    showToast(msg) {
      this.toastMsg = msg
      clearTimeout(this._toastT)
      this._toastT = setTimeout(() => { this.toastMsg = '' }, 1700)
    },
    initGrid() {
      const rng = createDailyRng('football-grid')
      let grid = null
      for (let i = 0; i < 80; i++) {
        grid = generateGrid(this.allPlayers, rng)
        if (grid) break
      }
      if (!grid) {
        this.loading = false
        return
      }
      this.gridConfig = grid
      // Entrada en diagonal sólo al aparecer: después, cambiar de estado una celda
      // reiniciaba la animación y la celda desaparecía unos segundos.
      this.gridIntro = true
      clearTimeout(this._introT)
      this._introT = setTimeout(() => { this.gridIntro = false }, 1600)
      this.cells = Array.from({ length: 3 }, () =>
        Array.from({ length: 3 }, () => ({ player: null, guessesLeft: this.guessesPerCell, failed: false, inLine: false }))
      )
      this.usedPlayerIds = new Set()
      this.corrects = 0
      this.score = 0
      this.xpEarned = 0
      this.loading = false
    },
    backPath() { if (this.isGuest) return '/'; return this.mode === 'free' ? '/play/free' : '/play/points' },
    openCell(r, c) {
      const cell = this.cells[r][c]
      if (cell.player || cell.failed || this.gameFinished) return
      this.activeCell = { row: r, col: c }
      this.$nextTick(() => this.$refs.search?.focus?.())
    },
    closeSheet() { this.activeCell = null },
    submitPlayer(player) {
      if (!this.activeCell || !player) return
      const { row, col } = this.activeCell
      const cell = this.cells[row][col]
      if (cell.player || cell.failed) return

      if (this.usedPlayerIds.has(player.id)) {
        this.showToast('Ya lo usaste en otra celda')
        this.$refs.search?.shake()
        return
      }

      const rowConstraint = this.gridConfig.rows[row]
      const colConstraint = this.gridConfig.cols[col]
      const valid = validatePlayer(player, rowConstraint, colConstraint)

      if (valid) {
        cell.player = player
        this.usedPlayerIds.add(player.id)
        this.corrects++
        const key = `${row}-${col}`
        this.stampKey = key
        setTimeout(() => { if (this.stampKey === key) this.stampKey = null }, 520)
        const cfg = this.difficultyConfig || { xpPerCell: 20 }
        const gained = cfg.xpPerCell || 20
        if (this.allowXp) this.xpEarned += gained
        this.score += 30
        playCorrectSound()
        celebrateCorrect()
        this.closeSheet()
        this.$nextTick(() => {
          const el = this.cellRefs[key]
          const bug = this.$refs.bug
          if (el) {
            const c = fx.center(el)
            fx.sparks(c.x, c.y, 14, ['#4ade80', '#fff'], 50)
            if (this.allowXp && gained > 0 && bug) {
              fx.flyTo({ from: el, to: bug.xpEl(), html: `+${gained} XP`, className: 'gfx-xp', duration: 500 })
                .then(() => bug.bumpXp())
            }
          }
          this.markLines()
        })
      } else {
        this.$refs.search?.shake()
        playIncorrectSound()
        cell.guessesLeft--
        this.showToast(`${surname(player.name)}: ${player.teamName} · ${countryNameEs(player.cname)}`)
        if (cell.guessesLeft <= 0) {
          cell.failed = true
          this.closeSheet()
        }
      }
    },
    // Tateti: fila o columna completa (las 3 celdas con jugador) se ilumina dorado.
    markLines() {
      for (let r = 0; r < 3; r++) {
        if (this.cells[r].every(c => c.player)) this.cells[r].forEach(c => { c.inLine = true })
      }
      for (let c = 0; c < 3; c++) {
        if (this.cells.every(row => row[c].player)) this.cells.forEach(row => { row[c].inLine = true })
      }
    },
    async endChallenge() {
      const allCorrect = this.corrects === 9
      if (allCorrect) {
        const cfg = this.difficultyConfig || { xpCompletion: 75 }
        if (this.allowXp) this.xpEarned += cfg.xpCompletion || 75
        setTimeout(() => celebrateGameWin(), 100)
      } else {
        setTimeout(() => announceGameLoss(), 100)
      }

      if (this.isGuest) {
        if (this.xpEarned > 0) {
          setPendingGuestClaim({ game: 'football-grid', corrects: this.corrects, total: 9, maxStreak: 0 })
        }
      } else if (this.allowXp && this.xpEarned > 0) {
        await awardXpBatch({ gameCode: 'football-grid', totalXp: this.xpEarned, corrects: this.corrects, sessionId: this.sessionId }).catch(() => {})
      }
      try {
        const result = allCorrect ? 'win' : 'loss'
        await completeChallengeSession(this.sessionId, this.score, this.xpEarned, {
          result, corrects: this.corrects, mode: 'challenge',
        })
      } catch (e) { console.error('[FootballGrid complete]', e) }

      try {
        const snap = await captureLevelSnapshot()
        this.levelAfter = snap.level
        this.xpAfterTotal = snap.xpTotal
        this.afterPercent = snap.percent
        this.xpToNextAfter = snap.xpToNext
        if (snap.level && this.levelBefore && snap.level > this.levelBefore) {
          setTimeout(() => celebrateGameLevelUp(snap.level), 500)
        }
      } catch {}

      openSummary(this)

      try { const mod = await import('../../services/game-modes'); await mod.checkAndUnlockDailyWins('football-grid') } catch {}
    },
    async checkAvailability() { this.availability = await isChallengeAvailable('football-grid') },
    async startChallenge({ difficulty, config }) {
      if (!this.availability.available) return
      this.selectedDifficulty = difficulty
      this.difficultyConfig = config
      try {
        const snap = await captureLevelSnapshot()
        this.levelBefore = snap.level
        this.xpBeforeTotal = snap.xpTotal
        this.beforePercent = snap.percent
      } catch {}
      try {
        this.sessionId = await startChallengeSession('football-grid', null, { difficulty: this.selectedDifficulty })
        this.overlayOpen = false
        this.initGrid()
      } catch (e) { console.error('[FootballGrid start]', e) }
    },
    flagSrc(constraint) {
      if (constraint.type !== 'country') return ''
      const iso = countryCodeFromName(constraint.value)
      return iso ? `https://flagcdn.com/w80/${iso}.png` : ''
    },
    teamLogoForRow(ri) {
      const team = this.gridConfig?.rows[ri]
      if (!team || team.type !== 'team') return ''
      const p = this.allPlayers.find(pl => pl.teamName === team.value && pl.teamLogo)
      return p?.teamLogo || ''
    },
  }
}
</script>

<template>
  <GameShell title="La Grilla" :backPath="backPath()">
    <div v-if="loading" class="text-center text-slate-300 py-12">
      <div class="inline-block animate-spin rounded-full h-8 w-8 border-b-2 border-amber-300"></div>
      <p class="mt-3">Cargando grilla...</p>
    </div>

    <div v-else-if="!gridConfig" class="text-center text-slate-400 py-12">
      <p>No se pudo generar la grilla hoy. Intentalo de nuevo.</p>
      <button @click="initGrid" class="mt-3 rounded-full bg-white/10 border border-white/15 px-4 py-2 text-sm text-slate-200 hover:bg-white/15 transition">Reintentar</button>
    </div>

    <div v-else class="grid-wrap relative w-full max-w-xl lg:max-w-5xl mx-auto self-start mt-3">
      <ScoreBug ref="bug" class="grid-bug" :timed="false" :corrects="corrects" :target="9" :xp="xpEarned" />

      <!-- GRID TABLE -->
      <div class="grid-table select-none">
        <div class="grid-corner"></div>
        <div v-for="(col, ci) in gridConfig.cols" :key="'ch-'+ci" class="grid-col-header" :class="{ 'grid-deal': gridIntro }" :style="{ animationDelay: (ci * 80) + 'ms' }">
          <img v-if="flagSrc(col)" :src="flagSrc(col)" alt="" class="grid-flag" />
          <span class="grid-label">{{ col.label }}</span>
        </div>

        <template v-for="(row, ri) in gridConfig.rows" :key="'r-'+ri">
          <div class="grid-row-header" :class="{ 'grid-deal': gridIntro }" :style="{ animationDelay: (120 + ri * 80) + 'ms' }">
            <img v-if="teamLogoForRow(ri)" :src="teamLogoForRow(ri)" alt="" class="grid-logo" />
            <span class="grid-label">{{ row.label }}</span>
          </div>
          <div v-for="(col, ci) in gridConfig.cols" :key="'c-'+ri+'-'+ci" :ref="el => setCellRef(ri, ci, el)"
               :class="[
                 'grid-cell', gridIntro ? 'grid-deal' : '',
                 cells[ri][ci].player ? 'is-ok' : cells[ri][ci].failed ? 'is-bad' : (activeCell && activeCell.row === ri && activeCell.col === ci) ? 'is-active' : 'is-empty',
                 cells[ri][ci].inLine ? 'grid-cell-line' : '',
                 stampKey === `${ri}-${ci}` ? 'grid-cell-stamp' : '',
               ]"
               :style="{ animationDelay: (240 + (ri + ci) * 70) + 'ms' }"
               role="button" tabindex="0" :aria-label="`${row.label} y ${col.label}`"
               @click="openCell(ri, ci)" @keydown.enter.prevent="openCell(ri, ci)">
            <template v-if="cells[ri][ci].player">
              <span class="grid-ok" aria-hidden="true">✓</span>
              <img :src="cells[ri][ci].player.image" :alt="cells[ri][ci].player.name"
                   class="grid-player-img" @error="e => e.target.style.display='none'" />
              <span class="grid-player-name">{{ surname(cells[ri][ci].player.name) }}</span>
            </template>
            <template v-else-if="cells[ri][ci].failed">
              <span class="grid-x" aria-hidden="true">✕</span>
            </template>
            <template v-else>
              <div class="flex flex-col items-center gap-1.5">
                <span class="grid-plus" aria-hidden="true">+</span>
                <div class="flex items-center gap-1">
                  <i v-for="d in guessesPerCell" :key="d" class="grid-dot" :class="{ off: d > cells[ri][ci].guessesLeft }"></i>
                </div>
              </div>
            </template>
          </div>
        </template>
      </div>

      <!-- Sheet (consigna + buscador), sube desde abajo sin tapar la grilla entera -->
      <div class="grid-sheet" :class="{ on: activeCell }">
        <i class="grid-sheet-handle" aria-hidden="true"></i>
        <button v-if="activeCell" class="grid-sheet-close" aria-label="Cerrar" @click="closeSheet">✕</button>
        <p v-if="!activeCell" class="grid-sheet-empty">Tocá una celda para completarla</p>
        <div v-if="activeCell" class="grid-sheet-q">
          <img v-if="teamLogoForRow(activeCell.row)" :src="teamLogoForRow(activeCell.row)" alt="" class="w-7 h-7 object-contain" />
          <span>{{ gridConfig.rows[activeCell.row].label }}</span>
          <span class="text-slate-500">×</span>
          <img v-if="flagSrc(gridConfig.cols[activeCell.col])" :src="flagSrc(gridConfig.cols[activeCell.col])" alt="" class="w-7 h-5 object-cover rounded-sm" />
          <span>{{ gridConfig.cols[activeCell.col].label }}</span>
        </div>
        <PlayerSearch v-if="activeCell" ref="search" drop-up :show-team="false" placeholder="¿Quién va acá? Escribí un jugador…" @pick="submitPlayer" />
      </div>
      <Transition name="fade"><div v-if="activeCell" class="grid-scrim" @click="closeSheet"></div></Transition>

      <!-- Toast -->
      <Transition name="fade">
        <div v-if="toastMsg" class="grid-toast">{{ toastMsg }}</div>
      </Transition>

      <!-- FINISHED BANNER (free/normal mode) -->
      <div v-if="gameFinished && mode !== 'challenge'" class="mt-4 text-center space-y-2">
        <p class="text-lg" :class="corrects === 9 ? 'text-emerald-300' : 'text-slate-300'">
          {{ corrects === 9 ? 'Completaste la grilla!' : `Lograste ${corrects}/9 celdas` }}
        </p>
        <p class="text-sm text-slate-400">Puntaje: {{ score }}</p>
      </div>
    </div>

    <GamePreviewModal
      :open="overlayOpen && mode === 'challenge' && !reviewMode"
      gameName="La Grilla"
      gameDescription="Completá la grilla 3x3 con jugadores que cumplan ambas condiciones"
      gameType="grid"
      :mechanic="gameMetadata.mechanic"
      :videoUrl="gameMetadata.videoUrl"
      :tips="gameMetadata.tips"
      @close="overlayOpen = false"
      @start="startChallenge"
    />

    <GameSummaryPopup
      :show="showSummary"
      :corrects="corrects"
      :score="score"
      :maxStreak="0"
      :lifetimeMaxStreak="0"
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
      :winThreshold="9"
      :guest="isGuest"
      :resultLine="isGuest ? (corrects === 9 ? 'Completé la grilla ✅' : `Completé ${corrects}/9 celdas`) : ''"
      :backPath="backPath()"
      @close="showSummary = false"
    />
  </GameShell>
</template>

<style scoped>
.grid-table {
  display: grid;
  grid-template-columns: 68px repeat(3, minmax(0, 1fr));
  gap: 6px;
  width: 100%;
}
@media (min-width: 640px) {
  .grid-table { grid-template-columns: 92px repeat(3, minmax(0, 1fr)); gap: 8px; }
}
/* Compu: la grilla entra en el alto de la pantalla (antes en una 14" había que scrollear) */
@media (min-width: 1024px) {
  .grid-table { width: min(100%, 640px, calc(100vh - 175px)); }
}
.grid-col-header, .grid-row-header {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  padding: 4px 2px;
  min-width: 0;
}
.grid-label { font-size: 10px; line-height: 1.15; color: rgb(203, 213, 225); text-align: center; margin-top: 4px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; max-width: 100%; }
@media (min-width: 640px) { .grid-label { font-size: 12px; } }
.grid-flag {
  width: 52px; height: 34px; object-fit: cover; border-radius: 4px;
  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.35); outline: 1px solid rgba(255, 255, 255, 0.12);
}
.grid-logo { width: 46px; height: 46px; object-fit: contain; filter: drop-shadow(0 2px 6px rgba(0, 0, 0, 0.4)); }
@media (min-width: 640px) {
  .grid-flag { width: 64px; height: 42px; }
  .grid-logo { width: 58px; height: 58px; }
}
/* Moodboard 10: entrada en diagonal y celdas con estado claro */
.grid-wrap { display: flex; flex-direction: column; gap: 12px; }
@media (min-width: 1024px) {
  .grid-wrap { display: grid; grid-template-columns: minmax(0, 640px) minmax(0, 1fr); gap: 16px 32px; align-items: start; }
  .grid-wrap > .grid-bug { grid-column: 1 / -1; }
}
.grid-deal { animation: grid-deal .5s cubic-bezier(.22, 1.2, .36, 1) both; }
@keyframes grid-deal { from { opacity: 0; transform: translateY(14px) scale(.9) rotate(-2deg); } to { opacity: 1; transform: none; } }
.grid-col-header, .grid-row-header { border-radius: 12px; background: rgba(255, 255, 255, .04); }
.grid-cell {
  position: relative; aspect-ratio: 1; display: flex; flex-direction: column; align-items: center; justify-content: center; min-height: 0; padding: 3px;
  perspective: 500px; border-radius: 14px; overflow: hidden; border: 1.5px solid rgba(255, 255, 255, .10); background: rgba(255, 255, 255, .03); cursor: pointer; outline: none;
  transition: border-color .2s, background .2s;
}
.grid-cell.is-empty:hover, .grid-cell:focus-visible { border-color: rgba(252, 211, 77, .5); }
.grid-cell.is-active { border-color: #fcd34d; background: rgba(252, 211, 77, .14); animation: grid-pulse 1.6s ease infinite; }
@keyframes grid-pulse { 0%, 100% { box-shadow: 0 0 0 0 rgba(252, 211, 77, .55); } 50% { box-shadow: 0 0 0 8px rgba(252, 211, 77, 0); } }
.grid-cell.is-ok { border-color: rgba(74, 222, 128, .55); background: rgba(74, 222, 128, .14); cursor: default; }
.grid-cell.is-bad { border-color: rgba(248, 113, 113, .4); background: rgba(248, 113, 113, .08); cursor: default; }
.grid-plus { font-size: 30px; font-weight: 300; line-height: 1; color: rgba(255, 255, 255, .28); }
.grid-x { font-size: 30px; font-weight: 900; color: rgba(248, 113, 113, .8); }
.grid-ok { position: absolute; top: 5px; right: 5px; z-index: 1; width: 18px; height: 18px; border-radius: 50%; display: grid; place-items: center; background: #4ade80; color: #052e16; font-size: 11px; font-weight: 900; }
.grid-cell-line { box-shadow: 0 0 0 3px var(--play-400, #fcd34d), 0 0 18px rgba(252, 211, 77, 0.5); }
.grid-cell-stamp { animation: grid-stampin 0.5s cubic-bezier(.34,1.56,.64,1); }
@keyframes grid-stampin { from { transform: rotateY(90deg) scale(.8); } to { transform: none; } }
.grid-player-img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; object-position: top; }
.grid-player-name { position: absolute; left: 0; right: 0; bottom: 0; font-family: var(--font-title, inherit); font-size: 12px; font-weight: 700; color: #fff; text-align: center; background: linear-gradient(transparent, rgba(0,0,0,.85)); padding: 14px 3px 5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
@media (min-width: 640px) { .grid-player-name { font-size: 15px; } .grid-plus, .grid-x { font-size: 38px; } }
.grid-dot { width: 6px; height: 6px; border-radius: 50%; background: var(--play-400, #fcd34d); display: block; }
.grid-dot.off { background: rgba(255, 255, 255, 0.2); }

/* Buscador: en el celular, hoja fija abajo (al alcance del pulgar); en escritorio, panel al costado */
.grid-scrim { position: fixed; inset: 0; z-index: 39; background: rgba(0,0,0,.35); }
.grid-sheet {
  position: fixed; left: 0; right: 0; bottom: 0; z-index: 40;
  background: #10173a; border-top: 1px solid rgba(252, 211, 77, .35); border-radius: 24px 24px 0 0;
  box-shadow: 0 -20px 40px rgba(0, 0, 0, .5);
  padding: 10px 16px calc(16px + env(safe-area-inset-bottom));
  transform: translateY(110%); transition: transform .35s cubic-bezier(.16, 1, .3, 1);
}
.grid-sheet.on { transform: none; }
.grid-sheet-handle { display: block; width: 40px; height: 4px; margin: 0 auto 10px; border-radius: 2px; background: rgba(255, 255, 255, .25); }
.grid-sheet-empty { display: none; }
@media (min-width: 1024px) {
  .grid-sheet { position: sticky; top: 16px; left: auto; right: auto; bottom: auto; z-index: 1; transform: none; border: 1px solid rgba(252, 211, 77, .3); border-radius: 20px; padding: 22px; box-shadow: none; }
  .grid-sheet-handle { display: none; }
  .grid-sheet-empty { display: block; margin: 0; font-size: 15px; color: #94a3b8; }
  .grid-scrim { display: none; }
}
.grid-sheet-close { position: absolute; right: 6px; top: 4px; width: 44px; height: 44px; display: grid; place-items: center; background: none; border: 0; color: rgb(148,163,184); font-size: 16px; cursor: pointer; line-height: 1; }
.grid-sheet-q { display: flex; gap: 8px; align-items: center; font-family: var(--font-title, inherit); font-weight: 700; font-size: 16px; color: #eef1ff; margin-bottom: 10px; padding-right: 40px; }
@media (prefers-reduced-motion: reduce) { .grid-deal, .grid-cell.is-active, .grid-cell-stamp { animation: none; } .grid-sheet { transition: none; } }

.grid-toast {
  position: sticky;
  bottom: 8px;
  z-index: 5;
  margin: 0 auto;
  width: fit-content;
  font-weight: 700;
  font-size: 13px;
  padding: 6px 14px;
  border-radius: 999px;
  background: #7f1d1d;
  color: #fff;
  box-shadow: 0 8px 20px rgba(0,0,0,.5);
  text-align: center;
}

.fade-enter-active, .fade-leave-active { transition: opacity 150ms ease; }
.fade-enter-from, .fade-leave-to { opacity: 0; }
</style>
