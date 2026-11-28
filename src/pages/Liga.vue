<script setup>
/**
 * LIGA SEMANAL (/liga) — mobile-first (375 px).
 *
 *  · Cabecera: escudo de tu división, nombre y cuenta regresiva al cierre (lunes 00:00 ART).
 *  · Escalera de las 6 divisiones (las de arriba, con candado).
 *  · Podio del top 3 y la tabla del grupo con zona de ascenso (verde) y de
 *    descenso (roja), Fichas por puesto y cosméticos de cada jugador.
 *  · Tu fila fija abajo con lo que te falta para subir / salvarte.
 *  · Al entrar después de un cierre: animación con el resultado de la semana anterior.
 *
 * Datos: services/league-week.js (get_my_league). Si la liga no está activa
 * (flag o SQL sin aplicar) se ve la explicación con "Próximamente".
 */
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { RouterLink } from 'vue-router'
import { getAuthUser } from '../services/auth'
import { getMyLeague, markLeagueResultSeen, zoneFor, prizeForRank, DIVISIONS, LEAGUE_ENABLED, nextWeekStart } from '../services/league-week'
import { withCosmetics, shortCountdown, initialOf, publicName } from '../services/social-hub'
import { tap } from '../services/haptics'
import { markCosmeticsSeen } from '../services/cosmetics'
import { loadShellStats } from '../components/shell/shell-state'
import DivisionCrest from '../components/rewards/DivisionCrest.vue'
import LeagueResultOverlay from '../components/rewards/LeagueResultOverlay.vue'
import CosmeticTitle from '../components/rewards/CosmeticTitle.vue'
import UserAvatar from '../components/common/UserAvatar.vue'
import CurrencyIcon from '../components/shop/CurrencyIcon.vue'

const logged = !!getAuthUser()?.id
const loading = ref(true)
const league = ref({ available: false })
const rows = ref([])
const result = ref(null)
const showRules = ref(false)
const now = ref(Date.now())
let tick = 0

const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)
const div = computed(() => league.value.division || DIVISIONS[0])
const tier = computed(() => Number(div.value.tier) || 1)
const endsAt = computed(() => league.value.endsAt || nextWeekStart())
const countdown = computed(() => shortCountdown(endsAt.value, now.value))
const size = computed(() => rows.value.length)
const me = computed(() => rows.value.find(r => r.is_me) || null)
const podium = computed(() => rows.value.length >= 3 ? [rows.value[1], rows.value[0], rows.value[2]] : [])
const listRows = computed(() => (podium.value.length ? rows.value.slice(3) : rows.value))

function zone(r) { return zoneFor(r.rank, size.value, div.value) }
// Dónde va la línea divisoria: después del último que sube y antes del primero que baja.
function lineAfter(r) {
  const z = zone(r)
  const next = rows.value.find(x => x.rank === r.rank + 1)
  if (!next) return ''
  if (z === 'up' && zone(next) !== 'up') return 'up'
  if (z !== 'down' && zone(next) === 'down') return 'down'
  return ''
}

const meLine = computed(() => {
  const m = me.value
  if (!m) return ''
  const z = zone(m)
  const d = div.value
  if (m.rank === 1) return '¡Vas primero! El título es tuyo si lo sostenés.'
  if (z === 'up') return tier.value < 6 ? 'Zona de ascenso: sostenelo hasta el lunes.' : 'Estás en el top de Gloria.'
  if (z === 'down') {
    const safe = rows.value.find(r => r.rank === Math.max(size.value - (d.demote ?? 5), d.promote ?? 5))
    return safe ? `Zona de descenso: sumá ${nf(safe.xp - m.xp + 1)} XP para salvarte.` : 'Zona de descenso: jugá para salir.'
  }
  const target = rows.value.find(r => r.rank === (d.promote ?? 5))
  return tier.value < 6 && target ? `Te faltan ${nf(target.xp - m.xp + 1)} XP para la zona de ascenso.` : 'Jugá para escalar en la tabla.'
})

async function load() {
  loading.value = true
  try {
    const l = await getMyLeague()
    league.value = l
    if (l.available) {
      const base = (l.members || []).map(m => ({ ...m, display_name: publicName(m) }))
      rows.value = base
      rows.value = await withCosmetics(base)
      if (l.lastResult) result.value = l.lastResult
    }
  } catch {
    league.value = { available: false }
  } finally { loading.value = false }
}

