<script setup>
/**
 * BARRA LATERAL DE ESCRITORIO (≥1024px) — reemplaza la navbar de arriba.
 * Mobile no la monta (App.vue la renderiza sólo con isLg): ahí siguen TopBar + TabBar.
 *  - Mismas secciones y mismo criterio de "activa" que la tab bar (nav-tabs.js).
 *  - Arriba: logo, tu cuenta (avatar + nivel + XP) y billetera (Fichas · Balones → /tienda).
 *  - JUGAR destacado: el mismo disco navy con aro dorado y /iconclaro.png del TabBar.
 *  - Estado activo: una pastilla dorada que se desliza a la sección actual.
 *  - Contraíble a íconos (se recuerda). Contraída, el nombre de cada sección
 *    aparece al pasar el mouse Y al enfocar con teclado (y siempre está como
 *    nombre accesible): nada queda sólo en hover.
 *  - Teclado: Tab normal, ↑/↓ (e Inicio/Fin) para moverse entre accesos,
 *    Ctrl/⌘+K abre el buscador, Esc lo cierra.
 * No usa la etiqueta <nav> a propósito: GameShell mide el primer <nav> del
 * documento como "navbar de arriba" para calcular el alto del juego.
 */
import { computed, ref, watch, nextTick, onMounted, onBeforeUnmount } from 'vue'
import { useRoute, useRouter, RouterLink } from 'vue-router'
import { NAV_TABS, isTabActive, tabTarget } from './nav-tabs'
import { desktopNav, toggleNavCollapsed } from './desktop-nav'
import { shellState, loadShellStats, openSettings, tapHaptic } from './shell-state'
import { getUnclaimedCount, notificationsState } from '../../stores/notifications'
import { getTierForLevel } from '../../services/tiers'
import { displayNameFor } from '../../services/auth'
import UserAvatar from '../common/UserAvatar.vue'
import CurrencyIcon from '../shop/CurrencyIcon.vue'
import DesktopSearch from './DesktopSearch.vue'

const route = useRoute()
const router = useRouter()

const collapsed = computed(() => desktopNav.collapsed)
const logged = computed(() => !!shellState.user?.id)
const s = computed(() => shellState.stats)
const tier = computed(() => getTierForLevel(s.value.level))
const name = computed(() => displayNameFor(shellState.user) || 'Tu cuenta')
const initial = computed(() => (displayNameFor(shellState.user).trim()[0] || '?').toUpperCase())
const rewardCount = computed(() => getUnclaimedCount())
const newCount = computed(() => notificationsState.albumNew.length)
const notifCount = computed(() => shellState.notifCount || 0)

const PLAY = NAV_TABS.find(t => t.center)
const ITEMS = NAV_TABS.filter(t => !t.center)
const isActive = (t) => isTabActive(t, route.path)
const playActive = computed(() => isActive(PLAY))
const playTo = computed(() => tabTarget(PLAY, !!shellState.user?.id))

function compact(n) {
  const v = Number(n) || 0
  if (v >= 100000) return Math.round(v / 1000) + 'k'
  if (v >= 10000) return (v / 1000).toFixed(1).replace('.0', '') + 'k'
  return v.toLocaleString('es-AR')
}
const badgeText = (n) => (n > 9 ? '9+' : String(n))

// Tocar la sección en la que ya estás: volver arriba (igual que la tab bar)
function onNav(e, to) {
  tapHaptic()
  if (route.path === to) { e.preventDefault(); window.scrollTo({ top: 0, behavior: 'smooth' }) }
}

// ── Pastilla dorada que se desliza a la sección activa ──
const listEl = ref(null)
const itemEls = ref({})
const indicator = ref({ y: 0, h: 0, visible: false })
function setItemEl(key, el) { if (el) itemEls.value[key] = el.$el || el }
function placeIndicator() {
  const active = ITEMS.find(isActive)
  const el = active && itemEls.value[active.key]
  if (!el) { indicator.value = { ...indicator.value, visible: false }; return }
  indicator.value = { y: el.offsetTop, h: el.offsetHeight, visible: true }
}
watch(() => route.path, () => nextTick(placeIndicator))
// Al contraer/expandir cambia el alto de los ítems: re-medir cuando termina la transición
watch(collapsed, () => { nextTick(placeIndicator); setTimeout(placeIndicator, 320) })

