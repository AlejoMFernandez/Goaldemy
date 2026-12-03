<script>
import GameShell from '../../components/game/GameShell.vue'
import PlayerSearch from '../../components/game/PlayerSearch.vue'
import ScoreBug from '../../components/game/ScoreBug.vue'
import { initState, loadPlayers, nextRound, submitGuess, posLabel, countryFlag, teamLogo, revealHint, hintScheduleFor } from '../../services/guess-player-typing'
import { pushInfoToast } from '../../stores/notifications'
import { countryNameEs } from '../../services/countries'
import { initScoring, GAME_SCORING } from '../../services/scoring'
import { getUserLevel, captureLevelSnapshot } from '../../services/xp'
import { awardXpBatch } from '../../services/game-xp'
import { getAuthUser } from '../../services/auth'
import { setPendingGuestClaim } from '../../services/guest-play'
import { createDailyRng } from '../../services/seeded-random'
import { isChallengeAvailable, startChallengeSession, completeChallengeSession } from '../../services/game-modes'
import { gameSummaryBlurb } from '../../services/games'
import { celebrateCorrect, celebrateGameWin, announceGameLoss, celebrateGameLevelUp, openSummary } from '../../services/game-celebrations'
import { getGameMetadata } from '../../services/games'
import GamePreviewModal from '../../components/game/GamePreviewModal.vue'
import GameSummaryPopup from '../../components/game/GameSummaryPopup.vue'
import * as fx from '../../services/game-fx'

