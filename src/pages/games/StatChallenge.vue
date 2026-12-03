<script>
import GameShell from '../../components/game/GameShell.vue'
import { getAllPlayersAsync } from '../../services/players'
import { initScoring, onCorrect, onIncorrect } from '../../services/scoring'
import { awardXpBatch } from '../../services/game-xp'
import { createDailyRng } from '../../services/seeded-random'
import { celebrateCorrect, openSummary } from '../../services/game-celebrations'
import { getGameMetadata } from '../../services/games'
import { getAuthUser } from '../../services/auth'
import { setPendingGuestClaim } from '../../services/guest-play'
import GamePreviewModal from '../../components/game/GamePreviewModal.vue'
import GameSummaryPopup from '../../components/game/GameSummaryPopup.vue'
import ScoreBug from '../../components/game/ScoreBug.vue'
import KickoffOverlay from '../../components/game/KickoffOverlay.vue'
import TimedEndOverlay from '../../components/game/TimedEndOverlay.vue'
import timedChallenge from '../../mixins/timedChallenge'
import PowerupBar from '../../components/game/PowerupBar.vue'
import { isChallengeAvailable, startChallengeSession, completeChallengeSession, fetchLifetimeMaxStreak } from '../../services/game-modes'
import { captureLevelSnapshot } from '../../services/xp'
import { seasonLabel, isCurrentSeason } from '../../services/season'

const POS_LABELS = { 0: 'ARQ', 1: 'DEF', 2: 'MED', 3: 'DEL' }
// Cuánto tarda cada stat en "contar" hasta su valor cuando arranca la ronda
// (moodboard 09, sección 07 "Duelo de stats").
const COUNT_MS = 700
// El cromo se da vuelta en dos tiempos: se pliega (200ms) y se despliega ya
// mostrando la cara (250ms) — mismos tiempos que el moodboard.

// Sólo cracks/conocidos, sin arqueros (con sus stats no hay forma de armar un
// cromo adivinable), con volumen real y de la temporada en curso — nunca fame 3.
function eligiblePlayers(allPlayers) {
  return allPlayers.filter((p) =>
    (p.fame === 1 || p.fame === 2) &&
    p.positionId !== 0 &&
    (p.stats?.appearances ?? 0) >= 3 &&
    ((p.stats?.goals ?? 0) + (p.stats?.assists ?? 0)) >= 2 &&
    isCurrentSeason(p.stats)
  )
}

function generateRound(allPlayers, rng, usedIds) {
  const pool = eligiblePlayers(allPlayers).filter(p => !usedIds.has(p.id))
  if (pool.length < 4) return null
  const correct = pool[Math.floor(rng() * pool.length)]
  const samePos = pool.filter(p => p.id !== correct.id && p.positionId === correct.positionId)
  const rest = pool.filter(p => p.id !== correct.id)
  const distractorPool = samePos.length >= 3 ? samePos : rest
  const shuffled = [...distractorPool].sort(() => rng() - 0.5)
  const distractors = shuffled.slice(0, 3)
  if (distractors.length < 3) return null
  const options = [correct, ...distractors].sort(() => rng() - 0.5).map(p => ({ ...p, value: String(p.id) }))
  return { correct, options }
}

