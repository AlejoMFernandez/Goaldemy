<script setup>
/**
 * BUSCADOR DE ESCRITORIO — panel que se abre al lado de la barra lateral
 * (botón "Buscar" o Ctrl/⌘+K). Misma búsqueda que la navbar vieja
 * (services/global-search.js + GlobalSearchResults).
 * Esc o click afuera lo cierran; el foco vuelve al botón "Buscar".
 */
import { ref, onMounted, onBeforeUnmount, nextTick } from 'vue'
import { useRouter } from 'vue-router'
import { searchAll, competitionRoute } from '../../services/global-search'
import { getEquippedCosmeticsBatch } from '../../services/cosmetics'
import { shellState } from './shell-state'
import GlobalSearchResults from '../GlobalSearchResults.vue'

const emit = defineEmits(['close'])
const router = useRouter()
const panel = ref(null)
const input = ref(null)
const q = ref('')
const searching = ref(false)
const results = ref({ users: [], players: [], teams: [], competitions: [] })
const resultCos = ref({})
let timer = null
let seq = 0

function onInput() {
  clearTimeout(timer)
  const term = q.value.trim()
  if (term.length < 2) { results.value = { users: [], players: [], teams: [], competitions: [] }; searching.value = false; return }
  searching.value = true
  timer = setTimeout(async () => {
    const my = ++seq
    try {
      const res = await searchAll(term, { limitEach: 5, currentUserId: shellState.user?.id || null })
      if (my !== seq) return
      results.value = res
      const ids = (res.users || []).map(u => u.id).filter(Boolean)
      resultCos.value = ids.length ? await getEquippedCosmeticsBatch(ids).catch(() => ({})) : {}
    } catch {
      if (my === seq) results.value = { users: [], players: [], teams: [], competitions: [] }
    } finally {
      if (my === seq) searching.value = false
    }
  }, 200)
}

function go(path) { emit('close', { restoreFocus: false }); router.push(path) }
const goUser = (u) => u?.id && go(`/u/${u.id}`)
const goPlayer = (p) => p?.teamId && go(`/team/${p.teamId}`)
const goTeam = (t) => t?.id && go(`/team/${t.id}`)
const goCompetition = (c) => c && go(competitionRoute(c))

function onKey(e) { if (e.key === 'Escape') { e.stopPropagation(); emit('close') } }
function onDocDown(e) {
  if (panel.value?.contains(e.target)) return
  if (e.target?.closest?.('[aria-keyshortcuts="Control+K"]')) return // el propio botón alterna
  emit('close', { restoreFocus: false })
}

onMounted(() => {
  nextTick(() => input.value?.focus())
  document.addEventListener('pointerdown', onDocDown, true)
})
onBeforeUnmount(() => {
  clearTimeout(timer)
  document.removeEventListener('pointerdown', onDocDown, true)
})
</script>

<template>
  <div ref="panel" class="dss" role="dialog" aria-modal="false" aria-label="Buscar en FULVO" @keydown="onKey">
    <div class="dss-head">
      <svg class="dss-ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/></svg>
      <input ref="input" v-model="q" type="search" class="dss-input" placeholder="Jugadores, equipos, ligas, usuarios…"
        aria-label="Buscar jugadores, equipos, ligas o usuarios" autocomplete="off" @input="onInput" />
      <button type="button" class="dss-close" aria-label="Cerrar el buscador" @click="emit('close')">
        <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true"><path d="M18 6L6 18M6 6l12 12"/></svg>
      </button>
    </div>
    <div class="dss-body" aria-live="polite">
      <p v-if="q.trim().length < 2" class="dss-hint">Escribí al menos 2 letras. <span class="text-slate-500">Esc para cerrar.</span></p>
      <GlobalSearchResults v-else :results="results" :result-cos="resultCos" :searching="searching" :query="q"
        @go-user="goUser" @go-player="goPlayer" @go-team="goTeam" @go-competition="goCompetition" />
    </div>
  </div>
</template>

<style scoped>
.dss {
  position: absolute; top: 14px; left: calc(100% + 12px); z-index: 60; width: min(26rem, calc(100vw - 120px));
  border-radius: 18px; overflow: hidden; background: rgba(15,23,42,.98); border: 1px solid rgba(255,255,255,.12);
  box-shadow: 0 24px 60px rgba(0,0,0,.55); animation: dss-in .18s cubic-bezier(.16, 1, .3, 1);
}
.dss-head { display: flex; align-items: center; gap: 8px; padding: 10px 10px 10px 14px; border-bottom: 1px solid rgba(255,255,255,.08); }
.dss-ic { width: 18px; height: 18px; color: #94a3b8; flex: none; }
.dss-input { flex: 1; min-width: 0; height: 44px; background: transparent; color: #f1f5f9; font-size: 15px; outline: none; border: 0; }
.dss-input::-webkit-search-cancel-button { display: none; }
.dss-input::placeholder { color: #64748b; }
.dss-close { flex: none; width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; color: #94a3b8; }
.dss-close:hover { background: rgba(255,255,255,.06); color: #fff; }
.dss-close:focus-visible { outline: 2px solid #fbbf24; outline-offset: 2px; }
.dss-body { max-height: min(70vh, 560px); overflow-y: auto; padding: 8px; }
.dss-hint { padding: 14px 8px; font-size: 13px; color: #94a3b8; }
@keyframes dss-in { from { opacity: 0; transform: translateX(-6px); } to { opacity: 1; transform: none; } }
@media (prefers-reduced-motion: reduce) { .dss { animation: none; } }
</style>