function closeResult() {
  const r = result.value
  result.value = null
  if (r?.week_start) markLeagueResultSeen(r.week_start)
  if (r?.prize_cosmetic) markCosmeticsSeen([r.prize_cosmetic]) // ya se vio en la escena del resultado
  loadShellStats(true).catch(() => {})
}

onMounted(() => {
  load()
  tick = setInterval(() => { now.value = Date.now() }, 30000)
})
onUnmounted(() => clearInterval(tick))
</script>

<template>
  <section class="lg max-w-xl mx-auto -mt-4 lg:mt-0 pb-4">
    <div class="lg-glow" :style="{ '--dc': div.c }" aria-hidden="true"></div>

    <!-- Cabecera -->
    <header class="lg-head">
      <RouterLink to="/leaderboards" class="lg-back" aria-label="Volver al ranking" @click="tap">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg>
      </RouterLink>
      <DivisionCrest :division="tier" :size="68" :locked="!league.available && !loading" />
      <div class="flex-1 min-w-0">
        <span class="lg-kicker">LIGA SEMANAL</span>
        <h1 class="lg-h">División {{ div.name }}</h1>
        <span class="lg-ends" :aria-label="`Cierra en ${countdown}`">
          <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" aria-hidden="true"><circle cx="12" cy="13" r="8"/><path d="M12 9v4l3 2"/></svg>
          Cierra en <b class="tabular-nums">{{ countdown }}</b>
        </span>
      </div>
      <button type="button" class="lg-info" aria-label="Cómo funciona la liga" @click="tap(); showRules = true">?</button>
    </header>

    <!-- Escalera de divisiones -->
    <ol class="lg-ladder" aria-label="Divisiones">
      <li v-for="d in DIVISIONS" :key="d.key" class="lg-step" :class="{ on: d.tier === tier, done: league.available && d.tier < tier }">
        <DivisionCrest :division="d.tier" :size="d.tier === tier ? 42 : 32" :glow="d.tier === tier" :locked="d.tier > tier || !league.available" />
        <span class="lg-step-n">{{ d.name }}</span>
      </li>
    </ol>

    <!-- Cargando -->
    <div v-if="loading" class="flex flex-col gap-2 mt-4" aria-busy="true">
      <div class="h-[150px] rounded-3xl bg-white/5 animate-pulse"></div>
      <div v-for="i in 6" :key="i" class="h-[52px] rounded-2xl bg-white/5 animate-pulse"></div>
    </div>

    <!-- Sin cuenta -->
    <div v-else-if="!logged" class="lg-empty">
      <p class="lg-empty-t">Creá tu cuenta para competir</p>
      <p class="lg-empty-s">Cada semana jugás contra 30 rivales de tu nivel. Los 5 primeros suben de división.</p>
      <RouterLink to="/register" class="lg-cta">CREAR CUENTA</RouterLink>
    </div>

    <!-- Liga todavía no activa -->
    <div v-else-if="!league.available" class="lg-empty">
      <span class="lg-soon">PRÓXIMAMENTE</span>
      <p class="lg-empty-t">La liga semanal está por arrancar</p>
      <p class="lg-empty-s">Grupos de 30 jugadores de tu división. Tu XP de la semana son tus puntos. El lunes a las 00:00 se cierra: los 5 primeros suben, los últimos 5 bajan, y el 1.° se lleva un título que no se compra.</p>
      <button type="button" class="lg-ghost" @click="tap(); showRules = true">Ver premios</button>
    </div>

    <!-- Todavía no jugó esta semana -->
    <div v-else-if="!league.joined" class="lg-empty">
      <p class="lg-empty-t">Jugá una partida para entrar a tu grupo</p>
      <p class="lg-empty-s">Con tu primera XP de la semana te ubicamos en un grupo de {{ div.name }} con hasta {{ div.group_size || 30 }} rivales.</p>
      <RouterLink to="/play/points" class="lg-cta" @click="tap">JUGAR</RouterLink>
    </div>

    <!-- Tabla del grupo -->
    <template v-else>
      <div v-if="podium.length" class="lg-podium" aria-label="Podio">
        <RouterLink v-for="(p, i) in podium" :key="p.user_id" :to="'/u/' + p.user_id" class="lg-pod" :class="['pos-' + p.rank, { me: p.is_me }]" :style="{ animationDelay: (i === 1 ? 0 : 120 + i * 60) + 'ms' }">
          <span v-if="p.rank === 1" class="lg-crown" aria-hidden="true">
            <svg viewBox="0 0 24 24" width="22" height="22" fill="currentColor"><path d="M3 8l4.5 4L12 5l4.5 7L21 8l-2 11H5z"/></svg>
          </span>
          <UserAvatar :size="p.rank === 1 ? 60 : 48" :avatar-url="p.avatar_url || ''" :initial="initialOf(p.display_name)"
            :frame-key="p.cos?.frameKey || 'none'" :icon-glyph="p.cos?.iconGlyph || ''" :icon-bg="p.cos?.iconBg || 'emerald'" :glow="false"
            :level="p.cos?.frameLevel ?? null" :streak="p.cos?.dailyStreak || 0" />
          <span class="lg-pod-name">{{ p.is_me ? 'Vos' : p.display_name }}</span>
          <CosmeticTitle v-if="p.cos?.titleText" :text="p.cos.titleText" :rarity="p.cos.titleRarity" :premium="p.cos.titlePremium" :size="9" />
          <span class="lg-pod-xp tabular-nums">{{ nf(p.xp) }} XP</span>
          <span class="lg-pod-base"><span class="lg-pod-rank">{{ p.rank }}</span></span>
        </RouterLink>
      </div>

      <ol class="flex flex-col gap-1.5 mt-3" aria-label="Tabla del grupo">
        <template v-for="(r, i) in listRows" :key="r.user_id">
          <li class="lg-in" :style="{ animationDelay: Math.min(i, 12) * 28 + 'ms' }">
            <RouterLink :to="'/u/' + r.user_id" class="lg-row" :class="['z-' + (zone(r) || 'mid'), { me: r.is_me }]"
              :aria-label="`Puesto ${r.rank}: ${r.is_me ? 'vos' : r.display_name}, ${nf(r.xp)} XP${zone(r) === 'up' ? ', zona de ascenso' : zone(r) === 'down' ? ', zona de descenso' : ''}`">
              <span class="lg-pos">{{ r.rank }}</span>
              <UserAvatar :size="36" :avatar-url="r.avatar_url || ''" :initial="initialOf(r.display_name)"
                :frame-key="r.cos?.frameKey || 'none'" :icon-glyph="r.cos?.iconGlyph || ''" :icon-bg="r.cos?.iconBg || 'emerald'" :glow="false"
                :level="r.cos?.frameLevel ?? null" :streak="r.cos?.dailyStreak || 0" />
              <span class="flex-1 min-w-0 flex flex-col gap-0.5">
                <span class="lg-name truncate">{{ r.is_me ? 'Vos' : r.display_name }}</span>
                <CosmeticTitle v-if="r.cos?.titleText" class="self-start" :text="r.cos.titleText" :rarity="r.cos.titleRarity" :premium="r.cos.titlePremium" :size="9" />
              </span>
              <span class="flex flex-col items-end gap-0.5">
                <span class="lg-xp tabular-nums">{{ nf(r.xp) }} XP</span>
                <span v-if="prizeForRank(r.rank, div) > 0" class="lg-prize"><CurrencyIcon type="fichas" :size="11" />{{ nf(prizeForRank(r.rank, div)) }}</span>
              </span>
            </RouterLink>
          </li>
          <li v-if="lineAfter(r)" class="lg-line" :class="lineAfter(r)" aria-hidden="true">
            <span>{{ lineAfter(r) === 'up' ? '▲ ZONA DE ASCENSO' : '▼ ZONA DE DESCENSO' }}</span>
          </li>
        </template>
      </ol>
      <p v-if="size < 3" class="text-center text-[12px] text-slate-400 mt-3">Tu grupo se va llenando a medida que otros juegan su primera partida de la semana.</p>
    </template>

    <!-- Tu fila fija -->
    <div v-if="me && !loading" class="lg-mebar" role="status">
      <span class="lg-mebar-pos">#{{ me.rank }}</span>
      <span class="flex-1 min-w-0 flex flex-col">
        <strong class="text-sm text-white truncate">Vos · {{ nf(me.xp) }} XP</strong>
        <span class="text-[11px] leading-tight" :class="zone(me) === 'down' ? 'text-rose-200' : zone(me) === 'up' ? 'text-emerald-200' : 'text-blue-200'">{{ meLine }}</span>
      </span>
      <RouterLink to="/play/points" class="lg-play" @click="tap">JUGAR</RouterLink>
    </div>

    <!-- Cómo funciona / premios -->
    <Teleport to="body">
      <div v-if="showRules" class="lg-sheet-bg" @click.self="showRules = false">
        <div class="lg-sheet" role="dialog" aria-modal="true" aria-labelledby="lg-rules-h">
          <span class="lg-grab" aria-hidden="true"></span>
          <h2 id="lg-rules-h" class="font-display font-bold text-xl text-white m-0">Cómo funciona</h2>
          <ul class="lg-rules">
            <li>Con tu primera partida de la semana entrás a un grupo de hasta 30 jugadores de tu división.</li>
            <li>Tus puntos son la XP que sumás de lunes a domingo (hora Argentina).</li>
            <li>El lunes a las 00:00 cierra: <b class="text-emerald-300">los 5 primeros suben</b> y <b class="text-rose-300">los últimos 5 bajan</b> (en Potrero no se baja).</li>
            <li>El 1.° de cada grupo gana un <b class="text-amber-200">título exclusivo</b> de su división.</li>
          </ul>
          <h3 class="font-display font-bold text-base text-white mt-4 mb-2">Fichas por puesto · {{ div.name }}</h3>
          <div class="lg-prizes">
            <span v-for="(p, i) in (div.prize_top || [])" :key="i" class="lg-prize-cell"><b>{{ i + 1 }}.°</b><CurrencyIcon type="fichas" :size="12" />{{ nf(p) }}</span>
            <span v-if="div.prize_rest" class="lg-prize-cell"><b>Resto</b><CurrencyIcon type="fichas" :size="12" />{{ nf(div.prize_rest) }}</span>
            <span v-if="!div.prize_top" class="text-[12px] text-slate-400">Los premios se ven cuando la liga esté activa.</span>
          </div>
          <div v-if="div.champion_cosmetic" class="mt-3 flex items-center gap-2 text-[13px] text-slate-300">
            Premio del 1.°: <CosmeticTitle :text="div.champion_cosmetic.name" :rarity="div.champion_cosmetic.rarity" :size="12" />
          </div>
          <button type="button" class="lg-cta mt-5 w-full" @click="tap(); showRules = false">ENTENDIDO</button>
        </div>
      </div>
    </Teleport>

    <LeagueResultOverlay v-if="result" :result="result" @close="closeResult" />
  </section>