export default {
  name: 'StatChallenge',
  components: { GameShell, GamePreviewModal, GameSummaryPopup, PowerupBar, ScoreBug, KickoffOverlay, TimedEndOverlay },
  mixins: [timedChallenge],
  computed: {
    gameMetadata() { return getGameMetadata('stat-challenge') },
    isGuest() { return !getAuthUser()?.id },
    posLabel() { return POS_LABELS[this.currentCorrect?.positionId] ?? 'MED' },
    seasonText() { return seasonLabel(this.currentCorrect?.stats?.season) },
    // Barras: escala fija por stat para que se puedan comparar ronda a ronda.
    statTiles() {
      const pct = (v, max) => Math.max(4, Math.min(100, Math.round((v / max) * 100)))
      return [
        { k: 'Goles', v: this.animGoals, w: pct(this.animGoals, 25), c: 'g' },
        { k: 'Asistencias', v: this.animAssists, w: pct(this.animAssists, 15), c: 'a' },
        { k: 'Partidos', v: this.animApps, w: pct(this.animApps, 40), c: 'p' },
      ]
    },
  },
  data() {
    return {
      allPlayers: [],
      loading: true,
      currentCorrect: null,
      options: [],
      answered: false,
      selectedValue: null,
      showFace: false,
      lastOk: false,
      roundKey: 0,
      usedIds: new Set(),
      noData: false,
      animGoals: 0,
      animAssists: 0,
      animApps: 0,
      ...initScoring(),
      streak: 0,
      maxStreak: 0,
      allowXp: true,
      xpEarned: 0,
      mode: 'normal',
      reviewMode: false,
      overlayOpen: false,
      chosenSeconds: 45,
      timeLeft: 0,
      timeOver: false,
      timer: null,
      sessionId: null,
      showSummary: false,
      lifetimeMaxStreak: 0,
      selectedDifficulty: 'normal',
      difficultyConfig: null,
      // Powerups (mixins/timedChallenge.js)
      shieldActive: false,
      eliminatedOptions: [],
      hintVisible: false,
      levelBefore: null,
      levelAfter: null,
      xpBeforeTotal: 0,
      xpAfterTotal: 0,
      beforePercent: 0,
      afterPercent: 0,
      progressShown: 0,
      xpToNextAfter: null,
    }
  },
  mounted() {
    const mode = (this.$route.query.mode || '').toString().toLowerCase()
    if (mode === 'free') this.mode = 'free'
    else if (mode === 'challenge') this.mode = 'challenge'
    else if (mode === 'review') { this.mode = 'challenge'; this.reviewMode = true }
    else this.mode = 'normal'
    if (this.mode === 'free') this.allowXp = false

    this.load().then(() => this.nextRound())

    if (this.reviewMode) {
      import('../../services/game-modes').then(async (mod) => {
        const last = await mod.fetchTodayLastSession('stat-challenge')
        if (last) {
          const m = last.metadata || {}
          this.score = Number(last.score_final || 0)
          this.maxStreak = Number(m.maxStreak || 0)
          this.corrects = Number(m.corrects || 0)
          this.timeOver = true
          const v = m.xpView || {}
          if (v && (v.levelAfter != null)) {
            this.levelBefore = v.levelBefore ?? null
            this.xpBeforeTotal = v.xpBeforeTotal ?? 0
            this.levelAfter = v.levelAfter ?? null
            this.xpAfterTotal = v.xpAfterTotal ?? 0
            this.beforePercent = v.beforePercent ?? 0
            this.afterPercent = v.afterPercent ?? 0
            this.xpToNextAfter = v.xpToNextAfter ?? null
            this.progressShown = this.afterPercent
          }
          try { this.lifetimeMaxStreak = Math.max(await mod.fetchLifetimeMaxStreak('stat-challenge') || 0, this.maxStreak || 0) } catch {}
          this.showSummary = true
        }
      }).catch(() => {})
    } else if (this.mode === 'challenge') {
      this.overlayOpen = true
      this.checkAvailability()
    }
  },
  methods: {
    async load() {
      const all = await getAllPlayersAsync()
      this.allPlayers = all
      this.loading = false
    },
    animateStat(key, to) {
      const t0 = performance.now()
      const step = (now) => {
        const k = Math.min(1, (now - t0) / COUNT_MS)
        this[key] = Math.round(to * (1 - Math.pow(1 - k, 3)))
        if (k < 1) requestAnimationFrame(step)
      }
      requestAnimationFrame(step)
    },
    nextRound() {
      if (!this.allPlayers.length) return
      const rng = this.rng || Math.random
      let round = generateRound(this.allPlayers, rng, this.usedIds)
      if (!round) {
        // Se agotó el pool sin repetir: reintentamos UNA vez con usedIds vacío.
        this.usedIds.clear()
        round = generateRound(this.allPlayers, rng, this.usedIds)
      }
      if (!round) {
        this.noData = true
        this.currentCorrect = null
        return
      }
      this.usedIds.add(round.correct.id)
      this.currentCorrect = round.correct
      this.options = round.options
      this.answered = false
      this.selectedValue = null
      this.showFace = false
      this.lastOk = false
      this.animGoals = 0
      this.animAssists = 0
      this.animApps = 0
      this.roundKey += 1
      this.animateStat('animGoals', round.correct.stats?.goals ?? 0)
      this.animateStat('animAssists', round.correct.stats?.assists ?? 0)
      this.animateStat('animApps', round.correct.stats?.appearances ?? 0)
    },
    backPath() { return this.mode === 'free' ? '/play/free' : '/play/points' },
    isCorrectOption(opt) { return opt.value === String(this.currentCorrect?.id) },
    optionClass(opt) {
      const base = 'ds-op'
      if (!this.answered) return base
      const isCorrect = this.isCorrectOption(opt)
      const isSelected = opt.value === this.selectedValue
      if (isCorrect) return base + ' is-ok'
      if (isSelected) return base + ' is-bad shake'
      return base + ' is-dim'
    },
    flipCard() { this.showFace = true },
    choose(opt) {
      if (this.timeOver || this.answered) return
      if (this.shieldActive && opt.value !== String(this.currentCorrect.id)) {
        this.shieldActive = false
        this.answered = true
        this.selectedValue = opt.value
        this.afterShieldSave()
        return
      }
      this.answered = true
      this.selectedValue = opt.value
      const prevStreak = this.streak
      const prevXp = this.xpEarned
      const ok = opt.value === String(this.currentCorrect.id)
      this.lastOk = ok
      this.flipCard()
      if (ok) {
        if (this.mode === 'challenge') celebrateCorrect()
        const nextStreak = (this.streak || 0) + 1
        if (this.allowXp) this.xpEarned += (this.difficultyConfig?.xpPerCorrect || 15)
        onCorrect(this)
        this.streak = nextStreak
        this.maxStreak = Math.max(this.maxStreak || 0, nextStreak)
      } else {
        onIncorrect(this)
        this.streak = 0
      }
      this.afterAnswer(ok, { optValue: opt.value, xpGained: this.xpEarned - prevXp, prevStreak })
    },
    handlePowerup(type, btnEl) { this.runPowerup(type, btnEl) },
    async checkAvailability() { this.availability = await isChallengeAvailable('stat-challenge') },
    async startChallenge({ difficulty, config }) {
      if (!this.availability.available) return
      this.selectedDifficulty = difficulty
      this.difficultyConfig = config
      try {
        try {
          const snap = await captureLevelSnapshot()
          this.levelBefore = snap.level
          this.xpBeforeTotal = snap.xpTotal
          this.beforePercent = snap.percent
        } catch {}
        this.rng = createDailyRng('stat-challenge')
        this.sessionId = await startChallengeSession('stat-challenge', config.time, { difficulty: this.selectedDifficulty })
        this.overlayOpen = false
        this.beginClock(config.time)
      } catch (e) {
        console.error('[StatChallenge start]', e)
      }
    },
    async finishChallenge(result) {
      if (this.isGuest) {
        if (this.xpEarned > 0) {
          setPendingGuestClaim({ game: 'stat-challenge', corrects: this.corrects, total: 10, maxStreak: this.maxStreak })
        }
      } else if (this.allowXp && this.xpEarned > 0) {
        await awardXpBatch({ gameCode: 'stat-challenge', totalXp: this.xpEarned, corrects: this.corrects, sessionId: this.sessionId }).catch(() => {})
      }
      try {
        await completeChallengeSession(this.sessionId, this.score, this.xpEarned, { maxStreak: this.maxStreak, result, corrects: this.corrects, timeBonus: this.timeBonusInfo, ...this.timedStats() }).catch(() => {})

        const snap = await captureLevelSnapshot()
        this.levelAfter = snap.level
        this.xpAfterTotal = snap.xpTotal
        this.afterPercent = snap.percent
        this.xpToNextAfter = snap.xpToNext

        await completeChallengeSession(this.sessionId, this.score, this.xpEarned, {
          maxStreak: this.maxStreak, result, corrects: this.corrects,
          xpView: {
            levelBefore: this.levelBefore, xpBeforeTotal: this.xpBeforeTotal,
            levelAfter: this.levelAfter, xpAfterTotal: this.xpAfterTotal,
            beforePercent: this.beforePercent, afterPercent: this.afterPercent,
            xpToNextAfter: this.xpToNextAfter, xpEarned: this.xpEarned
          }
        })

        this.lifetimeMaxStreak = Math.max(await fetchLifetimeMaxStreak('stat-challenge') || 0, this.maxStreak || 0)
        openSummary(this, { immediate: true })

        import('../../services/game-modes').then(mod => mod.checkAndUnlockDailyWins('stat-challenge')).catch(() => {})
      } catch (e) {
        console.error('[StatChallenge finish]', e)
      }
    },
  }
}
</script>