// ── Teclado: ↑/↓/Inicio/Fin entre accesos de la barra ──
const rootEl = ref(null)
function onKeyNav(e) {
  if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(e.key)) return
  const t = e.target
  if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA')) return
  const els = [...(rootEl.value?.querySelectorAll('[data-dsb-focus]') || [])]
  const i = els.indexOf(document.activeElement)
  if (i < 0) return
  e.preventDefault()
  let n = i
  if (e.key === 'ArrowDown') n = (i + 1) % els.length
  else if (e.key === 'ArrowUp') n = (i - 1 + els.length) % els.length
  else if (e.key === 'Home') n = 0
  else n = els.length - 1
  els[n]?.focus()
}

// ── Buscador ──
const searchBtn = ref(null)
function openSearch() { desktopNav.searchOpen = true }
function closeSearch({ restoreFocus = true } = {}) {
  desktopNav.searchOpen = false
  if (restoreFocus) nextTick(() => searchBtn.value?.focus())
}
function onGlobalKey(e) {
  if ((e.ctrlKey || e.metaKey) && (e.key === 'k' || e.key === 'K')) {
    e.preventDefault()
    desktopNav.searchOpen ? closeSearch() : openSearch()
  }
}

function onAccount() { tapHaptic(); openSettings() }

// Billetera/nivel: la TopBar no se monta en juegos, así que la barra también refresca.
watch(() => shellState.user?.id, (id) => { if (id) loadShellStats(false) }, { immediate: true })
watch(() => route.path, (to, from) => {
  if (!logged.value) return
  const force = !!from && (from.startsWith('/tienda') || from.startsWith('/games/') || from.startsWith('/rewards'))
  loadShellStats(force)
})

let ro = null
onMounted(() => {
  nextTick(placeIndicator)
  window.addEventListener('keydown', onGlobalKey)
  // El alto de los ítems puede cambiar cuando cargan fuentes / la billetera
  if (typeof ResizeObserver !== 'undefined' && listEl.value) {
    ro = new ResizeObserver(() => placeIndicator())
    ro.observe(listEl.value)
  }
})
onBeforeUnmount(() => {
  window.removeEventListener('keydown', onGlobalKey)
  ro?.disconnect()
})
</script>

