<script>
import GameShell from '../../components/game/GameShell.vue'
import { getAllPlayers, getAllPlayersAsync, sampleDistinct } from '../../services/players'
import { playerFlagUrl, countryNameEs } from '../../services/countries'
import { captureLevelSnapshot } from '../../services/xp'
import { awardXpBatch } from '../../services/game-xp'
import { createDailyRng } from '../../services/seeded-random'
import { isChallengeAvailable, startChallengeSession, completeChallengeSession } from '../../services/game-modes'
import { celebrateGameWin, announceGameLoss, celebrateGameLevelUp, openSummary } from '../../services/game-celebrations'
import { getGameMetadata } from '../../services/games'
import { GAME_SCORING } from '../../services/scoring'
import { colorsForTeam } from '../../services/team-colors'
import GamePreviewModal from '../../components/game/GamePreviewModal.vue'
import GameSummaryPopup from '../../components/game/GameSummaryPopup.vue'
import ScoreBug from '../../components/game/ScoreBug.vue'
import * as fx from '../../services/game-fx'
import { soundManager } from '../../services/sounds'
import PlayerSearch from '../../components/game/PlayerSearch.vue'

const CONTINENTS = {
  south_america: ['Argentina','Brazil','Uruguay','Colombia','Chile','Paraguay','Ecuador','Peru','Venezuela','Bolivia'],
  europe: ['Spain','France','Germany','England','Italy','Portugal','Netherlands','Belgium','Croatia','Serbia','Poland','Austria','Switzerland','Denmark','Norway','Sweden','Scotland','Wales','Ireland','Turkey','Greece','Czech Republic','Ukraine','Romania','Hungary','Slovenia','Slovakia','North Macedonia','Albania','Bosnia and Herzegovina','Montenegro','Finland','Iceland'],
  africa: ['Nigeria','Senegal','Cameroon','Ghana','Ivory Coast','Morocco','Algeria','Tunisia','Egypt','Mali','Guinea','DR Congo','Burkina Faso','South Africa','Zambia','Zimbabwe','Mozambique','Gabon','Equatorial Guinea','Cape Verde','Comoros','Gambia','Sierra Leone','Togo','Benin','Central African Republic','Congo'],
  asia: ['Japan','South Korea','Iran','Saudi Arabia','Australia','China','Iraq','Qatar','Uzbekistan','Thailand'],
  north_america: ['Mexico','United States','Canada','Jamaica','Honduras','Costa Rica','Panama','El Salvador','Trinidad and Tobago','Haiti','Curaçao'],
}

function getContinent(countryName) {
  for (const [cont, countries] of Object.entries(CONTINENTS)) {
    if (countries.includes(countryName)) return cont
  }
  return 'other'
}

const POS_LABELS = { 0: 'ARQ', 1: 'DEF', 2: 'MED', 3: 'DEL' } // ARQ como en el resto de la app

const LEAGUE_LOGOS = { 47: 'https://images.fotmob.com/image_resources/logo/leaguelogo/47.png', 87: 'https://images.fotmob.com/image_resources/logo/leaguelogo/87.png', 55: 'https://images.fotmob.com/image_resources/logo/leaguelogo/55.png', 54: 'https://images.fotmob.com/image_resources/logo/leaguelogo/54.png', 53: 'https://images.fotmob.com/image_resources/logo/leaguelogo/53.png' }
function leagueLogoForId(id) { return LEAGUE_LOGOS[id] || null }
// Respaldo si el logo no carga (o la liga no tiene logo): la sigla, así la columna nunca queda vacía
const LEAGUE_SHORT = { 47: 'ING', 87: 'ESP', 55: 'ITA', 54: 'ALE', 53: 'FRA' }
function leagueShortForId(id) { return LEAGUE_SHORT[id] || 'OTRA' }

