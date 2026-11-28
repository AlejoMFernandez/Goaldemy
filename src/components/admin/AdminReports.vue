<script setup>
/**
 * ADMIN → REPORTES del chat (Apple 1.2 / Google UGC: el desarrollador actúa
 * sobre los reportes). Lista admin_list_reports(); por reporte: ocultar /
 * mostrar el mensaje, marcar resuelto o descartar, con nota opcional.
 * Sin el SQL 2026-11-28-moderacion-chat aplicado → aviso.
 */
import { ref, computed, onMounted } from 'vue'
import { adminListReports, adminResolveReport, adminHideMessage, REPORT_REASONS } from '../../services/moderation'

const emit = defineEmits(['updated'])

const rows = ref([])
const loading = ref(true)
const unavailable = ref(false)
const failed = ref(false)
const filter = ref('open')   // open | resolved | dismissed | all
const busy = ref(null)
const notes = ref({})

const REASON = Object.fromEntries(REPORT_REASONS.map(r => [r.key, r.label]))
const SOURCE = { dm: 'Mensaje directo', global_chat: 'Chat global', profile: 'Perfil' }
const STATUS = {
  open: { label: 'Abierto', cls: 'bg-amber-500/15 text-amber-300 border-amber-400/30' },
  resolved: { label: 'Resuelto', cls: 'bg-emerald-500/15 text-emerald-300 border-emerald-400/30' },
  dismissed: { label: 'Descartado', cls: 'bg-slate-500/15 text-slate-300 border-slate-400/30' },
}
const FILTERS = [
  { key: 'open', label: 'Abiertos' }, { key: 'resolved', label: 'Resueltos' },
  { key: 'dismissed', label: 'Descartados' }, { key: 'all', label: 'Todos' },
]
const openCount = computed(() => rows.value.filter(r => r.status === 'open').length)