</template>

<style scoped>
.lg { position: relative; }
.lg-glow {
  position: absolute; inset: -40px -24px auto; height: 300px; pointer-events: none; z-index: -1;
  background: radial-gradient(80% 60% at 50% 0%, color-mix(in srgb, var(--dc) 30%, transparent), transparent 70%);
}
.lg-head { display: flex; align-items: center; gap: 10px; padding-top: 4px; }
.lg-back, .lg-info {
  width: 44px; height: 44px; flex-shrink: 0; display: grid; place-items: center; border-radius: 14px;
  color: #e2e8f0; background: rgba(255,255,255,0.06); border: 1px solid rgba(255,255,255,0.08);
}
.lg-info { font-family: var(--font-shout); font-weight: 800; font-size: 20px; }
.lg-kicker { display: block; font-family: var(--font-bug, var(--font-shout)); font-weight: 800; letter-spacing: 1.5px; font-size: 11px; color: #94a3b8; }
.lg-h { margin: 0; font-family: var(--font-display); font-weight: 800; font-size: 22px; line-height: 1.1; color: #fff; }
.lg-ends { display: inline-flex; align-items: center; gap: 4px; margin-top: 3px; font-size: 12px; color: #cbd5e1; }
.lg-ends b { font-family: var(--font-shout); font-size: 14px; color: #fff; }
.lg-ladder {
  display: flex; align-items: flex-end; justify-content: space-between; gap: 2px; margin: 14px -4px 0; padding: 10px 8px 8px;
  border-radius: 18px; background: rgba(255,255,255,0.03); border: 1px solid rgba(255,255,255,0.06);
}
.lg-step { flex: 1; min-width: 0; display: flex; flex-direction: column; align-items: center; gap: 4px; opacity: .8; }
.lg-step.on { opacity: 1; }
.lg-step-n { font-size: 10px; font-weight: 800; color: #64748b; letter-spacing: .3px; white-space: nowrap; }
.lg-step.on .lg-step-n { color: #fff; }
.lg-step.done .lg-step-n { color: #94a3b8; }
.lg-empty {
  margin-top: 14px; padding: 22px 18px; border-radius: 22px; text-align: center;
  background: rgba(255,255,255,0.03); border: 1px solid rgba(255,255,255,0.08); display: flex; flex-direction: column; align-items: center; gap: 8px;
}
.lg-soon { padding: 3px 10px; border-radius: 999px; background: rgba(251,191,36,0.14); color: #fde68a; font-weight: 800; font-size: 11px; letter-spacing: 1px; }
.lg-empty-t { margin: 0; font-family: var(--font-display); font-weight: 800; font-size: 18px; color: #fff; }
.lg-empty-s { margin: 0; font-size: 13px; color: #94a3b8; max-width: 320px; }
.lg-cta {
  margin-top: 6px; min-height: 48px; padding: 0 22px; border-radius: 14px; display: inline-flex; align-items: center; justify-content: center;
  background: linear-gradient(180deg, #fcd34d, #f59e0b); box-shadow: 0 3px 0 #b45309; color: #1c1206;
  font-family: var(--font-shout); font-weight: 800; font-size: 20px; text-decoration: none;
}
.lg-cta:active { transform: translateY(2px); box-shadow: 0 1px 0 #b45309; }
.lg-ghost { min-height: 44px; padding: 0 18px; border-radius: 12px; border: 1px solid rgba(255,255,255,0.15); color: #e2e8f0; font-weight: 700; font-size: 14px; }

/* Podio */
.lg-podium { display: grid; grid-template-columns: 1fr 1.15fr 1fr; align-items: end; gap: 6px; margin-top: 16px; }
.lg-pod {
  position: relative; display: flex; flex-direction: column; align-items: center; gap: 3px; text-decoration: none; min-width: 0;
  animation: lg-rise .5s cubic-bezier(.2,1.1,.4,1) both;
}
.lg-pod-name { max-width: 100%; font-weight: 800; font-size: 13px; color: #fff; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.lg-pod.me .lg-pod-name { color: #93c5fd; }
.lg-pod-xp { font-family: var(--font-display); font-weight: 700; font-size: 12px; color: #cbd5e1; }
.lg-pod-base {
  width: 100%; margin-top: 4px; border-radius: 14px 14px 6px 6px; display: grid; place-items: center;
  background: linear-gradient(180deg, var(--pc), color-mix(in srgb, var(--pc) 25%, #0b1220)); border: 1px solid color-mix(in srgb, var(--pc) 70%, transparent);
}
.lg-pod-rank { font-family: var(--font-shout); font-weight: 800; font-style: italic; font-size: 28px; color: #0b1220; }
.pos-1 { --pc: #fbbf24; } .pos-1 .lg-pod-base { height: 70px; }
.pos-2 { --pc: #cbd5e1; } .pos-2 .lg-pod-base { height: 50px; }
.pos-3 { --pc: #fb923c; } .pos-3 .lg-pod-base { height: 38px; }
.lg-crown { color: #fbbf24; filter: drop-shadow(0 0 8px #fbbf2488); margin-bottom: -2px; animation: lg-bob 2.4s ease-in-out infinite; }

/* Filas */
.lg-row {
  display: flex; align-items: center; gap: 10px; min-height: 54px; padding: 0 12px 0 8px; border-radius: 16px;
  background: rgba(255,255,255,0.03); border: 1px solid rgba(255,255,255,0.07); text-decoration: none; color: #fff;
  border-left-width: 4px; transition: transform .15s ease;
}
.lg-row:active { transform: scale(.985); }
.lg-row.z-up { border-left-color: #10b981; background: linear-gradient(90deg, rgba(16,185,129,0.14), rgba(16,185,129,0.02) 60%); }
.lg-row.z-down { border-left-color: #f43f5e; background: linear-gradient(90deg, rgba(244,63,94,0.14), rgba(244,63,94,0.02) 60%); }
.lg-row.me { border-color: rgba(147,197,253,0.6); box-shadow: inset 0 0 0 1px rgba(147,197,253,0.35); }
.lg-row.me.z-up { border-left-color: #10b981; } .lg-row.me.z-down { border-left-color: #f43f5e; }
.lg-pos { width: 26px; text-align: center; font-family: var(--font-shout); font-weight: 800; font-size: 17px; color: #64748b; flex-shrink: 0; }
.z-up .lg-pos { color: #6ee7b7; } .z-down .lg-pos { color: #fda4af; }
.lg-name { font-weight: 700; font-size: 14px; }
.lg-xp { font-family: var(--font-display); font-weight: 700; font-size: 13px; color: #e2e8f0; white-space: nowrap; }
.lg-prize { display: inline-flex; align-items: center; gap: 3px; font-size: 11px; font-weight: 800; color: #6ee7b7; }
.lg-line { display: flex; align-items: center; gap: 8px; padding: 2px 4px; font-size: 10px; font-weight: 800; letter-spacing: 1px; }
.lg-line::before, .lg-line::after { content: ''; flex: 1; height: 1px; background: currentColor; opacity: .5; }
.lg-line.up { color: #34d399; } .lg-line.down { color: #fb7185; }
.lg-in { animation: lg-in .32s cubic-bezier(.2,.8,.2,1) both; }

/* Tu fila */
.lg-mebar {
  position: sticky; z-index: 20; margin-top: 14px;
  bottom: calc(var(--shell-tabbar-h, 64px) + env(safe-area-inset-bottom, 0px) + 12px);
  border-radius: 18px; padding: 10px 12px; display: flex; align-items: center; gap: 10px;
  background: linear-gradient(90deg, #1e3a8a, #1e40af); border: 1px solid rgba(147,197,253,0.5); box-shadow: 0 -8px 24px rgba(0,0,0,0.5);
}
@media (min-width: 1024px) { .lg-mebar { bottom: 16px; } }
.lg-mebar-pos { font-family: var(--font-shout); font-weight: 800; font-size: 22px; color: #bfdbfe; min-width: 38px; }
.lg-play {
  min-height: 44px; padding: 0 16px; border-radius: 12px; background: linear-gradient(180deg, #fcd34d, #f59e0b);
  box-shadow: 0 3px 0 #b45309; color: #1c1206; display: inline-flex; align-items: center;
  font-family: var(--font-shout); font-weight: 800; font-size: 18px; text-decoration: none;
}

/* Hoja de reglas */
.lg-sheet-bg { position: fixed; inset: 0; z-index: 63; background: rgba(2,6,23,0.7); display: flex; align-items: flex-end; justify-content: center; }
.lg-sheet {
  width: 100%; max-width: 480px; max-height: 88vh; overflow-y: auto; border-radius: 24px 24px 0 0; padding: 10px 18px calc(env(safe-area-inset-bottom, 0px) + 18px);
  background: #0b1220; border: 1px solid rgba(255,255,255,0.1); animation: lg-sheet .28s cubic-bezier(.2,.9,.3,1) both;
}
@media (min-width: 640px) { .lg-sheet-bg { align-items: center; } .lg-sheet { border-radius: 24px; } }
.lg-grab { display: block; width: 40px; height: 4px; border-radius: 99px; background: rgba(255,255,255,0.2); margin: 0 auto 12px; }
.lg-rules { margin: 10px 0 0; padding-left: 18px; display: flex; flex-direction: column; gap: 6px; font-size: 13.5px; color: #cbd5e1; list-style: disc; }
.lg-prizes { display: grid; grid-template-columns: repeat(auto-fill, minmax(92px, 1fr)); gap: 6px; }
.lg-prize-cell { display: flex; align-items: center; gap: 4px; padding: 6px 8px; border-radius: 10px; background: rgba(255,255,255,0.05); font-size: 12px; font-weight: 700; color: #a7f3d0; }
.lg-prize-cell b { color: #fff; min-width: 26px; }

@keyframes lg-in { from { opacity: 0; transform: translateY(6px); } to { opacity: 1; transform: none; } }
@keyframes lg-rise { from { opacity: 0; transform: translateY(24px); } to { opacity: 1; transform: none; } }
@keyframes lg-bob { 50% { transform: translateY(-3px); } }
@keyframes lg-sheet { from { transform: translateY(40px); opacity: 0; } to { transform: none; opacity: 1; } }
@media (prefers-reduced-motion: reduce) {
  .lg-in, .lg-pod, .lg-crown, .lg-sheet { animation: none; }
  .lg-row { transition: none; }
}
</style>