function evaluateGuess(g, t) {
  return {
    player: g,
    teamResult: g.teamName === t.teamName ? 'green' : 'gray',
    teamLogo: g.teamLogo,
    leagueResult: g.leagueId === t.leagueId ? 'green' : 'gray',
    leagueLogo: leagueLogoForId(g.leagueId),
    leagueShort: leagueShortForId(g.leagueId),
    countryResult: g.cname === t.cname ? 'green' : getContinent(g.cname) === getContinent(t.cname) ? 'yellow' : 'gray',
    posResult: g.positionId === t.positionId ? 'green' : 'gray',
    posLabel: POS_LABELS[g.positionId] || 'MED',
    ageResult: g.age === t.age ? 'green' : Math.abs(g.age - t.age) <= 2 ? 'yellow' : 'gray',
    ageArrow: g.age === t.age ? '' : g.age < t.age ? '▲' : '▼',
    heightResult: g.height === t.height ? 'green' : Math.abs((g.height || 0) - (t.height || 0)) <= 3 ? 'yellow' : 'gray',
    heightArrow: g.height === t.height ? '' : (g.height || 0) < (t.height || 0) ? '▲' : '▼',
    dorsalResult: g.shirtNumber === t.shirtNumber ? 'green' : Math.abs((g.shirtNumber || 0) - (t.shirtNumber || 0)) <= 3 ? 'yellow' : 'gray',
    dorsalArrow: g.shirtNumber === t.shirtNumber ? '' : (g.shirtNumber || 0) < (t.shirtNumber || 0) ? '▲' : '▼',
  }
}

// Lo que tarda en darse vuelta una fila entera (7 casillas × 130 ms + 500 ms de giro)
const ROW_REVEAL_MS = 1350