export default {
  name: 'WhoIs',
  components: { GameShell, GamePreviewModal, GameSummaryPopup, PlayerSearch, ScoreBug },
  data() {
    return {
      ...initState(),
      ...initScoring(GAME_SCORING['who-is']?.pointsPerCorrect || 50),
      mode: 'normal',
      reviewMode: false,
      overlayOpen: false,
      sessionId: null,
      availability: { available: true, reason: null },
      showSummary: false,
      lifetimeMaxStreak: 0,
      timeOver: false,
      // XP progress summary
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
      gameWon: false,
    }
  },
  computed: {
    gameMetadata() { return getGameMetadata('who-is') },
    isGuest() { return !getAuthUser()?.id },
  },
  watch: {},
  async mounted() {
    const mode = (this.$route.query.mode || '').toString().toLowerCase()
    if (mode === 'free') this.mode = 'free'
    else if (mode === 'challenge') this.mode = 'challenge'
    else if (mode === 'review') { this.mode = 'challenge'; this.reviewMode = true }
    else this.mode = 'normal'

    if (this.mode === 'free') this.allowXp = false

    await loadPlayers(this)
    this.nextRound()

    if (this.reviewMode) {
      import('../../services/game-modes').then(async (mod) => {
        const last = await mod.fetchTodayLastSession('who-is')
        if (last) {
          const m = last.metadata || {}
          this.showSummary = true
          this.maxStreak = Number(m.maxStreak || 0)
          try { this.lifetimeMaxStreak = Math.max(await mod.fetchLifetimeMaxStreak('who-is') || 0, this.maxStreak || 0) } catch {}
          try {
            const { getAllPlayers } = await import('../../services/players')
            const p = getAllPlayers().find((pl) => pl.id === m.playerId)
            if (p) { this.current = p; this.lit = true; this.answered = true }
          } catch {}
        }
      }).catch(() => {})
    } else if (this.mode === 'challenge') {
      this.overlayOpen = true
      this.checkAvailability()
    }
  },
  beforeUnmount() {
    clearInterval(this._hintT)
  },
  methods: {
    nextRound() {
      this.gameWon = false
      nextRound(this)
      this.startHintClock()
    },
    // Pistas que se destapan solas con el tiempo (por reloj real, sigue
    // contando aunque la app quede en segundo plano). No corre con el modal previo.
    startHintClock() {
      clearInterval(this._hintT)
      this._roundAt = Date.now()
      this._hintT = setInterval(() => {
        if (this.answered || this.reviewMode) { clearInterval(this._hintT); return }
        if (this.overlayOpen) { this._roundAt = Date.now(); return }
        const s = (Date.now() - this._roundAt) / 1000
        const sched = hintScheduleFor(this.maxLives)
        if (s >= sched.age) revealHint(this, 'age')
        if (s >= sched.shirt) { revealHint(this, 'shirt'); clearInterval(this._hintT) }
      }, 500)
    },
    blurb() { return gameSummaryBlurb('who-is') },
    backPath() { if (this.isGuest) return '/'; return this.mode === 'free' ? '/play/free' : '/play/points' },
    posBadge() { return this.current ? posLabel(this.current) : '' },
    flagSrc() { return this.current ? countryFlag(this.current, 36) : '' },
    countryLabel() { return this.current ? countryNameEs(this.current.cname) : '' },
    teamLogoSrc() { return this.current ? teamLogo(this.current) : '' },
    hintText(key) {
      if (key === 'age') return this.hintsShown.includes('age') ? `${this.current?.age ?? '—'} años` : 'Edad'
      return this.hintsShown.includes('shirt') ? `Dorsal ${this.current?.shirtNumber ?? '—'}` : 'Dorsal'
    },
    async checkAvailability() { this.availability = await isChallengeAvailable('who-is') },
    async onPick(player) {
      if (!player || this.answered) return
      const card = this.$refs.card
      const bug = this.$refs.bug
      const ok = submitGuess(this, player)

      if (ok) {
        celebrateCorrect()
        if (card) {
          const c = fx.center(card)
          fx.sparks(c.x, c.y, 28, ['#fff', '#fcd34d', '#4ade80'], c.w * 0.6)
        }
        const xp = this._lastXpGained || 0
        if (xp > 0 && card && bug) {
          fx.flyTo({ from: card, to: bug.xpEl(), html: `+${xp} XP`, className: 'gfx-xp', duration: 550 })
            .then(() => bug.bumpXp())
        }
        this.gameWon = true
        this.afterRoundResult('win')
      } else {
        this.$refs.search?.shake()
        if (this._repeatGuess) { pushInfoToast(`Ya probaste con ${player.name}: no te descuenta vida`, 2500); return }
        if (this.lives <= 0) this.afterRoundResult('loss')
      }
    },
    afterRoundResult(result) {
      if (this.mode === 'challenge') {
        // El cierre (XP, sesión, nivel) arranca YA, mientras se ve la revelación;
        // el resumen sale cuando terminan las dos cosas (antes: espera + red + 1,2 s más).
        this.finishRound(result)
      } else {
        setTimeout(() => this.nextRound(), result === 'win' ? 1300 : 1800)
      }
    },
    async finishRound(result) {
      const t0 = Date.now()
      const minReveal = result === 'win' ? 1700 : 2000
      if (result === 'win') setTimeout(() => celebrateGameWin(), 100)
      else setTimeout(() => announceGameLoss(), 100)

      if (this.isGuest) {
        if (this.xpEarned > 0) {
          setPendingGuestClaim({ game: 'who-is', corrects: this.gameWon ? 1 : 0, total: 1, maxStreak: this.maxStreak })
        }
      } else if (this.allowXp && this.xpEarned > 0) {
        await awardXpBatch({ gameCode: 'who-is', totalXp: this.xpEarned, corrects: this.corrects, sessionId: this.sessionId }).catch(() => {})
      }
      try {
        await completeChallengeSession(this.sessionId, this.score, this.xpEarned, { result, maxStreak: this.maxStreak, playerId: this.current?.id })
      } catch (e) { console.error('[WhoIs complete]', e) }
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
      const delayMs = Math.max(0, minReveal - (Date.now() - t0))
      openSummary(this)
      try {
        await completeChallengeSession(this.sessionId, this.score, this.xpEarned, {
          xpView: {
            levelBefore: this.levelBefore, xpBeforeTotal: this.xpBeforeTotal,
            levelAfter: this.levelAfter, xpAfterTotal: this.xpAfterTotal,
            beforePercent: this.beforePercent, afterPercent: this.afterPercent,
            xpToNextAfter: this.xpToNextAfter, xpEarned: this.xpEarned
          }
        })
      } catch {}
      try { const mod = await import('../../services/game-modes'); const v = await mod.fetchLifetimeMaxStreak('who-is'); this.lifetimeMaxStreak = Math.max(v || 0, this.maxStreak || 0) } catch (_) {}
      try { const mod = await import('../../services/game-modes'); await mod.checkAndUnlockDailyWins('who-is') } catch {}
    },
    async startChallenge({ difficulty, config }) {
      if (!this.availability.available) return
      this.selectedDifficulty = difficulty
      this.difficultyConfig = config
      this.maxLives = config.lives
      try {
        try {
          const snap = await captureLevelSnapshot()
          this.levelBefore = snap.level
          this.xpBeforeTotal = snap.xpTotal
          this.beforePercent = snap.percent
        } catch {}
        this.rng = createDailyRng('who-is')
        this.sessionId = await startChallengeSession('who-is', null, { difficulty: this.selectedDifficulty })
        this.overlayOpen = false
        this.nextRound()
      } catch (e) {
        console.error('[WhoIs challenge start]', e)
      }
    }
  }
}
</script>