<template>
  <aside ref="rootEl" class="dsb" :class="{ 'is-collapsed': collapsed }" aria-label="Barra lateral de FULVO" @keydown="onKeyNav">
    <!-- Logo + contraer -->
    <div class="dsb-head">
      <RouterLink to="/" class="dsb-logo dsb-focusable" data-dsb-focus aria-label="FULVO, ir al inicio" @click="onNav($event, '/')">
        <img src="/iconclaro.png" alt="" aria-hidden="true" width="27" height="36" class="dsb-logo-img" />
        <span class="dsb-wordmark" aria-hidden="true">FULVO</span>
      </RouterLink>
      <button type="button" class="dsb-collapse dsb-focusable" data-dsb-focus
        :aria-expanded="!collapsed ? 'true' : 'false'" aria-controls="dsb-main"
        :aria-label="collapsed ? 'Expandir la barra lateral' : 'Contraer la barra lateral'"
        @click="toggleNavCollapsed">
        <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <path d="M15 6l-6 6 6 6" />
        </svg>
        <span class="dsb-tip" aria-hidden="true">{{ collapsed ? 'Expandir' : 'Contraer' }}</span>
      </button>
    </div>

    <div id="dsb-main" class="dsb-body">
      <!-- Tu cuenta -->
      <template v-if="logged">
        <button type="button" class="dsb-account dsb-focusable" data-dsb-focus data-avatar-anchor
          :aria-label="`${name}, nivel ${s.level}${notifCount ? `, ${notifCount} notificaciones nuevas` : ''}: abrir tu cuenta y ajustes`"
          @click="onAccount">
          <span class="relative shrink-0">
            <UserAvatar :size="40" :glow="false" :avatar-url="shellState.user?.avatar_url || ''" :initial="initial"
              :frame-key="shellState.equipped.frameKey" :icon-glyph="shellState.equipped.iconGlyph" :icon-bg="shellState.equipped.iconBg" :frame-premium="shellState.equipped.framePremium"
              :level="Number(s.level) || null" :streak="Number(s.streak) || 0" />
            <span v-if="notifCount > 0" class="dsb-dot" aria-hidden="true"></span>
          </span>
          <span class="dsb-account-info" aria-hidden="true">
            <span class="dsb-account-name">{{ name }}</span>
            <span class="dsb-account-lvl" data-reward-anchor="xp">
              <img v-if="tier?.image" :src="tier.image" alt="" width="16" height="19" class="w-4 h-[19px] shrink-0" />
              <span class="tabular-nums">Nv {{ s.level }}</span>
              <span class="dsb-xp"><span class="dsb-xp-fill" :style="{ width: (s.levelPct || 0) + '%' }"></span></span>
            </span>
          </span>
          <span class="dsb-tip" aria-hidden="true">Tu cuenta · Nv {{ s.level }}</span>
        </button>

        <RouterLink to="/tienda" class="dsb-wallet dsb-focusable" data-dsb-focus data-reward-anchor="fichas"
          :aria-label="`${s.fichas} Fichas y ${s.balones} Balones de Oro: ir a la tienda`" @click="onNav($event, '/tienda')">
          <span class="dsb-coin"><CurrencyIcon type="fichas" :size="18" /><span class="tabular-nums">{{ s.loaded ? compact(s.fichas) : '–' }}</span></span>
          <span class="dsb-coin text-amber-200"><CurrencyIcon type="balones" :size="18" /><span class="tabular-nums">{{ s.loaded ? compact(s.balones) : '–' }}</span></span>
        </RouterLink>
      </template>
      <template v-else>
        <RouterLink to="/login" class="dsb-login dsb-focusable" data-dsb-focus aria-label="Entrar a tu cuenta">
          <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 3h4a2 2 0 012 2v14a2 2 0 01-2 2h-4M10 17l5-5-5-5M15 12H3"/></svg>
          <span class="dsb-label">Entrar</span>
          <span class="dsb-tip" aria-hidden="true">Entrar</span>
        </RouterLink>
        <RouterLink v-if="!collapsed" to="/register" class="dsb-register dsb-focusable" data-dsb-focus>Creá tu cuenta gratis</RouterLink>
      </template>

      <!-- JUGAR destacado (mismo disco que el TabBar) -->
      <RouterLink :to="playTo" class="dsb-play dsb-focusable" data-dsb-focus :class="{ 'is-active': playActive }"
        :aria-current="playActive ? 'page' : undefined" aria-label="Jugar" @click="onNav($event, playTo)">
        <span class="dsb-play-disc">
          <img class="dsb-play-logo" src="/iconclaro.png" alt="" aria-hidden="true" width="27" height="36" />
        </span>
        <span class="dsb-play-label" aria-hidden="true">JUGAR</span>
        <span class="dsb-tip" aria-hidden="true">Jugar</span>
      </RouterLink>

      <!-- Secciones -->
      <div role="navigation" aria-label="Navegación principal">
        <ul ref="listEl" class="dsb-list">
          <li class="dsb-indicator" :class="{ 'is-on': indicator.visible }" role="presentation"
            :style="{ transform: `translateY(${indicator.y}px)`, height: indicator.h + 'px' }" aria-hidden="true"></li>
          <li v-for="t in ITEMS" :key="t.key">
            <RouterLink :ref="(el) => setItemEl(t.key, el)" :to="t.to" class="dsb-item dsb-focusable" data-dsb-focus
              :class="{ 'is-active': isActive(t) }" :aria-current="isActive(t) ? 'page' : undefined"
              @click="onNav($event, t.to)">
              <span class="dsb-icon">
                <svg v-if="t.key === 'tienda'" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 9l1.2-4.2A1 1 0 016.2 4h11.6a1 1 0 011 .8L20 9"/><path d="M4 9h16v1.5a2.5 2.5 0 01-4 2 2.5 2.5 0 01-4 0 2.5 2.5 0 01-4 0 2.5 2.5 0 01-4-2z"/><path d="M5.5 13v6.5a.5.5 0 00.5.5h12a.5.5 0 00.5-.5V13"/><path d="M10 20v-4h4v4"/></svg>
                <svg v-else-if="t.key === 'coleccion'" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="6" width="12" height="15" rx="2"/><path d="M8 3h11a2 2 0 012 2v13"/><path d="M9 11.5l1 2 2.2.3-1.6 1.5.4 2.2L9 16.4l-2 1.1.4-2.2-1.6-1.5 2.2-.3z"/></svg>
                <svg v-else-if="t.key === 'pase'" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 12v9H4v-9"/><path d="M2 7h20v5H2z"/><path d="M12 21V7"/><path d="M12 7H7.5a2.5 2.5 0 010-5C11 2 12 7 12 7z"/><path d="M12 7h4.5a2.5 2.5 0 000-5C13 2 12 7 12 7z"/></svg>
                <svg v-else viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="9" cy="8" r="3.2"/><path d="M3 20c0-3.3 2.7-5.5 6-5.5s6 2.2 6 5.5"/><circle cx="17" cy="9" r="2.4"/><path d="M16 14.6c2.8.2 5 2 5 4.9"/></svg>
                <span v-if="collapsed && t.key === 'coleccion' && newCount > 0" class="dsb-pip" aria-hidden="true"></span>
                <span v-if="collapsed && t.key === 'pase' && rewardCount > 0" class="dsb-pip dsb-pip--green" aria-hidden="true"></span>
              </span>
              <span class="dsb-label">{{ t.label }}</span>
              <span v-if="t.key === 'coleccion' && newCount > 0" class="dsb-new" :aria-label="`${newCount} piezas nuevas`">NUEVO</span>
              <span v-if="t.key === 'pase' && rewardCount > 0" class="dsb-badge dsb-badge--green" :aria-label="`${rewardCount} recompensas para reclamar`">{{ badgeText(rewardCount) }}</span>
              <span class="dsb-tip" aria-hidden="true">{{ t.label }}</span>
            </RouterLink>
          </li>
        </ul>
      </div>

      <div class="dsb-sep" aria-hidden="true"></div>

      <!-- Accesos secundarios -->
      <ul class="dsb-list">
        <li>
          <button ref="searchBtn" type="button" class="dsb-item dsb-focusable" data-dsb-focus
            :class="{ 'is-pressed': desktopNav.searchOpen }" :aria-expanded="desktopNav.searchOpen ? 'true' : 'false'" aria-haspopup="dialog"
            aria-keyshortcuts="Control+K" @click="desktopNav.searchOpen ? closeSearch() : openSearch()">
            <span class="dsb-icon"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/></svg></span>
            <span class="dsb-label">Buscar</span>
            <kbd class="dsb-kbd" aria-hidden="true">Ctrl K</kbd>
            <span class="dsb-tip" aria-hidden="true">Buscar · Ctrl K</span>
          </button>
        </li>
        <li v-if="logged">
          <RouterLink to="/notifications" class="dsb-item dsb-focusable" data-dsb-focus
            :class="{ 'is-active-soft': route.path === '/notifications' }" :aria-current="route.path === '/notifications' ? 'page' : undefined"
            @click="onNav($event, '/notifications')">
            <span class="dsb-icon">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 16V11a6 6 0 0112 0v5l2 2H4zM10 21h4"/></svg>
              <span v-if="collapsed && notifCount > 0" class="dsb-pip" aria-hidden="true"></span>
            </span>
            <span class="dsb-label">Notificaciones</span>
            <span v-if="notifCount > 0" :key="'nb' + notifCount" class="dsb-badge fv-bump" :aria-label="`${notifCount} nuevas`">{{ badgeText(notifCount) }}</span>
            <span class="dsb-tip" aria-hidden="true">Notificaciones</span>
          </RouterLink>
        </li>
      </ul>

      <!-- Abajo: Premium + ajustes -->
      <div class="dsb-foot">
        <RouterLink to="/pricing" class="dsb-premium dsb-focusable" data-dsb-focus aria-label="FULVO PRO: ver planes" @click="onNav($event, '/pricing')">
          <svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor" aria-hidden="true"><path d="M3 7l4.5 3L12 4l4.5 6L21 7l-1.7 11H4.7L3 7z"/></svg>
          <span class="dsb-label">Hacete PRO</span>
          <span class="dsb-tip" aria-hidden="true">Hacete PRO</span>
        </RouterLink>
        <button v-if="logged" type="button" class="dsb-item dsb-focusable" data-dsb-focus @click="onAccount">
          <span class="dsb-icon"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 00.3 1.8l.1.1a2 2 0 11-2.8 2.8l-.1-.1a1.7 1.7 0 00-1.8-.3 1.7 1.7 0 00-1 1.5V21a2 2 0 11-4 0v-.1a1.7 1.7 0 00-1.1-1.5 1.7 1.7 0 00-1.8.3l-.1.1a2 2 0 11-2.8-2.8l.1-.1a1.7 1.7 0 00.3-1.8 1.7 1.7 0 00-1.5-1H3a2 2 0 110-4h.1a1.7 1.7 0 001.5-1.1 1.7 1.7 0 00-.3-1.8l-.1-.1a2 2 0 112.8-2.8l.1.1a1.7 1.7 0 001.8.3H9a1.7 1.7 0 001-1.5V3a2 2 0 114 0v.1a1.7 1.7 0 001 1.5 1.7 1.7 0 001.8-.3l.1-.1a2 2 0 112.8 2.8l-.1.1a1.7 1.7 0 00-.3 1.8V9a1.7 1.7 0 001.5 1H21a2 2 0 110 4h-.1a1.7 1.7 0 00-1.5 1z"/></svg></span>
            <span class="dsb-label">Ajustes</span>
            <span class="dsb-tip" aria-hidden="true">Ajustes</span>
          </button>
      </div>
    </div>

    <DesktopSearch v-if="desktopNav.searchOpen" @close="closeSearch" />
  </aside>