export default {
  name: 'FootballWordle',
  components: { GameShell, GamePreviewModal, GameSummaryPopup, ScoreBug, PlayerSearch },
  data() {
    return {
      loading: true,
      allPlayers: [],
      allPlayersFull: [],
      target: null,
      guesses: [],
      won: false,
      // La ficha del misterioso se revela recién cuando terminan de darse vuelta las casillas
      revealDone: true,
      lastRowDone: true,   // la última fila ya terminó de darse vuelta (recién ahí destapa pistas)
      winStamp: false,
      gameOver: false,
      maxGuesses: 6,
      // mode & session
      mode: 'normal',
      reviewMode: false,
      overlayOpen: false,
      sessionId: null,
      availability: { available: true, reason: null },
      rng: null,
      // difficulty
      selectedDifficulty: 'normal',
      difficultyConfig: null,
      // XP & summary
      xpEarned: 0,
      score: 0,
      showSummary: false,
      levelBefore: null,
      levelAfter: null,
      xpBeforeTotal: 0,
      xpAfterTotal: 0,
      beforePercent: 0,
      afterPercent: 0,
      progressShown: 0,
      xpToNextAfter: null,
      lifetimeMaxStreak: 0,
    }
  },
  computed: {
    ended() { return this.gameOver && this.revealDone },
    gameMetadata() { return getGameMetadata('football-wordle') },
    guessedIds() {
      const s = new Set()
      for (const g of this.guesses) s.add(g.player.id)
      return s
    },
    remainingGuesses() { return this.maxGuesses - this.guesses.length },
    // Historial con el intento más nuevo arriba (aparece bajo el buscador, animado).
    guessesReversed() { return this.guesses.slice().reverse() },
    // Atributos "revelados": si algún intento acertó (verde) equipo/liga/país/posición/dorsal,
    // se muestra en la ficha del misterioso.
    revealed() {
      const r = { team: false, league: false, country: false, position: false, dorsal: false }
      const done = this.lastRowDone ? this.guesses : this.guesses.slice(0, -1)
      for (const g of done) {
        if (g.teamResult === 'green') r.team = true
        if (g.leagueResult === 'green') r.league = true
        if (g.countryResult === 'green') r.country = true
        if (g.posResult === 'green') r.position = true
        if (g.dorsalResult === 'green') r.dorsal = true
      }
      return r
    },
    targetLeagueLogo() { return this.target ? leagueLogoForId(this.target.leagueId) : null },
    targetPosLabel() { return this.target ? (POS_LABELS[this.target.positionId] || 'MED') : '' },
    shirtColors() {
      const dim = { primary: 'hsl(220 14% 30%)', secondary: 'hsl(220 14% 45%)' }
      if (!this.target) return dim
      return (this.revealed.team || this.ended) ? colorsForTeam(this.target.teamId) : dim
    },
  },
  async mounted() {
    const mode = (this.$route.query.mode || '').toString().toLowerCase()
    if (mode === 'free') this.mode = 'free'
    else if (mode === 'challenge') this.mode = 'challenge'
    else if (mode === 'review') { this.mode = 'challenge'; this.reviewMode = true }
    else this.mode = 'normal'

    this.allPlayers = await getAllPlayersAsync()
    this.allPlayersFull = getAllPlayers()
    this.loading = false

    if (this.reviewMode) {
      import('../../services/game-modes').then(async (mod) => {
        const last = await mod.fetchTodayLastSession('football-wordle')
        if (last) {
          const m = last.metadata || {}
          this.showSummary = true
          const v = m.xpView || {}
          if (v && v.levelAfter != null) {
            this.levelBefore = v.levelBefore ?? null
            this.xpBeforeTotal = v.xpBeforeTotal ?? 0
            this.levelAfter = v.levelAfter ?? null
            this.xpAfterTotal = v.xpAfterTotal ?? 0
            this.beforePercent = v.beforePercent ?? 0
            this.afterPercent = v.afterPercent ?? 0
            this.xpToNextAfter = v.xpToNextAfter ?? null
            this.progressShown = this.afterPercent
          }
          // El XP vive en la foto xpView (antes leía m.xpEarned, que no existe → 0)
          this.xpEarned = Number(v.xpEarned ?? m.xpEarned ?? last.xp_earned ?? 0)
          this.won = !!m.won
          this.score = Number(last.score_final || 0)
          try { this.lifetimeMaxStreak = await mod.fetchLifetimeMaxStreak('football-wordle') || 0 } catch {}
          try {
            const p = this.allPlayersFull.find(pl => pl.id === m.targetId)
            if (p) { this.target = p; this.gameOver = true }
          } catch {}
        }
      }).catch(() => {})
    } else if (this.mode === 'challenge') {
      this.overlayOpen = true
      this.checkAvailability()
    } else {
      this.rng = createDailyRng('football-wordle')
      this.pickTarget()
    }
  },
  methods: {
    playerFlagUrl,
    countryNameEs,
    backPath() { return this.mode === 'free' ? '/play/free' : '/play/points' },
    pickTarget() {
      const [t] = sampleDistinct(this.allPlayers, 1, new Set(), this.rng)
      this.target = t
    },
    cellColor(result) {
      // Moodboard 10: verde = igual, dorado = cerca, oscuro = no
      if (result === 'green') return 'is-g'
      if (result === 'yellow') return 'is-y'
      return 'is-n'
    },
    submitPlayer(player) {
      if (this.gameOver || !player) return
      if (this.guessedIds.has(player.id)) { this.$refs.search?.shake(); return }

      const row = evaluateGuess(player, this.target)
      this.guesses.push(row)
      this.playRowSounds(row)
      this.lastRowDone = false
      clearTimeout(this._rowT)
      this._rowT = setTimeout(() => { this.lastRowDone = true }, ROW_REVEAL_MS)

      if (player.id === this.target.id) {
        this.won = true
        this.revealDone = false
        this.gameOver = true
        setTimeout(() => this.onRevealEnd(true), ROW_REVEAL_MS)
        this.score = (GAME_SCORING['football-wordle']?.pointsPerCorrect || 150)
        if (this.mode === 'challenge') this.finishChallenge('win')
      } else if (this.guesses.length >= this.maxGuesses) {
        this.revealDone = false
        this.gameOver = true
        setTimeout(() => this.onRevealEnd(false), ROW_REVEAL_MS)
        if (this.mode === 'challenge') this.finishChallenge('loss')
      }
    },
    // Un sonido por casilla, al ritmo en que se dan vuelta: verde / amarilla / gris suenan distinto
    playRowSounds(row) {
      const keys = ['teamResult', 'leagueResult', 'countryResult', 'posResult', 'ageResult', 'heightResult', 'dorsalResult']
      keys.forEach((k, i) => {
        const r = row[k]
        setTimeout(() => soundManager.play(r === 'green' ? 'pop' : r === 'yellow' ? 'blip' : 'tick'), 250 + i * 130)
      })
    },
    // Terminó de darse vuelta la última fila: ahora sí se revela la ficha (y se festeja si era él)
    onRevealEnd(win) {
      this.revealDone = true
      if (!win) return
      this.winStamp = true
      soundManager.play('correct')
      soundManager.play('stamp')
      this.$nextTick(() => {
        const el = this.$refs.ficha
        if (el) { const c = fx.center(el); fx.sparks(c.x, c.y, 30, ['#fff', '#fcd34d', '#4ade80'], c.w * 0.7) }
      })
    },
    async checkAvailability() {
      this.availability = await isChallengeAvailable('football-wordle')
    },
    async startChallenge({ difficulty, config }) {
      if (!this.availability.available) return
      this.selectedDifficulty = difficulty
      this.difficultyConfig = config
      this.maxGuesses = config.guesses
      try {
        const snap = await captureLevelSnapshot()
        this.levelBefore = snap.level
        this.xpBeforeTotal = snap.xpTotal
        this.beforePercent = snap.percent
      } catch {}
      this.rng = createDailyRng('football-wordle')
      this.pickTarget()
      try {
        this.sessionId = await startChallengeSession('football-wordle', null, { difficulty: this.selectedDifficulty })
      } catch (e) { console.error('[FootballWordle start]', e) }
      this.overlayOpen = false
    },
    async finishChallenge(result) {
      const t0 = Date.now()
      if (result === 'win') {
        this.xpEarned = this.difficultyConfig?.xpCompletion || 175
        setTimeout(() => celebrateGameWin(), ROW_REVEAL_MS + 250)
      } else {
        this.xpEarned = 0
        setTimeout(() => announceGameLoss(), ROW_REVEAL_MS + 100)
      }
      if (this.xpEarned > 0) {
        await awardXpBatch({ gameCode: 'football-wordle', totalXp: this.xpEarned, corrects: this.won ? 1 : 0, sessionId: this.sessionId }).catch(() => {})
      }
      // Cerrar la partida ANTES de leer el nivel: la XP se cobra recién al cerrarla
      // (claim_session_xp). Antes se leía el nivel viejo y la barra del resumen no sumaba.
      try {
        await completeChallengeSession(this.sessionId, this.score, this.xpEarned, {
          result, won: this.won, targetId: this.target?.id, guessCount: this.guesses.length,
        })
      } catch {}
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
      try {
        await completeChallengeSession(this.sessionId, this.score, this.xpEarned, {
          result, won: this.won, targetId: this.target?.id, guessCount: this.guesses.length,
          xpView: {
            levelBefore: this.levelBefore, xpBeforeTotal: this.xpBeforeTotal,
            levelAfter: this.levelAfter, xpAfterTotal: this.xpAfterTotal,
            beforePercent: this.beforePercent, afterPercent: this.afterPercent,
            xpToNextAfter: this.xpToNextAfter, xpEarned: this.xpEarned,
          }
        })
      } catch {}
      // El resumen sale cuando se vio la revelación (y no más tarde que eso + la red)
      const delayMs = Math.max(0, ROW_REVEAL_MS + (result === 'win' ? 1300 : 1000) - (Date.now() - t0))
      openSummary(this)
      import('../../services/game-modes').then(async (mod) => {
        try { this.lifetimeMaxStreak = await mod.fetchLifetimeMaxStreak('football-wordle') || 0 } catch {}
        try { await mod.checkAndUnlockDailyWins('football-wordle') } catch {}
      }).catch(() => {})
    },
  }
}
</script>