<template>
  <GameShell title="¿Quién es?" :backPath="backPath()">
    <GamePreviewModal
      :open="overlayOpen && mode === 'challenge' && !reviewMode"
      gameName="¿Quién es?"
      gameDescription="Adiviná el jugador con pistas de club, país y posición"
      gameType="lives"
      :mechanic="gameMetadata.mechanic"
      :videoUrl="gameMetadata.videoUrl"
      :tips="gameMetadata.tips"
      @close="overlayOpen = false"
      @start="startChallenge"
    />
    <div class="w-full max-w-md lg:max-w-5xl mx-auto self-start mt-3">

      <div v-if="loading" class="text-center text-slate-300 py-12">
        <div class="inline-block animate-spin rounded-full h-8 w-8 border-b-2 border-amber-300"></div>
        <p class="mt-3">Cargando...</p>
      </div>
      <div v-else class="space-y-3">
        <ScoreBug
          ref="bug"
          :timed="false"
          :livesMode="true"
          :lives="lives"
          :maxLives="maxLives"
          :xp="xpEarned"
        />

        <div class="wi-layout">
        <Transition name="round-fade" mode="out-in">
          <div :key="roundKey" ref="card" class="wi-stage" :class="{ lit, answered, lost: answered && lost }">
            <div class="wi-sil">
              <img
                v-if="current"
                :src="current.image"
                :alt="lit ? current.name : 'Jugador misterioso'"
                :style="{ filter: lit ? 'none' : 'brightness(0) opacity(.6)' }"
                draggable="false" @dragstart.prevent @contextmenu.prevent
              />
              <span v-if="!lit" class="wi-q" aria-hidden="true">?</span>
              <i v-if="lit" class="wi-sweep"></i>
            </div>
            <!-- Las 3 pistas principales, grandes y pegadas sobre la foto -->
            <div v-if="current" class="wi-chip tl wi-deal" style="--d: .1s">
              <img v-if="teamLogoSrc()" :src="teamLogoSrc()" alt="" class="wi-crest" />
              <span class="wi-t">{{ current.teamName }}</span>
            </div>
            <div v-if="current" class="wi-chip tr wi-deal" style="--d: .2s">
              <img v-if="flagSrc()" :src="flagSrc()" alt="" class="wi-flag" />
              <span class="wi-t">{{ countryLabel() }}</span>
            </div>
            <div v-if="current" class="wi-pos wi-deal" style="--d: .3s">{{ posBadge() }}</div>
            <div v-if="hintsShown.length && !answered" :key="hintsShown.length" class="wi-sticker" role="status">
              <span class="k">Pista nueva</span>
              <b>{{ hintText(hintsShown[hintsShown.length - 1]) }}</b>
            </div>
            <!-- El nombre recién al revelar: antes estaba en el DOM (opacity 0) desde el arranque y se leía inspeccionando o con un lector de pantalla -->
            <div v-if="answered" class="wi-name" :class="{ lost }" role="status">
              <span class="wi-name-k">{{ lost ? 'Era' : '¡Es él!' }}</span>
              <span class="wi-name-n">{{ current?.name }}</span>
            </div>
          </div>
        </Transition>

        <div class="wi-side">
          <div class="wi-extra">
            <span :class="{ on: hintsShown.includes('age') }">
              <svg v-if="!hintsShown.includes('age')" width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" aria-hidden="true"><rect x="5" y="11" width="14" height="10" rx="2" /><path d="M8 11V8a4 4 0 0 1 8 0v3" /></svg>
              {{ hintText('age') }}
            </span>
            <span :class="{ on: hintsShown.includes('shirt') }">
              <svg v-if="!hintsShown.includes('shirt')" width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" aria-hidden="true"><rect x="5" y="11" width="14" height="10" rx="2" /><path d="M8 11V8a4 4 0 0 1 8 0v3" /></svg>
              {{ hintText('shirt') }}
            </span>
          </div>
          <div v-if="tried.length" class="wi-tried">
            <span class="k">Probaste</span>
            <span v-for="p in tried" :key="p.id" class="n">{{ p.name }}</span>
          </div>
          <div v-if="!answered" class="wi-search">
            <PlayerSearch ref="search" :show-team="false" @pick="onPick" />
          </div>
          <div v-else-if="mode !== 'challenge'" class="text-center">
            <button class="fv-cta fv-cta--ghost" @click="nextRound">Otro jugador</button>
          </div>
        </div>
        </div>

        <GameSummaryPopup
          :show="showSummary"
          :corrects="gameWon ? 1 : 0"
          :score="score"
          :maxStreak="maxStreak"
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
          :guest="isGuest"
          :resultLine="isGuest ? (gameWon ? 'Adiviné al jugador ✅' : 'No lo adiviné esta vez') : ''"
          :backPath="backPath()"
          @close="showSummary = false"
        />
      </div>
    </div>
  </GameShell>