<template>
  <GameShell title="Duelo de Stats" :backPath="backPath()">
    <GamePreviewModal
      :open="overlayOpen && mode === 'challenge' && !reviewMode"
      gameType="timed"
      gameName="Duelo de Stats"
      gameDescription="Identificá al jugador a partir de sus estadísticas reales"
      :mechanic="gameMetadata.mechanic"
      :videoUrl="gameMetadata.videoUrl"
      :tips="gameMetadata.tips"
      @close="overlayOpen = false"
      @start="startChallenge"
    />
    <div class="w-full max-w-xl lg:max-w-5xl mx-auto self-start mt-3">
      <div v-if="loading" class="text-center text-slate-300 py-12">
        <div class="inline-block animate-spin rounded-full h-8 w-8 border-b-2 border-amber-300"></div>
        <p class="mt-3">Cargando...</p>
      </div>
      <div v-else-if="noData" class="text-center text-slate-300 py-12">
        <p>No hay suficientes jugadores con estadísticas para armar este desafío ahora mismo.</p>
      </div>
      <div v-else class="ds-stage" :class="{ 'is-frozen': frozen }">
        <ScoreBug
          ref="bug"
          :timed="mode === 'challenge'"
          :seconds="Math.max(0, timeLeft)"
          :running="clockRunning"
          :corrects="corrects"
          :target="10"
          :xp="xpEarned"
          :streak="streak"
          :shield="shieldActive"
          :finished="endOverlay ? endOverlay.kind : ''"
        />

        <Transition name="round-fade" mode="out-in">
          <div :key="roundKey" v-if="currentCorrect" class="ds-grid">
            <div ref="cromo" class="ds-ficha" :class="{ 'is-lit': showFace, answered, 'is-win': answered && lastOk, 'is-miss': answered && !lastOk }">
              <div class="ds-photo">
                <img
                  :src="currentCorrect.image"
                  :alt="showFace ? currentCorrect.name : 'Jugador misterioso'"
                  class="ds-sil"
                  draggable="false" @dragstart.prevent @contextmenu.prevent
                />
                <span v-if="!showFace" class="ds-q">?</span>
                <span v-if="showFace" class="ds-sweep" aria-hidden="true"></span>
                <span class="ds-pos">{{ posLabel }}</span>
                <span v-if="seasonText" class="ds-season">{{ seasonText }}</span>
                <Transition name="ds-strip">
                  <div v-if="answered" class="ds-strip">
                    <img v-if="currentCorrect.teamLogo" :src="currentCorrect.teamLogo" alt="" class="ds-strip-crest" />
                    <span class="ds-strip-k">{{ lastOk ? '¡Es él!' : 'Era' }}</span>
                    <span class="ds-strip-n">{{ currentCorrect.name }}</span>
                  </div>
                </Transition>
              </div>
              <div class="ds-sts">
                <div v-for="st in statTiles" :key="st.k" class="ds-st">
                  <b>{{ st.v }}</b>
                  <span>{{ st.k }}</span>
                  <i class="ds-bar"><i :class="'ds-bar-fill ' + st.c" :style="{ width: st.w + '%' }"></i></i>
                </div>
              </div>
            </div>

            <div class="ds-side">
              <p class="ds-ask">¿De quién son estos números?</p>
              <Transition name="ds-hint">
                <span v-if="hintVisible" class="ds-hint">Juega en {{ currentCorrect.teamName }}</span>
              </Transition>
              <div class="ds-ops">
                <button
                  v-for="(opt, i) in options"
                  :key="opt.id"
                  :data-opt="opt.value"
                  :class="optionClass(opt)"
                  :style="{ '--d': (i * 70) + 'ms' }"
                  :disabled="answered || timeOver || eliminatedOptions.includes(opt.value)"
                  v-show="!eliminatedOptions.includes(opt.value)"
                  @click="choose(opt)"
                >
                  <img :src="opt.image" alt="" class="ds-op-ph" draggable="false" />
                  <span class="ds-op-foot">
                    <img v-if="opt.teamLogo" :src="opt.teamLogo" alt="" class="ds-op-crest" />
                    <span class="ds-op-name">{{ opt.name }}</span>
                  </span>
                  <span v-if="answered && isCorrectOption(opt)" class="ds-op-check" aria-hidden="true">
                    <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>
                  </span>
                </button>
              </div>
            </div>
          </div>
        </Transition>

        <PowerupBar
          v-if="mode === 'challenge' && !timeOver && !showSummary"
          :hide="overlayOpen || kickoff"
          :disabled-types="answered ? ['fifty_fifty','shield','extra_time','reveal_hint'] : []"
          :active-types="shieldActive ? ['shield'] : []"
          :can-apply="canUsePowerup"
          @use="handlePowerup"
        />

        <GameSummaryPopup
          :show="showSummary && !endOverlay"
          :errors="summaryErrors"
          :xp-breakdown="xpBreakdown"
          :corrects="corrects"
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
          :winThreshold="10"
          :backPath="backPath()"
          :guest="isGuest"
          @close="showSummary = false"
        />
      </div>

      <KickoffOverlay v-if="kickoff" @done="onKickoffDone" />
      <TimedEndOverlay v-if="endOverlay" v-bind="endOverlay" @done="onEndOverlayDone" />
    </div>
  </GameShell>