<template>
  <GameShell title="Adiviná el Crack" :backPath="backPath()">
    <GamePreviewModal
      :open="overlayOpen && mode === 'challenge' && !reviewMode"
      gameName="Adiviná el Crack"
      gameDescription="Adiviná al jugador misterioso con pistas de colores"
      gameType="wordle"
      :mechanic="gameMetadata.mechanic"
      :videoUrl="gameMetadata.videoUrl"
      :tips="gameMetadata.tips"
      @close="overlayOpen = false"
      @start="startChallenge"
    />

    <div class="w-full max-w-2xl lg:max-w-6xl mx-auto self-start mt-3">
      <div v-if="loading" class="text-center text-slate-300 py-12">
        <div class="inline-block animate-spin rounded-full h-8 w-8 border-b-2 border-amber-300"></div>
        <p class="mt-3">Cargando...</p>
      </div>

      <template v-else>
        <ScoreBug :timed="false" livesMode :lives="remainingGuesses" :maxLives="maxGuesses" :xp="xpEarned" class="mb-3" />

        <div class="wd-layout">
          <!-- FICHA DEL MISTERIOSO -->
          <div ref="ficha" class="wd-ficha" :class="{ win: winStamp }">
            <div class="wd-shirt" :style="{ '--shirt-color': shirtColors.primary, '--shirt-secondary': shirtColors.secondary }">
              <span class="wd-shirt-num">{{ (revealed.dorsal || ended) ? (target.shirtNumber || '?') : '?' }}</span>
            </div>
            <span v-if="winStamp" class="wd-stamp" aria-hidden="true">¡ES ÉL!</span>
            <p v-if="ended" class="text-center" :class="won ? 'text-emerald-400' : 'text-white'">
              <span class="wd-name">{{ target.name }}</span>
              <span v-if="!won" class="text-red-400/80 text-xs">No lo adivinaste</span>
            </p>
            <p v-else-if="!gameOver" class="wd-q">La ficha del misterioso</p>

            <div class="wd-icons">
              <div class="wd-icon" :class="(revealed.team || ended) ? 'on' : ''">
                <img v-if="(revealed.team || ended) && target.teamLogo" :src="target.teamLogo" alt="" @error="e=>e.target.style.display='none'" />
                <svg v-else class="wd-icon-lock" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" aria-hidden="true"><rect x="5" y="11" width="14" height="10" rx="2" /><path d="M8 11V8a4 4 0 0 1 8 0v3" /></svg>
                <span class="wd-icon-lbl">{{ (revealed.team || ended) ? target.teamName : 'Equipo' }}</span>
              </div>
              <div class="wd-icon" :class="(revealed.league || ended) ? 'on' : ''">
                <img v-if="(revealed.league || ended) && targetLeagueLogo" :src="targetLeagueLogo" alt="" />
                <svg v-else class="wd-icon-lock" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" aria-hidden="true"><rect x="5" y="11" width="14" height="10" rx="2" /><path d="M8 11V8a4 4 0 0 1 8 0v3" /></svg>
                <span class="wd-icon-lbl">Liga</span>
              </div>
              <div class="wd-icon" :class="(revealed.country || ended) ? 'on' : ''">
                <img v-if="(revealed.country || ended) && playerFlagUrl(target)" :src="playerFlagUrl(target)" class="!rounded-sm" />
                <svg v-else class="wd-icon-lock" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" aria-hidden="true"><rect x="5" y="11" width="14" height="10" rx="2" /><path d="M8 11V8a4 4 0 0 1 8 0v3" /></svg>
                <span class="wd-icon-lbl">{{ (revealed.country || ended) ? countryNameEs(target.cname) : 'País' }}</span>
              </div>
              <div class="wd-icon" :class="(revealed.position || ended) ? 'on' : ''">
                <span v-if="(revealed.position || ended)" class="wd-icon-pos">{{ targetPosLabel }}</span>
                <svg v-else class="wd-icon-lock" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" aria-hidden="true"><rect x="5" y="11" width="14" height="10" rx="2" /><path d="M8 11V8a4 4 0 0 1 8 0v3" /></svg>
                <span class="wd-icon-lbl">Posición</span>
              </div>
            </div>
          </div>

          <!-- BUSCADOR + HISTORIAL -->
          <div class="wd-main">
            <div v-if="!gameOver" class="mb-3">
              <PlayerSearch ref="search" placeholder="Escribí el nombre del jugador…" @pick="submitPlayer" />
            </div>

            <div v-if="guesses.length === 0 && !gameOver" class="wd-ghost" aria-hidden="true">
              <p>Escribí cualquier jugador: cada ficha te dice si estás cerca del misterioso.</p>
              <div v-for="k in 3" :key="k" class="wd-row"><span v-for="c in 8" :key="c" class="g"></span></div>
            </div>
            <div v-if="guesses.length > 0" class="wd-table">
              <div class="wd-row wd-row-head">
                <div></div>
                <div class="text-center">Club</div>
                <div class="text-center">Liga</div>
                <div class="text-center">País</div>
                <div class="text-center">Pos</div>
                <div class="text-center">Edad</div>
                <div class="text-center">Alt</div>
                <div class="text-center"><span class="wd-lbl-long">Dorsal</span><span class="wd-lbl-short" aria-label="Dorsal">N.º</span></div>
              </div>
              <TransitionGroup name="guess-row" tag="div">
                <div v-for="row in guessesReversed" :key="row.player.id" class="wd-row">
                  <div class="wd-avatar" :title="row.player.name">
                    <img :src="row.player.image" :alt="row.player.name" @error="e => e.target.style.display='none'" />
                  </div>
                  <div class="wd-flap" :class="cellColor(row.teamResult)" style="animation-delay:0ms">
                    <img v-if="row.teamLogo" :src="row.teamLogo" alt="" @error="e => e.target.style.display='none'" />
                  </div>
                  <div class="wd-flap" :class="cellColor(row.leagueResult)" style="animation-delay:130ms">
                    <!-- La liga del jugador que probaste, verde o gris (antes solo en verde: la columna quedaba vacía) -->
                    <img v-if="row.leagueLogo && !row.leagueImgFail" :src="row.leagueLogo" :alt="row.leagueShort" @error="row.leagueImgFail = true" />
                    <span v-else class="text-[10px] font-bold">{{ row.leagueShort }}</span>
                  </div>
                  <div class="wd-flap" :class="cellColor(row.countryResult)" style="animation-delay:260ms">
                    <img v-if="playerFlagUrl(row.player)" :src="playerFlagUrl(row.player)" class="!rounded-sm" />
                  </div>
                  <div class="wd-flap text-[11px] font-bold" :class="cellColor(row.posResult)" style="animation-delay:390ms">{{ row.posLabel }}</div>
                  <div class="wd-flap text-[11px] font-mono" :class="cellColor(row.ageResult)" style="animation-delay:520ms">{{ row.player.age }}<span v-if="row.ageArrow">{{ row.ageArrow }}</span></div>
                  <div class="wd-flap text-[11px] font-mono" :class="cellColor(row.heightResult)" style="animation-delay:650ms">{{ row.player.height || '?' }}<span v-if="row.heightArrow">{{ row.heightArrow }}</span></div>
                  <div class="wd-flap text-[11px] font-mono" :class="cellColor(row.dorsalResult)" style="animation-delay:780ms">{{ row.player.shirtNumber || '?' }}<span v-if="row.dorsalArrow">{{ row.dorsalArrow }}</span></div>
                </div>
              </TransitionGroup>
            </div>
            <div v-if="guesses.length > 0" class="wd-legend" aria-hidden="true">
              <span><i class="is-g"></i>Igual</span><span><i class="is-y"></i>Cerca (▲ más · ▼ menos)</span><span><i class="is-n"></i>No</span>
            </div>
          </div>
        </div>

        <GameSummaryPopup
          :show="showSummary"
          :corrects="won ? 1 : 0"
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
          :winThreshold="1"
          :backPath="backPath()"
          @close="showSummary = false"
        />
      </template>
    </div>
  </GameShell>