function fmtDate(ts) { try { return new Date(ts).toLocaleString('es-AR', { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' }) } catch { return '' } }
const ref6 = (id) => '#' + String(id || '').replace(/-/g, '').slice(0, 6).toUpperCase()

async function load() {
  loading.value = true; failed.value = false
  const res = await adminListReports(filter.value)
  unavailable.value = !!res.unavailable
  failed.value = !!res.error && !res.unavailable
  rows.value = res.data || []
  loading.value = false
}
function setFilter(k) { filter.value = k; load() }

async function resolve(r, status) {
  if (busy.value) return
  busy.value = r.id
  const res = await adminResolveReport(r.id, status, notes.value[r.id] || '')
  busy.value = null
  if (res.ok) {
    r.status = status
    if (notes.value[r.id]) r.admin_note = notes.value[r.id]
    emit('updated')
    if (filter.value !== 'all' && filter.value !== status) rows.value = rows.value.filter(x => x.id !== r.id)
  }
}
async function toggleHidden(r) {
  if (busy.value || !r.message_id) return
  busy.value = r.id
  const res = await adminHideMessage(r.source, r.message_id, !r.message_hidden)
  busy.value = null
  if (res.ok) r.message_hidden = !r.message_hidden
}
onMounted(load)
</script>

<template>
  <section class="space-y-4" aria-labelledby="adm-rep-t">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 id="adm-rep-t" class="text-2xl font-bold text-white">Reportes del chat</h2>
        <p class="text-sm text-slate-400">Mensajes y usuarios reportados. Revisalos dentro de las 24 h (lo piden las tiendas).</p>
      </div>
      <button type="button" class="min-h-[44px] rounded-xl border border-white/15 px-4 text-sm font-semibold text-slate-200 hover:bg-white/5" @click="load">Actualizar</button>
    </div>

    <div class="flex gap-2 overflow-x-auto" role="tablist" aria-label="Filtrar reportes">
      <button v-for="f in FILTERS" :key="f.key" type="button" role="tab" :aria-selected="filter === f.key"
        class="min-h-[44px] whitespace-nowrap rounded-xl px-4 text-sm font-semibold transition"
        :class="filter === f.key ? 'bg-rose-600 text-white' : 'bg-slate-800/60 text-slate-300 hover:bg-slate-700/60'" @click="setFilter(f.key)">
        {{ f.label }}<span v-if="f.key === 'open' && filter === 'open' && openCount" class="ml-1.5 rounded-full bg-white/20 px-1.5 text-xs">{{ openCount }}</span>
      </button>
    </div>

    <div v-if="loading" class="space-y-2" aria-busy="true">
      <div v-for="n in 3" :key="n" class="h-28 rounded-2xl bg-white/5 animate-pulse"></div>
    </div>
    <div v-else-if="unavailable" class="rounded-2xl border border-amber-500/30 bg-amber-500/10 p-5 text-sm text-amber-200">
      Falta aplicar <code class="text-amber-100">supabase/pendientes/2026-11-28-moderacion-chat.sql</code>. Hasta entonces no hay reportes.
    </div>
    <div v-else-if="failed" class="rounded-2xl border border-red-500/30 bg-red-500/10 p-5 text-sm text-red-200" role="alert">
      No pudimos cargar los reportes. <button type="button" class="underline min-h-[44px]" @click="load">Reintentar</button>
    </div>
    <div v-else-if="!rows.length" class="rounded-2xl border border-dashed border-white/15 p-8 text-center text-slate-400">
      No hay reportes {{ filter === 'open' ? 'abiertos' : 'en esta vista' }}. 🎉
    </div>

    <ul v-else class="space-y-3">
      <li v-for="r in rows" :key="r.id" class="rounded-2xl border border-white/10 bg-slate-900/60 p-4 space-y-3">
        <div class="flex flex-wrap items-center gap-2 text-xs">
          <span class="font-mono text-slate-500">{{ ref6(r.id) }}</span>
          <span class="rounded-md border px-2 py-0.5 font-semibold" :class="(STATUS[r.status] || STATUS.open).cls">{{ (STATUS[r.status] || STATUS.open).label }}</span>
          <span class="rounded-md bg-rose-500/15 px-2 py-0.5 font-semibold text-rose-300">{{ REASON[r.reason] || r.reason }}</span>
          <span class="text-slate-400">{{ SOURCE[r.source] || r.source }}</span>
          <span class="ml-auto text-slate-500">{{ fmtDate(r.created_at) }}</span>
        </div>

        <p class="text-sm text-slate-300">
          <strong class="text-white">{{ r.reporter_name || 'Usuario borrado' }}</strong> reportó a
          <RouterLink v-if="r.reported_user_id" :to="`/u/${r.reported_user_id}`" class="font-bold text-cyan-300 underline underline-offset-2">{{ r.reported_name || 'Usuario' }}</RouterLink>
          <strong v-else class="text-white">un usuario borrado</strong>
          <span v-if="r.reported_open_count > 1" class="ml-1 rounded bg-red-500/20 px-1.5 text-xs font-bold text-red-300">{{ r.reported_open_count }} reportes abiertos</span>
        </p>

        <blockquote v-if="r.message_snapshot" class="rounded-xl border border-white/10 bg-black/30 px-3 py-2 text-sm text-slate-200 whitespace-pre-line break-words">
          {{ r.message_snapshot }}
          <span class="mt-1 block text-[11px] text-slate-500">
            {{ r.message_sent_at ? 'Enviado ' + fmtDate(r.message_sent_at) + ' · ' : '' }}{{ !r.message_exists ? 'ya no existe (los DMs se borran a las 48 h)' : (r.message_hidden ? 'oculto' : 'visible') }}
          </span>
        </blockquote>
        <p v-if="r.details" class="text-sm text-slate-400"><span class="font-semibold text-slate-300">Detalle:</span> {{ r.details }}</p>
        <p v-if="r.admin_note" class="text-sm text-emerald-300/80"><span class="font-semibold">Nota:</span> {{ r.admin_note }}</p>

        <div class="flex flex-wrap items-center gap-2">
          <button v-if="r.message_id && r.message_exists" type="button" :disabled="busy === r.id"
            class="min-h-[44px] rounded-xl border px-3 text-sm font-semibold disabled:opacity-50"
            :class="r.message_hidden ? 'border-white/15 text-slate-200' : 'border-red-500/40 text-red-300 hover:bg-red-500/10'" @click="toggleHidden(r)">
            {{ r.message_hidden ? 'Mostrar mensaje' : 'Ocultar mensaje' }}
          </button>
          <template v-if="r.status === 'open'">
            <input v-model="notes[r.id]" type="text" maxlength="500" :aria-label="`Nota para el reporte ${ref6(r.id)}`" placeholder="Nota (opcional)"
              class="min-h-[44px] flex-1 min-w-[10rem] rounded-xl border border-white/10 bg-slate-950/60 px-3 text-sm text-white outline-none focus:border-cyan-400/60" />
            <button type="button" :disabled="busy === r.id" class="min-h-[44px] rounded-xl bg-emerald-600 px-3 text-sm font-semibold text-white disabled:opacity-50" @click="resolve(r, 'resolved')">Marcar resuelto</button>
            <button type="button" :disabled="busy === r.id" class="min-h-[44px] rounded-xl border border-white/15 px-3 text-sm font-semibold text-slate-300 disabled:opacity-50" @click="resolve(r, 'dismissed')">Descartar</button>
          </template>
          <button v-else type="button" :disabled="busy === r.id" class="min-h-[44px] rounded-xl border border-white/15 px-3 text-sm font-semibold text-slate-300 disabled:opacity-50" @click="resolve(r, 'open')">Reabrir</button>
        </div>
      </li>
    </ul>
    <p class="text-xs text-slate-500">Para suspender una cuenta: Usuarios → borrar usuario. Los reportes cerrados se borran solos al año.</p>
  </section>
</template>