</template>

<style scoped>
.dsb {
  position: fixed; top: 0; left: 0; bottom: 0; z-index: 46;
  width: 248px; display: flex; flex-direction: column;
  padding: 14px 12px 14px;
  background: linear-gradient(180deg, rgba(15,23,42,.97), rgba(7,10,26,.99));
  border-right: 1px solid rgba(251,191,36,.14);
  box-shadow: 10px 0 30px rgba(0,0,0,.35);
  transition: width .28s cubic-bezier(.16, 1, .3, 1), padding .28s ease;
}
.dsb.is-collapsed { width: 84px; padding-left: 10px; padding-right: 10px; }

.dsb-head { display: flex; align-items: center; gap: 6px; min-height: 48px; margin-bottom: 10px; }
.is-collapsed .dsb-head { flex-direction: column; gap: 4px; }
.dsb-logo { display: flex; align-items: center; gap: 10px; min-height: 44px; padding: 0 6px; border-radius: 12px; flex: 1; min-width: 0; }
.is-collapsed .dsb-logo { flex: none; justify-content: center; width: 100%; padding: 0; }
.dsb-logo-img { height: 34px; width: auto; flex: none; }
.dsb-wordmark { font-family: var(--font-shout, var(--font-display)); font-weight: 800; font-style: italic; font-size: 24px; letter-spacing: .04em; color: #fff; line-height: 1; white-space: nowrap; }
.is-collapsed .dsb-wordmark { display: none; }
.dsb-collapse {
  position: relative; flex: none; width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center;
  color: #94a3b8; transition: background-color .15s ease, color .15s ease;
}
.dsb-collapse:hover { background: rgba(255,255,255,.06); color: #fff; }
.dsb-collapse svg { transition: transform .28s cubic-bezier(.16, 1, .3, 1); }
.is-collapsed .dsb-collapse svg { transform: rotate(180deg); }

.dsb-body { flex: 1; min-height: 0; display: flex; flex-direction: column; gap: 8px; overflow-y: auto; overflow-x: hidden; scrollbar-width: none; margin: 0 -4px; padding: 2px 4px; }
.dsb-body::-webkit-scrollbar { display: none; }

/* Foco visible para teclado en todo lo de la barra */
.dsb-focusable:focus-visible { outline: 2px solid #fbbf24; outline-offset: 2px; }

/* Tu cuenta */
.dsb-account {
  position: relative; display: flex; align-items: center; gap: 10px; width: 100%; min-height: 56px; padding: 8px; border-radius: 16px; text-align: left;
  background: rgba(255,255,255,.04); border: 1px solid rgba(255,255,255,.08); transition: background-color .15s ease, border-color .15s ease;
}
.dsb-account:hover { background: rgba(255,255,255,.07); border-color: rgba(255,255,255,.14); }
.is-collapsed .dsb-account { justify-content: center; padding: 8px 0; background: transparent; border-color: transparent; }
.dsb-account-info { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 4px; }
.is-collapsed .dsb-account-info { display: none; }
.dsb-account-name { font-family: var(--font-display); font-weight: 700; font-size: 14px; color: #fff; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.dsb-account-lvl { display: flex; align-items: center; gap: 6px; font-family: var(--font-display); font-weight: 700; font-size: 12px; color: #cbd5e1; }
.dsb-xp { flex: 1; height: 6px; border-radius: 999px; background: rgba(255,255,255,.1); overflow: hidden; display: block; }
.dsb-xp-fill { display: block; height: 100%; border-radius: 999px; background: linear-gradient(90deg, #34d399, #22d3ee, #818cf8); transition: width .7s ease; }
.dsb-dot { position: absolute; top: 0; right: 0; width: 10px; height: 10px; border-radius: 50%; background: #f43f5e; box-shadow: 0 0 0 2px #0b1220; }

.dsb-wallet {
  display: flex; align-items: center; justify-content: space-between; gap: 8px; min-height: 44px; padding: 0 12px; border-radius: 999px;
  font-family: var(--font-display); font-weight: 700; font-size: 14px; color: #e2e8f0;
  background: rgba(255,255,255,.05); border: 1px solid rgba(255,255,255,.08); transition: background-color .15s ease, transform .12s ease;
}
.dsb-wallet:hover { background: rgba(255,255,255,.09); }
.dsb-wallet:active { transform: scale(.97); }
.dsb-coin { display: inline-flex; align-items: center; gap: 5px; }
.is-collapsed .dsb-wallet { flex-direction: column; justify-content: center; gap: 2px; padding: 6px 0; border-radius: 14px; font-size: 12px; }

.dsb-login {
  position: relative; display: flex; align-items: center; justify-content: center; gap: 8px; min-height: 48px; border-radius: 999px;
  font-weight: 800; font-size: 15px; color: #0f172a; background: linear-gradient(180deg, #fcd34d, #f59e0b); box-shadow: 0 8px 20px rgba(245,158,11,.25);
  transition: filter .15s ease, transform .12s ease;
}
.dsb-login .dsb-label { flex: none; }
.dsb-login:hover { filter: brightness(1.06); }
.dsb-login:active { transform: scale(.97); }
.dsb-register { display: flex; align-items: center; justify-content: center; min-height: 44px; font-size: 13px; font-weight: 700; color: #fcd34d; border-radius: 12px; }
.dsb-register:hover { text-decoration: underline; text-underline-offset: 3px; }

/* JUGAR: disco navy con aro dorado (idéntico al TabBar) */
.dsb-play {
  position: relative; display: flex; align-items: center; gap: 12px; min-height: 72px; padding: 7px 10px; margin: 4px 0;
  border-radius: 999px; background: linear-gradient(90deg, rgba(251,191,36,.16), rgba(251,191,36,.04));
  border: 1px solid rgba(251,191,36,.35); transition: border-color .2s ease, background-color .2s ease, transform .25s cubic-bezier(.34, 1.56, .64, 1);
}
.dsb-play:hover { border-color: rgba(251,191,36,.6); }
.dsb-play:active { transform: scale(.97); }
.is-collapsed .dsb-play { justify-content: center; padding: 6px 0; background: transparent; border-color: transparent; }
.dsb-play-disc {
  flex: none; box-sizing: border-box; width: 58px; height: 58px; aspect-ratio: 1 / 1; border-radius: 50%; display: grid; place-items: center;
  background: radial-gradient(circle at 50% 30%, #1e3a5f 0%, #0b1220 75%);
  border: 2px solid #fbbf24;
  box-shadow: 0 0 0 3px #0b1220, 0 0 16px rgba(251,191,36,.3), 0 6px 16px rgba(0,0,0,.45);
  transition: box-shadow .3s ease, transform .3s cubic-bezier(.34, 1.56, .64, 1);
}
.dsb-play:hover .dsb-play-disc { transform: scale(1.05); }
.dsb-play.is-active .dsb-play-disc { box-shadow: 0 0 0 3px #0b1220, 0 0 24px rgba(251,191,36,.6), 0 6px 16px rgba(0,0,0,.45); }
.dsb-play-logo { height: 36px; width: auto; display: block; margin-top: -2px; }
.dsb-play-label { font-family: var(--font-shout, var(--font-display)); font-weight: 800; font-style: italic; font-size: 24px; letter-spacing: .05em; color: #fde68a; line-height: 1; }
.dsb-play.is-active .dsb-play-label { color: #fcd34d; text-shadow: 0 0 14px rgba(251,191,36,.45); }
.is-collapsed .dsb-play-label { display: none; }

/* Secciones */
.dsb-list { position: relative; display: flex; flex-direction: column; gap: 2px; }
.dsb-indicator {
  position: absolute; left: 0; right: 0; top: 0; border-radius: 14px; pointer-events: none; opacity: 0;
  background: linear-gradient(90deg, rgba(251,191,36,.2), rgba(251,191,36,.06));
  box-shadow: inset 3px 0 0 #fbbf24;
  transition: transform .38s cubic-bezier(.34, 1.4, .64, 1), height .2s ease, opacity .2s ease;
}
.dsb-indicator.is-on { opacity: 1; }
.dsb-item {
  position: relative; z-index: 1; display: flex; align-items: center; gap: 12px; width: 100%; min-height: 46px; padding: 0 12px; border-radius: 14px;
  font-weight: 700; font-size: 14.5px; color: #94a3b8; text-align: left;
  transition: color .2s ease, background-color .15s ease;
}
.dsb-item:hover { color: #e2e8f0; background: rgba(255,255,255,.04); }
.dsb-item.is-active { color: #fcd34d; background: transparent; }
.dsb-item.is-active-soft, .dsb-item.is-pressed { color: #fcd34d; background: rgba(255,255,255,.05); }
.is-collapsed .dsb-item { justify-content: center; padding: 0; gap: 0; }
.dsb-icon { position: relative; flex: none; width: 24px; height: 24px; display: block; transition: transform .3s cubic-bezier(.34, 1.56, .64, 1), filter .3s ease; }
.dsb-icon > svg { width: 24px; height: 24px; display: block; }
.dsb-item.is-active .dsb-icon { transform: scale(1.1); filter: drop-shadow(0 0 8px rgba(251,191,36,.55)); }
.dsb-label { flex: 1; min-width: 0; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
/* Contraída: el texto queda para lectores de pantalla (nombre accesible) */
.is-collapsed .dsb-label { position: absolute; width: 1px; height: 1px; padding: 0; margin: -1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; border: 0; }
.dsb-badge {
  flex: none; min-width: 20px; height: 20px; padding: 0 6px; border-radius: 999px; display: grid; place-items: center;
  font-size: 11px; font-weight: 800; color: #fff; background: #f43f5e; animation: dsb-pop .4s cubic-bezier(.34, 1.56, .64, 1);
}
.dsb-badge--green { background: #10b981; }
.dsb-new { flex: none; padding: 2px 6px; border-radius: 6px; background: #f43f5e; color: #fff; font-family: var(--font-bug, inherit); font-weight: 800; font-size: 10px; letter-spacing: .06em; line-height: 1.2; animation: dsb-pop .4s cubic-bezier(.34, 1.56, .64, 1); }
.is-collapsed .dsb-badge, .is-collapsed .dsb-new, .is-collapsed .dsb-kbd { display: none; }
.dsb-pip { position: absolute; top: -3px; right: -4px; width: 10px; height: 10px; border-radius: 50%; background: #f43f5e; box-shadow: 0 0 0 2px #0b1220; }
.dsb-pip--green { background: #10b981; }
.dsb-kbd { flex: none; font-family: inherit; font-size: 10.5px; font-weight: 700; color: #64748b; padding: 2px 6px; border-radius: 6px; border: 1px solid rgba(255,255,255,.1); }

.dsb-sep { height: 1px; margin: 4px 8px; background: rgba(255,255,255,.07); flex: none; }

.dsb-foot { margin-top: auto; padding-top: 8px; display: flex; flex-direction: column; gap: 4px; }
.dsb-premium {
  position: relative; display: flex; align-items: center; gap: 10px; min-height: 46px; padding: 0 12px; border-radius: 14px;
  font-weight: 800; font-size: 14px; color: #fde68a;
  background: linear-gradient(110deg, rgba(251,191,36,.18), rgba(168,85,247,.14) 75%); border: 1px solid rgba(251,191,36,.35);
  transition: border-color .15s ease, filter .15s ease;
}
.dsb-premium:hover { border-color: rgba(251,191,36,.6); filter: brightness(1.08); }
.is-collapsed .dsb-premium { justify-content: center; padding: 0; }

/* Tooltip: sólo con la barra contraída; aparece con hover Y con foco de teclado */
.dsb-tip {
  position: absolute; left: calc(100% + 14px); top: 50%; z-index: 5; transform: translate(-4px, -50%); opacity: 0; pointer-events: none;
  padding: 6px 10px; border-radius: 8px; white-space: nowrap; font-size: 12.5px; font-weight: 700; font-style: normal; color: #f8fafc;
  background: #111a2e; border: 1px solid rgba(255,255,255,.12); box-shadow: 0 8px 20px rgba(0,0,0,.45);
  transition: opacity .15s ease, transform .15s ease; display: none;
}
.is-collapsed .dsb-tip { display: block; }
.is-collapsed .dsb-focusable:hover .dsb-tip, .is-collapsed .dsb-focusable:focus-visible .dsb-tip { opacity: 1; transform: translate(0, -50%); }
/* Fuera de la barra para que el overflow del cuerpo no lo recorte */
.is-collapsed .dsb-body { overflow: visible; }

@keyframes dsb-pop { from { transform: scale(0); } to { transform: scale(1); } }

@media (prefers-reduced-motion: reduce) {
  .dsb, .dsb-collapse svg, .dsb-indicator, .dsb-item, .dsb-icon, .dsb-play, .dsb-play-disc, .dsb-tip, .dsb-xp-fill { transition: none; }
  .dsb-item.is-active .dsb-icon, .dsb-play:hover .dsb-play-disc { transform: none; }
  .dsb-badge, .dsb-new { animation: none; }
}
</style>