</template>

<style scoped>
.round-fade-enter-active, .round-fade-leave-active {
  transition: opacity 180ms ease, transform 180ms ease;
}
.round-fade-enter-from, .round-fade-leave-to {
  opacity: 0;
  transform: translateY(6px) scale(0.99);
}

/* Moodboard 10: escenario grande con la silueta y las 3 pistas pegadas encima */
.wi-layout { display: flex; flex-direction: column; gap: 12px; }
@media (min-width: 1024px) { .wi-layout { display: grid; grid-template-columns: minmax(0, 560px) minmax(0, 1fr); gap: 28px; align-items: start; } }
.wi-stage { position: relative; height: 300px; border-radius: 22px; overflow: hidden; background: radial-gradient(70% 60% at 50% 35%, #2a3470, #0c1230); border: 1.5px solid rgba(255, 255, 255, .1); box-shadow: 0 16px 36px rgba(0, 0, 0, .45); transition: border-color .4s, box-shadow .4s; }
.wi-stage.lit { border-color: rgba(74, 222, 128, .6); box-shadow: 0 0 50px rgba(74, 222, 128, .2); }
.wi-stage.lost { border-color: rgba(248, 113, 113, .5); box-shadow: none; }
@media (min-width: 1024px) { .wi-stage { height: clamp(320px, calc(100vh - 175px), 560px); border-radius: 26px; } }
.wi-sil { position: absolute; left: 50%; top: 54px; bottom: 0; width: min(62%, 300px); transform: translateX(-50%); transition: bottom .45s cubic-bezier(.16, 1, .3, 1); }
.wi-stage.answered .wi-sil { bottom: 58px; }
.wi-stage.answered .wi-pos { opacity: 0; }
@media (min-width: 1024px) { .wi-stage.answered .wi-sil { bottom: 78px; } }
.wi-sil img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; object-position: top; transition: filter .6s; user-select: none; -webkit-mask-image: linear-gradient(180deg, #000 75%, transparent); mask-image: linear-gradient(180deg, #000 75%, transparent); }
.wi-sil .wi-q { position: absolute; inset: 0; display: grid; place-items: center; font-family: var(--font-shout); font-style: italic; font-weight: 800; font-size: 110px; color: rgba(252, 211, 77, .9); text-shadow: 0 6px 30px rgba(0, 0, 0, .6); }
.wi-sweep { position: absolute; inset: -20%; background: linear-gradient(105deg, transparent 40%, rgba(255, 255, 255, .75) 50%, transparent 60%); transform: translateX(-120%); pointer-events: none; animation: wi-sweep .8s ease-out; }
@keyframes wi-sweep { to { transform: translateX(120%); } }

.wi-chip { position: absolute; top: 12px; max-width: calc(50% - 18px); display: flex; align-items: center; gap: 8px; padding: 7px 12px 7px 7px; border-radius: 14px; background: rgba(7, 10, 26, .75); border: 1px solid rgba(255, 255, 255, .12); backdrop-filter: blur(4px); }
.wi-chip.tl { left: 12px; } .wi-chip.tr { right: 12px; }
.wi-crest { width: 30px; height: 30px; object-fit: contain; flex: none; }
.wi-flag { width: 30px; height: 20px; object-fit: cover; border-radius: 3px; flex: none; }
.wi-t { font-family: var(--font-title, inherit); font-weight: 700; font-size: 15px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; color: #fff; }
.wi-pos { position: absolute; left: 12px; bottom: 14px; padding: 6px 14px; border-radius: 14px; background: #fcd34d; color: #2a1700; font-family: var(--font-bug); font-weight: 800; font-size: 22px; line-height: 1; }
@media (min-width: 1024px) {
  .wi-chip { top: 18px; gap: 10px; padding: 8px 14px 8px 9px; border-radius: 16px; }
  .wi-chip.tl { left: 18px; } .wi-chip.tr { right: 18px; }
  .wi-crest { width: 40px; height: 40px; } .wi-flag { width: 40px; height: 27px; border-radius: 4px; }
  .wi-t { font-size: 18px; }
  .wi-pos { left: 18px; bottom: 18px; font-size: 26px; padding: 6px 14px; }
  .wi-sil { top: 84px; }
}
.wi-deal { animation: wi-deal .5s cubic-bezier(.22, 1.2, .36, 1) both; animation-delay: var(--d, 0s); }
@keyframes wi-deal { from { opacity: 0; transform: translateY(14px) scale(.9) rotate(-2deg); } to { opacity: 1; transform: none; } }
.wi-sticker { position: absolute; right: 14px; bottom: 16px; padding: 7px 12px; border-radius: 10px; background: #f1f5f9; color: #0b1024; box-shadow: 0 6px 16px rgba(0, 0, 0, .4); transform: rotate(-6deg); animation: wi-stick .5s cubic-bezier(.22, 1.2, .36, 1) both; }
.wi-sticker .k { display: block; font-size: 9px; font-weight: 800; letter-spacing: .12em; text-transform: uppercase; color: #475569; }
.wi-sticker b { font-family: var(--font-bug); font-weight: 800; font-size: 22px; line-height: 1; }
@keyframes wi-stick { 0% { opacity: 0; transform: scale(2.2) rotate(-14deg); } 60% { opacity: 1; transform: scale(.92) rotate(-6deg); } 100% { transform: scale(1) rotate(-6deg); } }

.wi-side { display: flex; flex-direction: column; gap: 12px; }
.wi-extra { display: flex; gap: 8px; }
.wi-extra span { flex: 1; min-height: 44px; display: flex; align-items: center; justify-content: center; gap: 6px; border-radius: 12px; font-weight: 800; text-transform: uppercase; font-size: 12px; letter-spacing: .08em; border: 1px dashed rgba(255, 255, 255, .15); color: #8b93b8; background: rgba(255, 255, 255, .03); }
.wi-extra span.on { border: 1px solid rgba(252, 211, 77, .35); background: rgba(252, 211, 77, .12); color: #fde68a; font-family: var(--font-bug); font-size: 18px; letter-spacing: 0; text-transform: none; }

/* Nombre revelado: franja a lo ancho, abajo del escenario */
.wi-name { position: absolute; left: 0; right: 0; bottom: 0; height: 58px; box-sizing: border-box; display: flex; align-items: center; gap: 12px; padding: 0 16px; background: linear-gradient(90deg, #16a34a, #15803d); animation: wi-slam .45s cubic-bezier(.16, 1, .3, 1) both; z-index: 2; }
.wi-name-k { flex: none; font-family: var(--font-shout); font-style: italic; font-weight: 800; font-size: 16px; text-transform: uppercase; padding: 4px 8px; border-radius: 6px; background: #bbf7d0; color: #052e16; }
.wi-name-n { font-family: var(--font-shout); font-style: italic; font-weight: 800; font-size: 26px; line-height: 1; text-transform: uppercase; color: #fff; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; min-width: 0; }
@media (min-width: 1024px) { .wi-name { height: 78px; padding: 0 24px; } .wi-name-n { font-size: 40px; } .wi-name-k { font-size: 20px; } }
.wi-name.lost { background: linear-gradient(90deg, #b91c1c, #7f1d1d); }
.wi-name.lost .wi-name-k { background: #fecaca; color: #450a0a; }
@keyframes wi-slam { from { opacity: 0; transform: translateY(100%); } to { opacity: 1; transform: none; } }

.wi-tried { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
.wi-tried .k { font-size: 11px; font-weight: 800; letter-spacing: .12em; text-transform: uppercase; color: #8b93b8; }
.wi-tried .n { position: relative; font-size: 14px; font-weight: 700; padding: 6px 12px; border-radius: 10px; background: rgba(248, 113, 113, .12); color: #fca5a5; }
.wi-tried .n::after { content: ""; position: absolute; left: 6px; right: 6px; top: 50%; height: 2px; background: #f87171; transform: rotate(-4deg); }
@media (prefers-reduced-motion: reduce) { .wi-deal, .wi-sticker, .wi-name, .wi-sweep { animation: none; } }
</style>