</template>

<style scoped>
.round-fade-enter-active, .round-fade-leave-active {
  transition: opacity 200ms ease, transform 200ms ease;
}
.round-fade-enter-from, .round-fade-leave-to {
  opacity: 0;
  transform: translateY(8px) scale(0.98);
}

.ds-stage { display: grid; gap: 14px; container-type: inline-size; }
.ds-stage.is-frozen { filter: grayscale(0.6) brightness(0.85); pointer-events: none; }

.ds-grid { display: grid; gap: 12px; align-items: start; }
@media (min-width: 1024px) {
  .ds-grid { grid-template-columns: minmax(0, 0.95fr) minmax(0, 1.05fr); gap: 22px; align-items: stretch; }
}

/* Ficha técnica: foto arriba, stats abajo */
.ds-ficha {
  border-radius: 22px; overflow: hidden;
  background: linear-gradient(180deg, #1a2250, #0d1330);
  border: 1px solid rgba(252, 211, 77, .25);
  box-shadow: 0 16px 36px rgba(0, 0, 0, .45);
  display: flex; flex-direction: column;
  transition: border-color .3s, box-shadow .3s;
}
.ds-ficha.is-win { border-color: #4ade80; box-shadow: 0 0 0 2px rgba(74, 222, 128, .35), 0 16px 36px rgba(0, 0, 0, .45); }
.ds-ficha.is-miss { border-color: rgba(239, 68, 68, .7); }
.ds-photo {
  position: relative; height: 170px; overflow: hidden;
  background: radial-gradient(70% 70% at 50% 30%, #2a3470, #0c1230);
}
@media (min-width: 1024px) { .ds-photo { flex: 1; height: auto; min-height: clamp(200px, calc(100vh - 470px), 360px); } }
.ds-sil {
  position: absolute; left: 50%; bottom: 0; height: 92%; width: auto; max-width: 70%;
  transform: translateX(-50%); object-fit: contain; object-position: bottom;
  filter: brightness(0) opacity(.55); transition: filter .6s ease, transform .6s cubic-bezier(.16, 1, .3, 1);
  user-select: none; -webkit-mask-image: linear-gradient(180deg, #000 78%, transparent); mask-image: linear-gradient(180deg, #000 78%, transparent);
}
.ds-ficha.is-lit .ds-sil { filter: none; transform: translateX(-50%) scale(1.04); }
.ds-ficha.answered .ds-sil { bottom: 46px; height: calc(92% - 46px); }
@media (min-width: 1024px) { .ds-ficha.answered .ds-sil { bottom: 58px; height: calc(92% - 58px); } }
.ds-q {
  position: absolute; inset: 0; display: grid; place-items: center;
  font-family: var(--font-shout); font-style: italic; font-weight: 800; font-size: 84px; color: #fcd34d;
  text-shadow: 0 6px 30px rgba(0, 0, 0, .6); animation: ds-q 2.4s ease-in-out infinite;
}
@media (min-width: 1024px) { .ds-q { font-size: 120px; } }
@keyframes ds-q { 50% { transform: scale(1.06); } }
.ds-sweep { position: absolute; inset: -20%; background: linear-gradient(105deg, transparent 40%, rgba(255, 255, 255, .6) 50%, transparent 60%); transform: translateX(-120%); pointer-events: none; animation: ds-sweep .8s ease-out forwards; }
@keyframes ds-sweep { to { transform: translateX(120%); } }
.ds-pos {
  position: absolute; left: 12px; top: 12px; padding: 3px 10px; border-radius: 8px;
  background: #fcd34d; color: #2a1700; font-family: var(--font-bug, inherit); font-weight: 800; font-size: 16px; letter-spacing: .04em;
}
.ds-season {
  position: absolute; right: 12px; top: 15px; font-size: 11px; font-weight: 800; letter-spacing: .1em; text-transform: uppercase; color: #9aa3c0;
}
.ds-strip {
  position: absolute; left: 0; right: 0; bottom: 0; height: 46px; padding: 0 14px;
  display: flex; align-items: center; gap: 10px; background: linear-gradient(90deg, #15803d, #16a34a);
}
.ds-ficha.is-miss .ds-strip { background: linear-gradient(90deg, #7f1d1d, #b91c1c); }
@media (min-width: 1024px) { .ds-strip { height: 58px; } }
.ds-strip-crest { width: 26px; height: 26px; object-fit: contain; flex: none; }
.ds-strip-k { font-family: var(--font-shout); font-style: italic; font-weight: 800; font-size: 20px; text-transform: uppercase; color: #fff; flex: none; }
.ds-strip-n { font-weight: 800; font-size: 16px; color: #fff; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
@media (min-width: 1024px) { .ds-strip-k { font-size: 26px; } .ds-strip-n { font-size: 20px; } .ds-strip-crest { width: 34px; height: 34px; } }
.ds-strip-enter-active { transition: transform .45s cubic-bezier(.16, 1, .3, 1), opacity .3s; }
.ds-strip-enter-from { transform: translateY(100%); opacity: 0; }

.ds-sts { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 1px; background: rgba(255, 255, 255, .06); }
.ds-st { background: #111735; padding: 10px 10px 12px; display: flex; flex-direction: column; align-items: center; gap: 4px; }
.ds-st b { font-family: var(--font-bug, inherit); font-size: 34px; line-height: 1; font-variant-numeric: tabular-nums; font-weight: 800; color: #fff; }
.ds-st > span { font-size: 9.5px; font-weight: 800; letter-spacing: .1em; text-transform: uppercase; color: #cbd5e1; }
@media (min-width: 1024px) { .ds-st { padding: 14px 12px 16px; } .ds-st b { font-size: 44px; } .ds-st > span { font-size: 11px; } }
.ds-bar { display: block; width: 100%; height: 6px; border-radius: 3px; background: rgba(255, 255, 255, .08); overflow: hidden; }
.ds-bar-fill { display: block; height: 100%; border-radius: 3px; transition: width .15s linear; }
.ds-bar-fill.g { background: linear-gradient(90deg, #f59e0b, #fcd34d); }
.ds-bar-fill.a { background: linear-gradient(90deg, #38bdf8, #7dd3fc); }
.ds-bar-fill.p { background: linear-gradient(90deg, #a78bfa, #c4b5fd); }

.ds-side { display: flex; flex-direction: column; gap: 10px; min-width: 0; }
.ds-ask { margin: 2px 0 0; text-align: center; font-size: 11px; font-weight: 800; letter-spacing: .12em; text-transform: uppercase; color: #9aa3c0; }
@media (min-width: 1024px) { .ds-ask { font-family: var(--font-shout); font-style: italic; font-size: 26px; letter-spacing: 0; text-transform: none; color: #fff; text-align: left; } }
.ds-hint {
  align-self: center; font-size: 12.5px; font-weight: 700; padding: 4px 12px; border-radius: 999px;
  background: rgba(74, 222, 128, .18); color: #bbf7d0;
}
.ds-hint-enter-active, .ds-hint-leave-active { transition: opacity .2s ease; }
.ds-hint-enter-from, .ds-hint-leave-to { opacity: 0; }

.ds-ops { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
@media (min-width: 1024px) { .ds-ops { flex: 1; gap: 14px; grid-auto-rows: 1fr; } }
.ds-op {
  position: relative; height: 126px; border-radius: 18px; overflow: hidden; padding: 0; cursor: pointer; color: #fff; text-align: left;
  background: radial-gradient(75% 65% at 50% 30%, #2a3470, #0c1230);
  border: 2px solid rgba(255, 255, 255, .1);
  animation: ds-deal .45s cubic-bezier(.22, 1.2, .36, 1) both; animation-delay: var(--d, 0ms);
  transition: border-color .2s, opacity .35s, transform .2s, filter .35s;
}
@media (min-width: 1024px) { .ds-op { height: auto; min-height: 150px; } }
@keyframes ds-deal { from { opacity: 0; transform: translateY(14px) scale(.94); } }
.ds-op:hover:not(:disabled) { border-color: rgba(252, 211, 77, .6); transform: translateY(-2px); }
.ds-op:active:not(:disabled) { transform: scale(.97); }
.ds-op:focus-visible { outline: 3px solid #fcd34d; outline-offset: 2px; }
.ds-op:disabled { cursor: default; }
.ds-op-ph { position: absolute; left: 50%; bottom: 28px; height: calc(100% - 36px); width: auto; max-width: 80%; transform: translateX(-50%); object-fit: contain; object-position: bottom; user-select: none; }
.ds-op-foot {
  position: absolute; left: 0; right: 0; bottom: 0; padding: 18px 10px 8px; display: flex; align-items: center; gap: 6px;
  background: linear-gradient(transparent, rgba(0, 0, 0, .88));
}
.ds-op-crest { width: 20px; height: 20px; object-fit: contain; flex: none; }
.ds-op-name { font-family: var(--font-display, inherit); font-weight: 800; font-size: 15px; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
@media (min-width: 1024px) { .ds-op-name { font-size: 18px; } .ds-op-crest { width: 26px; height: 26px; } }
.ds-op-check { position: absolute; right: 8px; top: 8px; width: 30px; height: 30px; border-radius: 50%; display: grid; place-items: center; background: #16a34a; color: #fff; box-shadow: 0 4px 12px rgba(0,0,0,.4); animation: ds-pop .4s cubic-bezier(.34, 1.56, .64, 1); }
@keyframes ds-pop { from { transform: scale(0); } }
.ds-op.is-ok { border-color: #4ade80; background: radial-gradient(75% 65% at 50% 30%, #166534, #0c1230); }
.ds-op.is-bad { border-color: #ef4444; background: radial-gradient(75% 65% at 50% 30%, #7f1d1d, #0c1230); }
.ds-op.is-dim { opacity: .35; filter: grayscale(.7); }

@media (prefers-reduced-motion: reduce) {
  .ds-q, .ds-op, .ds-sweep, .ds-op-check { animation: none; }
  .ds-sil { transition: none; }
}

.shake { animation: ds-shake 0.38s; }
@keyframes ds-shake {
  20% { transform: translateX(-6px); }
  40% { transform: translateX(5px); }
  60% { transform: translateX(-3px); }
  80% { transform: translateX(2px); }
}
</style>