</template>

<style scoped>
/* ── Moodboard 10 · Adiviná el crack ── */
.wd-layout { display: flex; flex-direction: column; gap: 12px; width: 100%; min-width: 0; }
@media (min-width: 640px) { .wd-layout { display: grid; grid-template-columns: 190px minmax(0, 1fr); align-items: start; } }
@media (min-width: 1024px) { .wd-layout { grid-template-columns: 340px minmax(0, 1fr); gap: 28px; } }

.wd-ficha { position: relative; display: flex; flex-direction: column; align-items: center; gap: 10px; padding: 14px 12px; border-radius: 20px;
  border: 1px solid rgba(252, 211, 77, .25); background: linear-gradient(180deg, #1a2250, #0d1330); }
.wd-q { font-size: 11px; font-weight: 800; letter-spacing: .12em; text-transform: uppercase; color: #fcd34d; text-align: center; }
.wd-name { display: block; font-family: var(--font-shout); font-style: italic; font-weight: 800; font-size: 22px; line-height: 1; text-transform: uppercase; }
.wd-shirt {
  --shirt-color: #1e3a8a; --shirt-secondary: #fcd34d;
  position: relative; box-sizing: border-box; width: 84px; height: 82px;
  background: var(--shirt-color); border: 3px solid var(--shirt-secondary);
  clip-path: polygon(30% 0%, 70% 0%, 100% 18%, 84% 30%, 78% 24%, 78% 100%, 22% 100%, 22% 24%, 16% 30%, 0% 18%);
  transition: background-color .5s ease, border-color .5s ease; display: flex; align-items: center; justify-content: center;
  filter: drop-shadow(0 8px 16px rgba(0, 0, 0, .45));
}
.wd-shirt-num { font-family: var(--font-bug); font-weight: 800; font-size: 28px; color: #fff; margin-top: 12px; text-shadow: 0 2px 4px rgba(0, 0, 0, .5); }
.wd-icons { display: grid; grid-template-columns: repeat(4, 1fr); gap: 6px; width: 100%; }
.wd-icon { display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 4px; min-height: 56px; padding: 6px 3px; border-radius: 12px;
  border: 1.5px dashed rgba(255, 255, 255, .15); background: rgba(255, 255, 255, .03); transition: border-color .3s, background-color .3s; }
.wd-icon.on { border: 1.5px solid rgba(74, 222, 128, .6); background: rgba(74, 222, 128, .14); animation: wdIconPop .45s ease; }
.wd-icon img { width: 26px; height: 26px; object-fit: contain; }
.wd-icon-lock { color: #5b6388; }
.wd-icon-pos { font-family: var(--font-bug); font-weight: 800; font-size: 18px; color: #fff; }
.wd-icon-lbl { font-size: 9px; font-weight: 700; text-transform: uppercase; letter-spacing: .06em; color: #8b93b8; text-align: center; max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.wd-icon.on .wd-icon-lbl { color: #bbf7d0; }
@media (min-width: 1024px) {
  .wd-ficha { padding: 22px; gap: 14px; position: sticky; top: 12px; }
  .wd-shirt { width: 150px; height: 146px; border-width: 4px; }
  .wd-shirt-num { font-size: 52px; margin-top: 22px; }
  .wd-icons { grid-template-columns: repeat(2, 1fr); gap: 10px; }
  .wd-icon { flex-direction: row; justify-content: flex-start; gap: 10px; min-height: 64px; padding: 8px 12px; }
  .wd-icon img { width: 36px; height: 36px; }
  .wd-icon-lbl { font-size: 12px; text-align: left; white-space: normal; }
  .wd-name { font-size: 30px; }
}
.wd-ficha.win { box-shadow: 0 0 0 2px rgba(74, 222, 128, .7), 0 0 26px rgba(74, 222, 128, .35); }
.wd-stamp { position: absolute; top: 8px; right: 8px; z-index: 2; padding: 3px 10px; border-radius: 8px; border: 2px solid #4ade80; color: #4ade80; background: rgba(5, 46, 22, .85); font-family: var(--font-shout); font-style: italic; font-weight: 800; font-size: 18px; transform: rotate(8deg); animation: wdStamp .45s cubic-bezier(.34, 1.56, .64, 1) both; pointer-events: none; }
@keyframes wdStamp { from { opacity: 0; transform: rotate(8deg) scale(2.4); } to { opacity: 1; transform: rotate(8deg); } }
@media (prefers-reduced-motion: reduce) { .wd-stamp, .wd-icon.on, .wd-flap { animation: none !important; } }
@keyframes wdIconPop { 0% { transform: scale(.8); } 60% { transform: scale(1.08); } 100% { transform: scale(1); } }

/* Antes del primer intento: filas fantasma (no queda un hueco vacío) */
.wd-ghost { display: flex; flex-direction: column; gap: 6px; }
.wd-ghost p { font-size: 13px; color: #9aa3c0; margin-bottom: 4px; }
.wd-ghost .g { height: 44px; border-radius: 10px; border: 1.5px dashed rgba(255, 255, 255, .10); }
@media (min-width: 1024px) { .wd-ghost .g { height: 58px; border-radius: 12px; } }
/* Fichas de cada intento */
.wd-flap.is-g { background: #16a34a; border: 1.5px solid #22c55e; color: #fff; }
.wd-flap.is-y { background: rgba(252, 211, 77, .16); border: 1.5px solid #fcd34d; color: #fde68a; }
.wd-flap.is-n { background: #1b2148; border: 1.5px solid rgba(255, 255, 255, .06); color: #9aa3c0; }
.wd-legend { display: flex; flex-wrap: wrap; gap: 14px; margin-top: 10px; font-size: 11px; color: #9aa3c0; }
.wd-legend span { display: inline-flex; align-items: center; gap: 5px; }
.wd-legend i { width: 12px; height: 12px; border-radius: 4px; }
.wd-legend i.is-g { background: #16a34a; } .wd-legend i.is-y { background: rgba(252, 211, 77, .2); border: 1.5px solid #fcd34d; } .wd-legend i.is-n { background: #1b2148; }
@media (min-width: 1024px) {
  .wd-row { grid-template-columns: 52px repeat(7, minmax(0, 1fr)) !important; gap: 6px !important; }
  .wd-flap { aspect-ratio: auto !important; height: 58px; border-radius: 12px; font-size: 18px !important; font-family: var(--font-bug) !important; font-weight: 800; }
  .wd-flap img { width: 30px !important; height: 30px !important; }
  .wd-avatar { aspect-ratio: auto; height: 58px; border-radius: 12px; }
  .wd-row-head { font-size: 11px !important; }
}

.wd-main { min-width: 0; }
.wd-table { display: flex; flex-direction: column; gap: 4px; width: 100%; }
.wd-row { display: grid; grid-template-columns: 34px repeat(7, minmax(0, 1fr)); gap: 3px; }
.wd-row-head > div { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.wd-lbl-short { display: none; }
@media (max-width: 400px) { .wd-lbl-long { display: none; } .wd-lbl-short { display: inline; } }
.wd-row-head { font-size: 9px; color: rgb(100,116,139); text-transform: uppercase; letter-spacing: 0.03em; font-weight: 700; margin-bottom: 2px; }
.wd-avatar { border-radius: 0.5rem; overflow: hidden; aspect-ratio: 1; background: rgba(51,65,85,0.4); }
.wd-avatar img { width: 100%; height: 100%; object-fit: cover; }
.wd-flap {
  border-radius: 0.5rem; display: flex; align-items: center; justify-content: center;
  aspect-ratio: 1; perspective: 300px; animation: wdFlap 0.5s ease both;
}
.wd-flap img { width: 20px; height: 20px; object-fit: contain; }
/* Celu (≤ 639 px): 8 columnas en ~343 px. Avatar más angosto, celdas un poco
   más bajas que anchas y números a 12 px (antes 11 px mono, ~37 px por celda). */
@media (max-width: 639px) {
  .wd-row { grid-template-columns: 28px repeat(7, minmax(0, 1fr)); gap: 2px; }
  .wd-row-head { font-size: 10px; letter-spacing: 0; }
  .wd-flap { aspect-ratio: auto; min-height: 40px; font-size: 12px !important; font-family: var(--font-bug, inherit) !important; font-variant-numeric: tabular-nums; letter-spacing: -0.02em; white-space: nowrap; overflow: hidden; }
  .wd-flap img { width: 18px; height: 18px; }
  .wd-avatar { aspect-ratio: auto; min-height: 40px; }
}
@keyframes wdFlap {
  0% { transform: rotateX(0deg); opacity: 1; }
  49% { transform: rotateX(90deg); opacity: 0.25; }
  51% { transform: rotateX(-90deg); opacity: 0.25; }
  100% { transform: rotateX(0deg); opacity: 1; }
}

.guess-row-enter-active { transition: opacity 250ms ease, transform 250ms ease; }
.guess-row-enter-from { opacity: 0; transform: translateY(8px) scale(0.97); }
.guess-row-leave-active { transition: opacity 150ms ease; }
.guess-row-leave-to { opacity: 0; }
</style>
