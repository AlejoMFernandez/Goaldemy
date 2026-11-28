<script setup>
/**
 * USUARIOS BLOQUEADOS (Ajustes → Usuarios bloqueados).
 * Lista de get_blocked_users() con "Desbloquear". Si el SQL de moderación no
 * está aplicado, muestra "Próximamente".
 */
import { ref, onMounted } from 'vue'
import { useRouter } from 'vue-router'
import { listBlockedUsers, unblockUser } from '../../services/moderation'
import { tap, success as hapticSuccess } from '../../services/haptics'
import { pushErrorToast } from '../../stores/notifications'

const router = useRouter()
const loading = ref(true)
const unavailable = ref(false)
const failed = ref(false)
const rows = ref([])
const busy = ref(null)

async function load() {
  loading.value = true; failed.value = false
  const res = await listBlockedUsers()
  unavailable.value = !!res.unavailable
  failed.value = !!res.error && !res.unavailable
  rows.value = res.data || []
  loading.value = false
}
onMounted(load)

function goBack() {
  tap()
  if (window.history.state?.back) router.back(); else router.push('/profile')
}
const nameOf = (r) => r.display_name || 'Usuario'
const initialOf = (r) => (nameOf(r).trim()[0] || '?').toUpperCase()

async function unblock(r) {
  if (busy.value) return
  tap()
  busy.value = r.user_id
  const res = await unblockUser(r.user_id)
  busy.value = null
  if (!res.ok) { pushErrorToast('No pudimos desbloquearlo. Probá de nuevo.'); return }
  hapticSuccess()
  rows.value = rows.value.filter(x => x.user_id !== r.user_id)
}
</script>

<template>
  <div class="bu-page">
    <header class="bu-head">
      <button type="button" class="bu-back" aria-label="Volver" @click="goBack">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg>
      </button>
      <h1 class="font-display font-bold text-xl text-white">Usuarios bloqueados</h1>
    </header>

    <p class="text-[13px] text-slate-400 leading-snug mb-3">Las personas que bloqueás no te pueden mandar mensajes y no ves los suyos. No les avisamos.</p>

    <div v-if="loading" class="flex flex-col gap-2" aria-busy="true">
      <span v-for="n in 3" :key="n" class="h-[60px] rounded-2xl bg-white/5 animate-pulse"></span>
    </div>
    <div v-else-if="unavailable" class="bu-empty">
      <span class="bu-soon">Próximamente</span>
      <p class="text-sm text-slate-400 mt-2">Muy pronto vas a poder bloquear y desbloquear gente desde el chat.</p>
    </div>
    <div v-else-if="failed" class="bu-empty" role="alert">
      <p class="text-sm text-slate-300">No pudimos cargar la lista.</p>
      <button type="button" class="bu-btn mt-3" @click="load">Reintentar</button>
    </div>
    <div v-else-if="!rows.length" class="bu-empty">
      <p class="font-display font-bold text-white">No bloqueaste a nadie</p>
      <p class="text-sm text-slate-400 mt-1">Si alguien te molesta, abrí el chat, tocá ⋯ y elegí Bloquear.</p>
    </div>
    <ul v-else class="flex flex-col gap-2">
      <li v-for="r in rows" :key="r.user_id" class="bu-row">
        <img v-if="r.avatar_url" :src="r.avatar_url" alt="" width="40" height="40" class="bu-av" />
        <span v-else class="bu-av bu-av-i" aria-hidden="true">{{ initialOf(r) }}</span>
        <span class="flex-1 min-w-0 font-bold text-[15px] text-white truncate">{{ nameOf(r) }}</span>
        <button type="button" class="bu-btn" :disabled="busy === r.user_id" :aria-label="`Desbloquear a ${nameOf(r)}`" @click="unblock(r)">
          {{ busy === r.user_id ? 'Un toque…' : 'Desbloquear' }}
        </button>
      </li>
    </ul>
  </div>
</template>

<style scoped>
.bu-page { max-width: 32rem; margin: 0 auto; padding: 0 16px calc(24px + env(safe-area-inset-bottom, 0px)); }
.bu-head { display: flex; align-items: center; gap: 4px; min-height: 56px; margin-left: -8px; }
.bu-back { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; color: #e2e8f0; }
.bu-row { min-height: 60px; display: flex; align-items: center; gap: 12px; padding: 8px 10px; border-radius: 16px; background: rgba(255,255,255,0.04); border: 1px solid rgba(255,255,255,0.08); }
.bu-av { width: 40px; height: 40px; border-radius: 50%; object-fit: cover; flex-shrink: 0; }
.bu-av-i { display: grid; place-items: center; background: #1e293b; color: #e2e8f0; font-weight: 800; }
.bu-btn { min-height: 44px; padding: 0 14px; border-radius: 12px; border: 1px solid rgba(255,255,255,0.16); color: #f1f5f9; font-weight: 700; font-size: 13px; }
.bu-btn:disabled { opacity: .5; }
.bu-empty { padding: 28px 16px; text-align: center; border-radius: 16px; background: rgba(255,255,255,0.03); border: 1px dashed rgba(255,255,255,0.12); }
.bu-soon { display: inline-block; padding: 3px 8px; border-radius: 8px; background: rgba(255,255,255,0.08); font-size: 11px; font-weight: 800; letter-spacing: .3px; color: #94a3b8; }
@media (prefers-reduced-motion: reduce) { .animate-pulse { animation: none; } }
</style>
