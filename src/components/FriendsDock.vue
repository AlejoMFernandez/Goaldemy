<script>
/**
 * SIDEBAR SOCIAL — barra ESTÁTICA a la derecha, estilo LoL (hub de juego).
 *
 *  - Desktop (lg+): SIEMPRE visible, ancla a la derecha, altura completa. NO se
 *    esconde ni se contrae (integrada a la app). El contenido reserva su ancho
 *    en App.vue (.with-sidebar) → nada queda por debajo.
 *  - Arriba de todo: MI perfil (avatar equipado + nivel/XP + acciones). El avatar
 *    lleva al perfil (con hover que lo deja claro).
 *  - Debajo: mis amigos (jugando → en línea → desconectados) con presencia en vivo.
 *  - Chat 1-a-1 integrado, con moderación (services/moderation.js): menú ⋯ con
 *    Bloquear/Desbloquear y Reportar usuario; tocar un mensaje del otro muestra
 *    "Reportar mensaje" (ReportSheet). Sin el SQL de moderación → no aparece.
 *  - Abajo de todo: accesos rápidos (Desafíos, Reportar bug).
 *  - Mobile (<lg): ya NO hay cluster flotante (tapaba contenido y competía con
 *    la tab bar). La lista/chat vive embebida en /social → Amigos (prop
 *    `embedded`), "Reportar un problema" y "Desafíos" se piden desde la hoja de
 *    ajustes (shell-state). El panel full-screen sigue abriéndose al tocar un
 *    toast de DM.
 *  - embedded: renderiza SOLO el panel lista/chat, inline (sin rail, sin
 *    modales, sin canal realtime propio → el dock global sigue siendo el único
 *    que escucha DMs y tira toasts).
 */
import { subscribeToAuthStateChanges, logout } from '../services/auth'
import { listConnections } from '../services/connections'
import { getPublicProfilesByIds, getPublicProfile } from '../services/user-profiles'
import { getEquippedCosmeticsBatch, getEquippedCosmetics, rarity, titleClass } from '../services/cosmetics'
import { presenceState } from '../services/presence'
import { friendlyNameForSlug } from '../services/games'
import { getUserLevel, computeProgressPercentSync, fetchLevelThresholds } from '../services/xp'
import { isAdmin } from '../services/admin'
import { submitBugReport } from '../services/feedback'
import {
  fetchRecentConversations, fetchConversation, sendDirectMessage,
  subscribeConversation, markConversationRead, openTypingChannel,
} from '../services/direct-messages'
import { formatTimeOnly, formatDayLabel } from '../services/formatters'
import { supabase } from '../services/supabase'
import { pushErrorToast, pushSuccessToast, pushDmToast, pushInfoToast } from '../stores/notifications'
import { normalizeSearch } from '../services/text'
import { playSocial, setInGame, isSocialSoundOn, setSocialSoundOn } from '../services/social-sounds'
import { setSidebarUser, sidebarState } from '../stores/sidebar'
import { shellState } from './shell/shell-state'
import UserAvatar from './common/UserAvatar.vue'
import ChallengesModal from './rewards/ChallengesModal.vue'
import ProfileHoverCard from './profile/ProfileHoverCard.vue'
import ReportSheet from './social/ReportSheet.vue'
import { isModerationAvailable, isBlockedSync, blockUser, unblockUser, MASKED_NOTICE } from '../services/moderation'

export default {
  name: 'FriendsDock',
  components: { UserAvatar, ChallengesModal, ProfileHoverCard, ReportSheet },
  props: {
    embedded: { type: Boolean, default: false },
  },
  data() {
    return {
      user: { id: null, email: null, avatar_url: null, display_name: null },
      mobileOpen: false,   // mobile: drawer
      view: 'list',        // 'list' | 'chat'
      query: '',
      friends: [],
      threads: [],
      cos: {},
      loaded: false,
      loading: false,
      // Mi perfil (bloque superior)
      selfCos: { frameKey: 'none', iconGlyph: '', iconBg: 'emerald', titleText: '', titleRarity: 'common', framePremium: false, titlePremium: false },
      levelInfo: null,
      isAdminUser: false,
      // Reportar bug
      bugOpen: false,
      bugMsg: '',
      bugContact: '',
      bugBusy: false,
      bugImageFile: null,
      bugImagePreview: '',
      // Objetivos (desafíos) popup
      challengesOpen: false,
      // Chat
      activePeerId: null,
      activePeer: { id: null, display_name: null, email: null, avatar_url: null },
      messages: [],
      newMessage: { content: '' },
      chatLoading: false,
      // Chat vivo: escribiendo…, mensajes que entran animados, respuestas rápidas
      peerTyping: false,
      _typing: null,
      freshIds: {},
      quickReplies: ['🔥', '😂', '⚽', 'GG', '¿Revancha?'],
      sendPulse: 0,
      floatMin: false,
      floatUnread: 0,
      // Amigos que se acaban de conectar (aro verde que late una vez)
      justOn: {},
      socialSound: true,
      // Moderación del chat
      modAvailable: false,
      peerBlocked: false,
      blockBusy: false,
      chatMenuOpen: false,
      blockConfirmOpen: false,
      selectedMsgId: null,
      report: { open: false, messageId: null, preview: '' },
      // Realtime
      _rtChannel: null,
      _notifInterval: null,
      _debounceTimer: null,
      // Hover card estilo Steam sobre los avatares del rail
      hover: { id: null, name: '', avatarUrl: '', top: 0, right: 0 },
      // Centrado vertical real: entre el borde inferior del header y el borde
      // inferior de la pantalla (antes usaba un offset fijo medido desde el
      // TOPE de la pantalla, que con el header fijo arriba quedaba desparejo:
      // muy pegado al header y con mucho más aire abajo).
      headerH: 72,
      sidebarGapPx: 44, // 80 (muy corta) -> 24 (muy larga) -> 34 -> 44: +10px más de aire de cada lado
      retentionInfoOpen: false,
      shellState,
      _unsubAuth: null,
      _unsubDM: null,
    }
  },
  computed: {
    // Rutas inmersivas (juegos): ocupan 100dvh a propósito, sin overlays — el
    // cluster flotante (desafíos/bug/amigos) tapa las opciones en pantallas
    // chicas, así que no se muestra ahí.
    hideMobileDock() { return !!this.$route?.meta?.immersive },
    openChatRequest() { return sidebarState.openChatRequest },
    panelOpen() { return this.embedded || this.mobileOpen },
    // Compu: el chat es una ventana flotante aparte (no reemplaza la lista).
    floating() { return !this.embedded },
    sidebarTopPx() { return (this.headerH + this.sidebarGapPx) + 'px' },
    sidebarBottomPx() { return this.sidebarGapPx + 'px' },
    presence() { return presenceState.value },
    selfName() { return this.user?.display_name || this.user?.email || 'Jugador' },
    selfInitial() { return (this.selfName.trim()[0] || '?').toUpperCase() },
    selfTitleClass() { return titleClass(this.selfCos?.titleRarity, this.selfCos?.titlePremium) },
    level() { return this.levelInfo?.level ?? 1 },
    xpNow() { return this.levelInfo?.xp_total ?? 0 },
    levelPct() { return computeProgressPercentSync(this.levelInfo) || 0 },
    baseRows() {
      const th = {}
      for (const t of (this.threads || [])) th[t.peer_id] = t
      return (this.friends || []).map(f => {
        const p = this.presence[f.id]
        const status = p ? (p.game ? 'playing' : 'online') : 'offline'
        const t = th[f.id]
        return {
          id: f.id,
          name: f.display_name || f.email || 'Usuario',
          avatar_url: f.avatar_url,
          status,
          game: p?.game || null,
          gameName: p?.game ? friendlyNameForSlug(p.game) : '',
          unread: t?.unread || 0,
        }
      })
    },
    filteredRows() {
      const q = normalizeSearch(this.query)
      const rows = this.baseRows
      return q ? rows.filter(r => normalizeSearch(r.name).includes(q)) : rows
    },
    sortedRows() {
      const rank = { playing: 0, online: 1, offline: 2 }
      return this.filteredRows.slice().sort((a, b) =>
        (rank[a.status] - rank[b.status]) || (b.unread - a.unread) || a.name.localeCompare(b.name))
    },
    onlineRows() { return this.sortedRows.filter(r => r.status !== 'offline') },
    playingRows() { return this.sortedRows.filter(r => r.status === 'playing') },
    onlyOnlineRows() { return this.sortedRows.filter(r => r.status === 'online') },
    offlineRows() { return this.sortedRows.filter(r => r.status === 'offline') },
    totalUnread() { return this.baseRows.reduce((s, r) => s + (r.unread || 0), 0) },
    onlineCount() { return this.baseRows.filter(r => r.status !== 'offline').length },
    activePresence() {
      const p = this.presence[this.activePeerId]
      if (!p) return { label: 'Desconectado', dot: 'bg-slate-500' }
      if (p.game) return { label: 'Jugando · ' + friendlyNameForSlug(p.game), dot: 'bg-amber-300 fd-dot-play' }
      return { label: 'En línea', dot: 'bg-emerald-400' }
    },
    // Agrupa los mensajes por día calendario para el separador estilo WhatsApp
    // ("Hoy" / "Ayer") — así la fecha no se repite en cada mensaje.
    messageDayGroups() {
      const groups = []
      let lastKey = null
      for (const m of this.messages) {
        const d = new Date(m.created_at)
        const key = d.toDateString()
        if (key !== lastKey) {
          groups.push({ key, label: formatDayLabel(m.created_at), items: [] })
          lastKey = key
        }
        groups[groups.length - 1].items.push(m)
      }
      return groups
    },
  },
  watch: {
    // Sonidos sociales: nunca en medio de una partida.
    '$route.path': { immediate: true, handler(p) { if (!this.embedded) setInGame(String(p || '').startsWith('/games/')) } },
    // Amigo que se conecta: aro verde que late una vez (+ tic si la barra está abierta).
    presence(next, prev) {
      if (this.embedded || !prev) return
      // La primera sincronización trae a todos los conectados: eso no es "se conectó".
      if (!this._presenceSince || Date.now() - this._presenceSince < 4000) return
      const friendIds = new Set((this.friends || []).map(f => f.id))
      for (const id of Object.keys(next || {})) {
        if (!friendIds.has(id) || prev[id]) continue
        this.justOn = { ...this.justOn, [id]: true }
        setTimeout(() => { const j = { ...this.justOn }; delete j[id]; this.justOn = j }, 1800)
        if (this.mobileOpen && (this.floating || this.view === 'list')) playSocial('friendOn')
      }
    },
    // Click en un toast de DM (o cualquier otro disparador externo) → abrir ese chat.
    openChatRequest(req) {
      if (this.embedded) return
      if (!req?.peerId) return
      // Mobile (shell nuevo): el chat es una pantalla completa → /messages/:id.
      if (typeof window !== 'undefined' && window.matchMedia?.('(max-width: 1023px)').matches) {
        this.$router.push(`/messages/${req.peerId}`)
        return
      }
      this.openFromRail(req.peerId)
    },
    // Pedidos desde la hoja de ajustes del shell mobile.
    'shellState.bugRequest'() { if (!this.embedded) this.bugOpen = true },
    'shellState.challengesRequest'() { if (!this.embedded) this.challengesOpen = true },
    activePeerId(id) { if (this.embedded) shellState.embeddedChatPeer = (this.view === 'chat' ? id : null) },
  },
  methods: {
    formatTimeOnly,
    initial(r) { return ((r?.name || r?.display_name || r?.email || '?').trim()[0] || '?').toUpperCase() },
    avatarPropsFor(r) {
      const c = this.cos[r.id] || {}
      return {
        avatarUrl: r.avatar_url || '',
        initial: this.initial(r),
        frameKey: c.frameKey || 'none',
        iconGlyph: c.iconGlyph || '',
        iconBg: c.iconBg || 'emerald',
        streak: c.dailyStreak || 0,
        level: c.frameLevel ?? null,
      }
    },
    statusDot(status) {
      if (status === 'playing') return 'bg-amber-300 fd-dot-play'
      if (status === 'online') return 'bg-emerald-400'
      return 'bg-slate-500'
    },
    toggleMobile() {
      this.mobileOpen = !this.mobileOpen
      if (this.floating) { if (this.mobileOpen) this.refresh(); return }
      if (this.mobileOpen) { this.view = 'list'; this.refresh() }
      else if (this.view === 'chat') { this.view = 'list'; this.detachChatRealtime() }
    },
    closeMobile() {
      if (this.embedded) { if (this.view === 'chat') this.backToList(); return }
      this.mobileOpen = false
      // En compu la ventana de chat sigue abierta aunque se cierre la lista.
      if (!this.floating && this.view === 'chat') { this.view = 'list'; this.detachChatRealtime() }
    },
    isViewingPeer(id) {
      if (this.view !== 'chat' || this.activePeerId !== id) return false
      return this.floating ? !this.floatMin : this.mobileOpen
    },
    restoreFloat() {
      this.floatMin = false
      this.floatUnread = 0
      this.$nextTick(() => { this.scrollChatToBottom?.(); this.$refs.floatWin?.querySelector('input[aria-label="Mensaje"]')?.focus() })
    },
    onFloatKey(e) {
      if (e.key === 'Escape' && this.floating && this.view === 'chat' && !this.floatMin && !this.report.open) this.floatMin = true
    },
    measureHeader() {
      // Solo importa en desktop (lg+): rail y centrado del panel son lg-only.
      // En mobile no hacemos nada acá — evita trabajo/reflow innecesario justo
      // cuando el teclado abre y dispara resize (el mismo momento del bug que
      // rompía la página en el chat).
      if (typeof window !== 'undefined' && window.innerWidth < 1024) return
      try {
        const h = document.querySelector('header')
        this.headerH = h ? Math.round(h.getBoundingClientRect().height) : 72
      } catch { this.headerH = 72 }
    },
    onDocumentPointerDown(e) {
      if (this.embedded || !this.mobileOpen) return
      // La hoja de reporte vive en <body>: tocarla no tiene que cerrar el dock.
      if (this.report.open) return
      try {
        // Usar la ventana de chat no cierra la lista de amigos.
        if (this.$refs.floatWin?.contains?.(e.target)) return
        if (e.target?.closest?.('[data-rail]')) return
        const panel = this.$refs.dockPanel
        const toggles = [this.$refs.desktopToggleBtn, this.$refs.mobileToggleBtn].filter(Boolean)
        if (panel && panel.contains(e.target)) return
        if (toggles.some(el => el.contains(e.target))) return
        this.closeMobile()
      } catch {}
    },
    async doLogout() {
      try { await logout() } catch {}
      this.$router.push('/login')
    },
    onBugImageSelected(e) {
      const file = e.target?.files?.[0]
      if (!file) return
      if (!file.type.startsWith('image/')) { pushErrorToast('Elegí un archivo de imagen'); return }
      if (file.size > 5 * 1024 * 1024) { pushErrorToast('La imagen pesa demasiado (máx. 5MB)'); return }
      this.bugImageFile = file
      this.bugImagePreview = URL.createObjectURL(file)
    },
    clearBugImage() {
      if (this.bugImagePreview) URL.revokeObjectURL(this.bugImagePreview)
      this.bugImageFile = null
      this.bugImagePreview = ''
      if (this.$refs.bugImageInput) this.$refs.bugImageInput.value = ''
    },
    async submitBug() {
      if (this.bugBusy) return
      this.bugBusy = true
      const res = await submitBugReport({ message: this.bugMsg, contact: this.bugContact, imageFile: this.bugImageFile })
      this.bugBusy = false
      if (res.ok) {
        pushSuccessToast('¡Gracias! Reporte enviado')
        this.bugOpen = false; this.bugMsg = ''; this.bugContact = ''
        this.clearBugImage()
      } else {
        pushErrorToast(res.error || 'No se pudo enviar el reporte')
      }
    },
    async refresh() {
      if (this._debounceTimer) clearTimeout(this._debounceTimer)
      this._debounceTimer = setTimeout(() => this._doRefresh(), 80)
    },
    async _doRefresh() {
      if (!this.user?.id || this.loading) return
      this.loading = true
      try {
        const { data: conns } = await listConnections()
        const ids = (conns || []).map(r => r.user_a === this.user.id ? r.user_b : r.user_a).filter(Boolean)
        if (!ids.length) { this.friends = []; this.cos = {}; this.threads = []; this.loaded = true; return }
        const [{ data: profiles }, cos] = await Promise.all([
          getPublicProfilesByIds(ids),
          getEquippedCosmeticsBatch(ids).catch(() => ({})),
        ])
        this.friends = profiles || []
        this.cos = cos || {}
        await this.loadThreads()
        this.loaded = true
      } finally {
        this.loading = false
      }
    },
    async loadSelf() {
      if (!this.user?.id) return
      try { const e = await getEquippedCosmetics(this.user.id); if (e) this.selfCos = e } catch {}
      try {
        await fetchLevelThresholds()
        const { data, error } = await getUserLevel(null)
        if (!error) this.levelInfo = Array.isArray(data) ? data[0] : data
      } catch {}
      try { this.isAdminUser = await isAdmin() } catch { this.isAdminUser = false }
    },
    async loadThreads() {
      try { const { data } = await fetchRecentConversations(50); this.threads = data || [] } catch {}
    },
    openFromRail(peerId) {
      // Compu: abre (o trae al frente) la ventana flotante de ese amigo.
      if (this.floating) {
        this.floatMin = false
        this.floatUnread = 0
        if (this.view === 'chat' && this.activePeerId === peerId) { this.restoreFloat(); return }
        this.openChat(peerId)
        return
      }
      this.mobileOpen = true
      this.openChat(peerId)
    },
    onRailHover(r, e) {
      // Card estilo Steam a la IZQUIERDA del avatar (el rail está pegado al borde).
      const rect = e.currentTarget.getBoundingClientRect()
      this.hover = {
        id: r.id,
        name: r.name,
        avatarUrl: r.avatar_url,
        top: Math.max(76, Math.round(rect.top - 8)),
        right: Math.round(window.innerWidth - rect.left + 10),
      }
    },
    clearRailHover() { this.hover.id = null },
    async openChat(peerId) {
      this.floatMin = false
      this.floatUnread = 0
      const row = this.baseRows.find(r => r.id === peerId)
      if (row) row.unread = 0
      const t = this.threads.find(x => x.peer_id === peerId)
      if (t) t.unread = 0
      this.view = 'chat'
      this.activePeerId = peerId
      this.query = ''
      this.retentionInfoOpen = false
      this.resetModUi()
      await this.loadPeerProfile(peerId)
      await this.refreshModeration()
      await this.loadConversation()
      this.attachChatRealtime()
      this.attachTyping()
    },
    attachTyping() {
      this.detachTyping()
      this.peerTyping = false
      this._typing = openTypingChannel(this.user.id, this.activePeerId, (on) => {
        this.peerTyping = on
        if (on) this.$nextTick(() => this.scrollChatToBottom())
      })
    },
    detachTyping() { try { this._typing?.close() } catch {} this._typing = null; this.peerTyping = false },
    onType() { if (this.newMessage.content) this._typing?.ping() },
    markFresh(id) {
      this.freshIds = { ...this.freshIds, [id]: true }
      setTimeout(() => { const f = { ...this.freshIds }; delete f[id]; this.freshIds = f }, 700)
    },
    sendQuick(text) {
      if (this.peerBlocked) return
      this.newMessage.content = text
      playSocial('reaction', { haptic: true })
      this.handleSubmit()
    },
    toggleSocialSound() {
      this.socialSound = !this.socialSound
      setSocialSoundOn(this.socialSound)
    },
    backToList() {
      this.floatMin = false
      this.floatUnread = 0
      this.view = 'list'
      this.activePeerId = null
      this.activePeer = { id: null }
      this.messages = []
      this.newMessage.content = ''
      this.resetModUi()
      this.detachChatRealtime()
      this.detachTyping()
      this.loadThreads()
    },
    // ─── Moderación ───
    resetModUi() { this.chatMenuOpen = false; this.blockConfirmOpen = false; this.selectedMsgId = null; this.peerBlocked = false },
    async refreshModeration() {
      try { this.modAvailable = await isModerationAvailable() } catch { this.modAvailable = false }
      this.peerBlocked = this.modAvailable && isBlockedSync(this.activePeerId)
    },
    peerFirstName() { return String(this.activePeer.display_name || this.activePeer.email || 'este usuario').split(' ')[0] },
    selectMsg(m) {
      if (!this.modAvailable || this.isOwn(m) || m.optimistic) return
      this.selectedMsgId = this.selectedMsgId === m.id ? null : m.id
    },
    openReport(m = null) {
      this.chatMenuOpen = false
      this.selectedMsgId = null
      this.report = { open: true, messageId: m?.id || null, preview: m?.content || '' }
    },
    onReported({ blocked }) {
      if (blocked) { this.peerBlocked = true; this.messages = this.messages.filter(m => this.isOwn(m)) }
    },
    askBlock() { this.chatMenuOpen = false; this.blockConfirmOpen = true },
    async doBlock() {
      if (this.blockBusy || !this.activePeerId) return
      this.blockBusy = true
      const res = await blockUser(this.activePeerId)
      this.blockBusy = false
      this.blockConfirmOpen = false
      if (!res.ok) { pushErrorToast('No pudimos bloquearlo. Probá de nuevo.'); return }
      this.peerBlocked = true
      this.messages = this.messages.filter(m => this.isOwn(m))
      pushInfoToast(`Bloqueaste a ${this.peerFirstName()}. Lo podés desbloquear desde Ajustes.`)
      this.loadThreads()
    },
    async doUnblock() {
      if (this.blockBusy || !this.activePeerId) return
      this.chatMenuOpen = false
      this.blockBusy = true
      const res = await unblockUser(this.activePeerId)
      this.blockBusy = false
      if (!res.ok) { pushErrorToast('No pudimos desbloquearlo. Probá de nuevo.'); return }
      this.peerBlocked = false
      await this.loadConversation()
    },
    async loadPeerProfile(id) {
      try { const { data } = await getPublicProfile(id); this.activePeer = data ? { ...data, id } : { id } }
      catch { this.activePeer = { id } }
    },
    async loadConversation() {
      this.chatLoading = true
      try {
        const { data } = await fetchConversation(this.activePeerId)
        this.messages = data || []
      } finally { this.chatLoading = false }
      // El scroll tiene que pasar DESPUÉS de que chatLoading pase a false: recién ahí
      // el DOM cambia de "Cargando…" a la lista real de mensajes (si no, se scrollea
      // un contenedor que todavía no tiene los mensajes adentro).
      await this.$nextTick()
      this.scrollChatToBottom()
      await markConversationRead(this.activePeerId)
    },
    scrollChatToBottom() { const el = this.$refs.chatContainer; if (el) el.scrollTop = el.scrollHeight },
    attachChatRealtime() {
      if (this._unsubDM) { try { this._unsubDM() } catch {} }
      const peerId = this.activePeerId
      this._unsubDM = subscribeConversation(peerId, {
        onInsert: async (row) => {
          const a = row.sender_id, b = row.recipient_id
          const ok = (a === this.user.id && b === peerId) || (a === peerId && b === this.user.id)
          if (!ok) return
          if (this.messages.some(m => m.id === row.id)) return // ya lo reconcilió handleSubmit
          if (row.sender_id === this.user.id && row.recipient_id === peerId) {
            const idx = this.messages.findIndex(m => m.optimistic && !m.failed && m.content === row.content)
            if (idx !== -1) this.messages.splice(idx, 1, { ...row })
            else this.messages.push(row)
          } else {
            this.peerTyping = false
            this.markFresh(row.id)
            this.messages.push(row)
          }
          await this.$nextTick()
          this.scrollChatToBottom()
          if (row.recipient_id === this.user.id) { try { await markConversationRead(peerId) } catch {} }
        },
        onUpdate: (row) => {
          const i = this.messages.findIndex(m => m.id === row.id)
          if (i !== -1) this.messages[i] = { ...this.messages[i], ...row }
        },
      })
    },
    detachChatRealtime() { if (this._unsubDM) { try { this._unsubDM() } catch {} this._unsubDM = null } },
    isOwn(m) { return !!m && (m.sender_id === this.user.id || m.email === this.user.email) },
    async handleSubmit() {
      const raw = this.newMessage.content || ''
      const trimmed = raw.replace(/\s+$/g, '')
      if (trimmed.trim().length === 0) return
      const temp = {
        id: `temp-${Date.now()}`, sender_id: this.user.id, recipient_id: this.activePeer.id,
        content: trimmed, created_at: new Date().toISOString(), read: false, optimistic: true, failed: false,
      }
      this.markFresh(temp.id)
      this.messages.push(temp)
      this.sendPulse++
      playSocial('msgSent', { haptic: true })
      try { this._typing?.stop() } catch {}
      await this.$nextTick()
      this.scrollChatToBottom()
      this.newMessage.content = ''
      try {
        // Reemplaza el optimista por la fila real: si el servidor tapó palabras
        // con ****, el texto ya no coincide y antes el mensaje quedaba duplicado.
        const res = await sendDirectMessage(this.activePeer.id, trimmed)
        const idx = this.messages.findIndex(m => m.id === temp.id)
        if (res?.row && idx !== -1) {
          if (this.messages.some(m => m.id === res.row.id)) this.messages.splice(idx, 1)
          else this.messages.splice(idx, 1, { ...res.row })
        }
        if (res?.masked) pushInfoToast(MASKED_NOTICE)
      }
      catch (e) {
        const idx = this.messages.findIndex(m => m.id === temp.id)
        if (idx !== -1) this.messages[idx].failed = true
        try { pushErrorToast(e?.message || 'No se pudo enviar el mensaje') } catch {}
      }
    },
    setupDmRealtime() {
      if (!this.user?.id) return
      try { this._rtChannel?.unsubscribe?.() } catch {}
      const ch = supabase.channel(`friends-dm:${this.user.id}`)
      ch.on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'direct_messages', filter: `recipient_id=eq.${this.user.id}` }, (payload) => {
        const row = payload?.new
        const viewing = row && (this.isViewingPeer(row.sender_id) || shellState.embeddedChatPeer === row.sender_id)
        // Ventana minimizada de ese amigo: globito en la barra de la ventana.
        if (row && this.floating && this.view === 'chat' && this.floatMin && this.activePeerId === row.sender_id) this.floatUnread++
        playSocial(viewing ? 'msgIn' : 'dmChime')
        this.loadThreads()
        this.maybeToastIncomingDm(payload?.new)
      })
      ch.on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'direct_messages', filter: `recipient_id=eq.${this.user.id}` }, () => this.loadThreads())
      ch.subscribe()
      this._rtChannel = ch
      try { clearInterval(this._notifInterval) } catch {}
      this._notifInterval = setInterval(() => this.loadThreads(), 30000)
    },
    // Toast efímero estilo WhatsApp: solo si NO estoy ya mirando ese chat puntual.
    maybeToastIncomingDm(row) {
      if (!row?.sender_id) return
      // Sin aviso si ya estoy mirando ese chat, o si su ventana está abierta (aunque minimizada).
      const windowOpen = this.floating && this.view === 'chat' && this.activePeerId === row.sender_id
      if (this.isViewingPeer(row.sender_id) || windowOpen || shellState.embeddedChatPeer === row.sender_id) return
      const friend = (this.friends || []).find(f => f.id === row.sender_id)
      const c = this.cos[row.sender_id] || {}
      pushDmToast({
        peerId: row.sender_id,
        name: friend?.display_name || friend?.email || 'Mensaje nuevo',
        avatarUrl: friend?.avatar_url || '',
        message: row.content || '',
        frameKey: c.frameKey || 'none',
        iconGlyph: c.iconGlyph || '',
        iconBg: c.iconBg || 'emerald',
        level: c.frameLevel ?? null,
        streak: c.dailyStreak || 0,
        initial: this.initial({ name: friend?.display_name || friend?.email }),
      })
    },
  },
  async mounted() {
    this.socialSound = isSocialSoundOn()
    this._presenceSince = Date.now()
    if (!this.embedded) {
      document.addEventListener('mousedown', this.onDocumentPointerDown)
      document.addEventListener('keydown', this.onFloatKey)
      this.measureHeader()
      window.addEventListener('resize', this.measureHeader)
    }
    this._unsubAuth = subscribeToAuthStateChanges(async (u) => {
      this.user = u || { id: null }
      if (!this.embedded) setSidebarUser(!!this.user?.id)
      if (this.user?.id) { await this._doRefresh(); if (!this.embedded) { this.loadSelf(); this.setupDmRealtime() } }
      else { this.friends = []; this.threads = []; this.cos = {}; this.levelInfo = null }
    })
  },
  unmounted() {
    document.removeEventListener('mousedown', this.onDocumentPointerDown)
    document.removeEventListener('keydown', this.onFloatKey)
    window.removeEventListener('resize', this.measureHeader)
    try { this._unsubAuth?.() } catch {}
    if (this.embedded) shellState.embeddedChatPeer = null
    try { this._rtChannel?.unsubscribe?.() } catch {}
    try { clearInterval(this._notifInterval) } catch {}
    if (this._debounceTimer) clearTimeout(this._debounceTimer)
    this.detachChatRealtime()
    this.detachTyping()
  },
}
</script>

<template>
  <div v-if="user?.id">
    <!-- ───────── CARD flotante de amigos (desktop) — preview icono+estado ─────────
         Ya NO es una columna full-height: es una card centrada verticalmente y
         separada del borde (right-3) para dejar la barra de scroll de la página
         totalmente libre a su derecha. Flota sobre el contenido. -->
    <div v-if="!embedded" class="hidden lg:flex fixed right-5 z-30 w-[58px] flex-col items-center rounded-2xl border border-white/10 bg-gradient-to-b from-slate-900 via-slate-900 to-slate-950 shadow-2xl py-2"
      :style="{ top: sidebarTopPx, bottom: sidebarBottomPx }">
      <!-- Abrir lista completa -->
      <button ref="desktopToggleBtn" @click="toggleMobile" title="Ver amigos" class="relative mb-1 h-10 w-10 grid place-items-center rounded-xl text-slate-300 hover:text-white hover:bg-white/10 transition">
        <svg viewBox="0 0 24 24" fill="currentColor" class="h-5 w-5"><path d="M16 11c1.66 0 2.99-1.34 2.99-3S17.66 5 16 5s-3 1.34-3 3 1.34 3 3 3zm-8 0c1.66 0 2.99-1.34 2.99-3S9.66 5 8 5 5 6.34 5 8s1.34 3 3 3zm0 2c-2.33 0-7 1.17-7 3.5V19h14v-2.5c0-2.33-4.67-3.5-7-3.5zm8 0c-.29 0-.62.02-.97.05 1.16.84 1.97 1.97 1.97 3.45V19h6v-2.5c0-2.33-4.67-3.5-7-3.5z"/></svg>
        <span v-if="totalUnread > 0" :key="'tu' + totalUnread" class="fd-bump absolute -top-0.5 -right-0.5 min-w-4 h-4 px-1 rounded-full bg-rose-500 text-white text-[9px] font-bold grid place-items-center">{{ totalUnread > 9 ? '9+' : totalUnread }}</span>
      </button>

      <!-- Amigos: solo avatar (icono + borde) + estado -->
      <div class="flex-1 min-h-0 w-full overflow-y-auto rail-scroll flex flex-col items-center gap-2 py-1">
        <button v-for="r in sortedRows" :key="r.id" @click="openFromRail(r.id)" data-rail="1"
          @mouseenter="onRailHover(r, $event)" @mouseleave="clearRailHover"
          class="relative shrink-0 rounded-full hover:scale-110 transition" :class="[r.status==='offline' ? 'opacity-60 hover:opacity-100' : '', r.status==='playing' ? 'fd-ring-play' : '', justOn[r.id] ? 'fd-ring-on' : '']"
          :aria-label="'Chatear con ' + r.name">
          <UserAvatar :size="42" :glow="false" v-bind="avatarPropsFor(r)" />
          <span class="absolute bottom-0 right-0 h-3 w-3 rounded-full border-2 border-slate-900" :class="statusDot(r.status)"></span>
          <span v-if="r.unread > 0" :key="'u' + r.unread" class="fd-bump absolute -top-1 -right-1 min-w-4 h-4 px-1 rounded-full bg-rose-500 text-white text-[9px] font-bold grid place-items-center">{{ r.unread > 9 ? '9+' : r.unread }}</span>
        </button>
      </div>

      <!-- Desafíos + reportar bug (abajo, fijos) -->
      <div class="w-full flex flex-col items-center gap-1.5 pt-2 mt-1 border-t border-white/10">
        <button @click="challengesOpen = true" title="Objetivos y desafíos" class="h-9 w-9 grid place-items-center rounded-xl border border-white/10 bg-white/5 hover:bg-white/10 text-amber-300 transition">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M20 12v10H4V12"/><path d="M2 7h20v5H2z"/><path d="M12 22V7"/><path d="M12 7H7.5a2.5 2.5 0 010-5C11 2 12 7 12 7z"/><path d="M12 7h4.5a2.5 2.5 0 000-5C13 2 12 7 12 7z"/></svg>
        </button>
        <button @click="bugOpen = true" title="Reportar un bug" class="h-9 w-9 grid place-items-center rounded-xl border border-white/10 bg-white/5 hover:bg-white/10 text-slate-300 hover:text-white transition">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" class="h-4 w-4"><path d="M8 2l1.5 2.5M16 2l-1.5 2.5"/><rect x="7" y="6" width="10" height="12" rx="5"/><path d="M12 10v6M4 10h3M17 10h3M4 15h3M17 15h3M5 20l2.5-2M19 20l-2.5-2"/></svg>
        </button>
      </div>
    </div>

    <!-- Mobile: el cluster flotante (desafíos + bug + amigos) se retiró con el
         shell mobile → Amigos vive en /social, bug y desafíos en la hoja de ajustes. -->

    <!-- ───────── Panel de AMIGOS/CHAT ─────────
         Mobile: toma TODA la pantalla (inset-0, sin bordes redondeados ni card) —
         antes era una card chica flotante en la esquina, quedaba apretada para
         escribir o leer. Desktop (lg+): sigue siendo la card flotante de siempre. -->
    <Transition name="dock-pop">
    <div v-if="panelOpen && (floating || view === 'list')" ref="dockPanel"
      :class="embedded
        ? 'fd-embedded relative w-full flex flex-col overflow-hidden rounded-2xl border border-white/10 bg-gradient-to-b from-slate-900 via-slate-900 to-slate-950'
        : 'fd-dock-panel fixed z-[46] inset-0 w-full h-full lg:inset-auto lg:right-[92px] lg:w-[340px] lg:h-auto lg:max-h-none flex flex-col overflow-hidden border-0 lg:rounded-2xl lg:border lg:border-white/10 bg-gradient-to-b from-slate-900 via-slate-900 to-slate-950 lg:backdrop-blur-xl shadow-2xl'"
      :style="{ '--fd-top': sidebarTopPx, '--fd-bottom': sidebarBottomPx }">

      <!-- ===== Vista LISTA ===== -->
      <template v-if="view === 'list' || floating">
        <div class="flex items-center gap-2 px-3.5 py-2.5 border-b border-white/10 bg-white/[0.02]">
          <span class="font-display font-bold text-white leading-tight text-sm flex-1">Amigos</span>
          <span class="text-[11px] text-slate-400 mr-0.5"><span class="text-emerald-400 font-bold">{{ onlineCount }}</span> en línea</span>
          <button type="button" @click="toggleSocialSound" class="shrink-0 h-8 w-8 grid place-items-center rounded-lg transition hover:bg-white/10" :class="socialSound ? 'text-amber-300' : 'text-slate-500'"
            :aria-pressed="socialSound" :aria-label="socialSound ? 'Silenciar sonidos del chat' : 'Activar sonidos del chat'" :title="socialSound ? 'Sonidos del chat: sí' : 'Sonidos del chat: no'">
            <svg v-if="socialSound" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="h-[18px] w-[18px]" aria-hidden="true"><path d="M11 5 6 9H3v6h3l5 4V5z"/><path d="M15.5 8.5a5 5 0 0 1 0 7M18.5 5.5a9 9 0 0 1 0 13"/></svg>
            <svg v-else viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="h-[18px] w-[18px]" aria-hidden="true"><path d="M11 5 6 9H3v6h3l5 4V5z"/><path d="M22 9l-6 6M16 9l6 6"/></svg>
          </button>
          <button v-if="!embedded" @click="closeMobile" class="shrink-0 h-8 w-8 grid place-items-center rounded-lg text-slate-300 hover:text-white hover:bg-white/10 transition" title="Cerrar">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="h-5 w-5"><path d="M6 18 18 6M6 6l12 12"/></svg>
          </button>
        </div>

        <div class="px-3 py-2 border-b border-white/10">
          <div class="relative">
            <input v-model="query" type="text" placeholder="Buscar amigo…" class="w-full text-sm pl-9 pr-3 py-1.5 rounded-lg bg-black/30 border border-white/10 text-slate-100 placeholder:text-slate-500 focus:outline-none focus:ring-2 focus:ring-violet-400/30 focus:border-violet-400/30 transition" />
            <svg class="absolute left-2.5 top-1/2 -translate-y-1/2 h-4 w-4 text-slate-500" viewBox="0 0 24 24" fill="currentColor"><path d="M15.5 14h-.79l-.28-.27A6.471 6.471 0 0 0 16 9.5 6.5 6.5 0 1 0 9.5 16c1.61 0 3.09-.59 4.23-1.57l.27.28v.79l5 4.99L20.49 19l-4.99-5zM9.5 14C7.01 14 5 11.99 5 9.5S7.01 5 9.5 5 14 7.01 14 9.5 11.99 14 9.5 14z"/></svg>
          </div>
        </div>

        <div class="flex-1 overflow-y-auto rail-scroll">
          <div v-if="loading && !loaded" class="p-6 text-center text-slate-400 text-sm">Cargando…</div>
          <div v-else-if="!baseRows.length" class="p-8 text-center">
            <p class="text-slate-300 text-sm font-medium">Todavía no tenés amigos</p>
            <p class="text-slate-500 text-xs mt-1">Conectá con jugadores desde sus perfiles</p>
          </div>
          <template v-else>
            <template v-for="grp in [{ k: 'playing', label: 'Jugando ahora', rows: playingRows, cls: 'text-amber-300' }, { k: 'online', label: 'En línea', rows: onlyOnlineRows, cls: 'text-emerald-400/90' }]" :key="grp.k">
              <div v-if="grp.rows.length" class="px-3 pt-3 pb-1 text-[10px] uppercase tracking-wider font-bold" :class="grp.cls">{{ grp.label }}</div>
              <div v-for="r in grp.rows" :key="r.id" class="fd-row group w-full flex items-center gap-1.5 px-3 py-2 transition" :class="r.status === 'playing' ? 'fd-row-play' : 'hover:bg-white/5'">
                <button @click="openChat(r.id)" class="flex items-center gap-3 flex-1 min-w-0 min-h-[44px] text-left">
                  <div class="relative shrink-0 rounded-full" :class="[r.status === 'playing' ? 'fd-ring-play' : '', justOn[r.id] ? 'fd-ring-on' : '']">
                    <UserAvatar :size="40" v-bind="avatarPropsFor(r)" />
                    <span class="absolute bottom-0 right-0 h-3.5 w-3.5 rounded-full border-2 border-slate-900" :class="statusDot(r.status)"></span>
                  </div>
                  <div class="min-w-0 flex-1">
                    <div class="text-sm font-semibold text-white truncate">{{ r.name }}</div>
                    <div v-if="r.status === 'playing'" class="text-[11px] text-amber-300 truncate">{{ r.gameName }}</div>
                    <div v-else class="text-[11px] text-emerald-400/90">En línea</div>
                  </div>
                </button>
                <span v-if="r.unread > 0" :key="'lu' + r.unread" class="fd-bump shrink-0 min-w-5 h-5 px-1 rounded-full bg-rose-500 text-white text-[10px] font-bold grid place-items-center">{{ r.unread > 9 ? '9+' : r.unread }}</span>
              </div>
            </template>

            <div v-if="offlineRows.length" class="px-3 pt-4 pb-1 text-[10px] uppercase tracking-wider font-bold text-slate-500">Desconectados</div>
            <div v-for="r in offlineRows" :key="r.id" class="group w-full flex items-center gap-1.5 px-3 py-2 hover:bg-white/5 transition opacity-60 hover:opacity-100">
              <button @click="openChat(r.id)" class="flex items-center gap-3 flex-1 min-w-0 min-h-[44px] text-left">
                <div class="relative shrink-0">
                  <UserAvatar :size="40" v-bind="avatarPropsFor(r)" />
                  <span class="absolute bottom-0 right-0 h-3.5 w-3.5 rounded-full border-2 border-slate-900 bg-slate-500"></span>
                </div>
                <div class="min-w-0 flex-1">
                  <div class="text-sm font-medium text-slate-300 truncate">{{ r.name }}</div>
                  <div class="text-[11px] text-slate-500">Desconectado</div>
                </div>
              </button>
              <span v-if="r.unread > 0" class="shrink-0 min-w-5 h-5 px-1 rounded-full bg-rose-500 text-white text-[10px] font-bold grid place-items-center">{{ r.unread > 9 ? '9+' : r.unread }}</span>
            </div>
          </template>
        </div>

      </template>

    </div>
    </Transition>

    <!-- ───────── Ventana de CHAT ─────────
         Compu: ventana flotante aparte abajo a la derecha (tipo LoL / Facebook / LinkedIn),
         independiente de la lista de amigos; se puede minimizar.
         Celular (/social embebido): ocupa el lugar de la lista. -->
    <Teleport to="body" :disabled="embedded">
    <Transition :name="floating ? 'fd-float' : 'dock-pop'">
    <div v-if="view === 'chat' && (floating || panelOpen)" ref="floatWin"
      :class="embedded
        ? 'fd-embedded relative w-full flex flex-col overflow-hidden rounded-2xl border border-white/10 bg-gradient-to-b from-slate-900 via-slate-900 to-slate-950'
        : ['fd-float fixed z-[47] flex flex-col overflow-hidden rounded-t-2xl border border-b-0 shadow-2xl', floatMin ? 'is-min' : '', floatUnread ? 'has-new' : '']"
      :style="floating ? { right: (mobileOpen ? 448 : 92) + 'px' } : null"
      role="dialog" :aria-label="'Chat con ' + (activePeer.display_name || 'amigo')">
        <div :class="floating ? 'fd-float-bar' : 'flex items-center gap-3 px-4 py-3.5 border-b border-white/10 bg-white/[0.02]'" @click="floating && floatMin && restoreFloat()">
          <button v-if="!floating" @click="backToList" class="h-9 w-9 grid place-items-center rounded-lg text-slate-300 hover:text-white hover:bg-white/10 transition shrink-0" title="Volver">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="h-5 w-5"><path d="M15 18l-6-6 6-6"/></svg>
          </button>
          <!-- Sin activePeer.id todavía (justo al abrir, mientras carga el perfil)
               no debe ser navegable: evita un link roto a /u/null por un instante. -->
          <component :is="activePeer.id ? 'router-link' : 'div'" :to="activePeer.id ? `/u/${activePeer.id}` : undefined" @click="activePeer.id && closeMobile()" class="relative shrink-0">
            <UserAvatar :size="floating ? 36 : 46" :avatar-url="activePeer.avatar_url" :initial="initial({ name: activePeer.display_name || activePeer.email })" :frame-key="cos[activePeerId]?.frameKey || 'none'" :icon-glyph="cos[activePeerId]?.iconGlyph || ''" :icon-bg="cos[activePeerId]?.iconBg || 'emerald'" :level="cos[activePeerId]?.frameLevel ?? null" :streak="cos[activePeerId]?.dailyStreak || 0" />
            <span class="absolute bottom-0 right-0 h-3.5 w-3.5 rounded-full border-2 border-slate-900" :class="activePresence.dot"></span>
          </component>
          <div class="min-w-0 flex-1">
            <div class="font-bold text-white truncate leading-tight" :class="floating ? 'text-[15px]' : 'text-base'">{{ activePeer.display_name || activePeer.email || 'Usuario' }}</div>
            <div class="text-xs truncate mt-0.5" :class="activePresence.dot.includes('amber') ? 'text-amber-300' : 'text-slate-400'">{{ activePresence.label }}</div>
          </div>
          <div v-if="modAvailable && !(floating && floatMin)" class="relative shrink-0" @click.stop>
            <button type="button" @click="chatMenuOpen = !chatMenuOpen; retentionInfoOpen = false"
              class="h-11 w-11 grid place-items-center rounded-full text-slate-300 hover:text-white hover:bg-white/10 transition"
              :class="chatMenuOpen ? 'bg-white/10' : ''" aria-label="Más opciones del chat" aria-haspopup="menu" :aria-expanded="chatMenuOpen">
              <svg viewBox="0 0 24 24" fill="currentColor" class="h-5 w-5" aria-hidden="true"><circle cx="5" cy="12" r="2"/><circle cx="12" cy="12" r="2"/><circle cx="19" cy="12" r="2"/></svg>
            </button>
            <div v-if="chatMenuOpen" role="menu" aria-label="Opciones del chat" class="absolute right-0 top-12 z-30 w-56 rounded-xl border border-white/10 bg-slate-900/95 backdrop-blur-xl shadow-2xl p-1.5">
              <button v-if="peerBlocked" type="button" role="menuitem" :disabled="blockBusy" @click="doUnblock"
                class="w-full min-h-[44px] px-3 rounded-lg flex items-center gap-2.5 text-sm font-semibold text-slate-100 hover:bg-white/10 text-left">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" class="h-[18px] w-[18px]" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M8 12l3 3 5-6"/></svg>Desbloquear
              </button>
              <button v-else type="button" role="menuitem" :disabled="blockBusy" @click="askBlock"
                class="w-full min-h-[44px] px-3 rounded-lg flex items-center gap-2.5 text-sm font-semibold text-slate-100 hover:bg-white/10 text-left">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" class="h-[18px] w-[18px]" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M5.6 5.6l12.8 12.8"/></svg>Bloquear
              </button>
              <button type="button" role="menuitem" @click="openReport()"
                class="w-full min-h-[44px] px-3 rounded-lg flex items-center gap-2.5 text-sm font-semibold text-rose-300 hover:bg-rose-500/10 text-left">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="h-[18px] w-[18px]" aria-hidden="true"><path d="M5 21V4h11l-1.5 4L16 12H5"/></svg>Reportar usuario
              </button>
            </div>
          </div>
          <div v-if="!(floating && floatMin)" class="relative shrink-0" @click.stop>
            <button
              @mouseenter="retentionInfoOpen = true" @mouseleave="retentionInfoOpen = false"
              @click="retentionInfoOpen = !retentionInfoOpen" type="button"
              class="h-8 w-8 grid place-items-center rounded-full text-slate-500 hover:text-slate-300 hover:bg-white/10 transition"
              aria-label="Información sobre este chat">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="h-[18px] w-[18px]"><circle cx="12" cy="12" r="9"/><path d="M12 16v-4M12 8h.01"/></svg>
            </button>
            <div v-if="retentionInfoOpen" class="absolute right-0 top-9 z-20 w-56 rounded-xl border border-white/10 bg-slate-900/95 backdrop-blur-xl shadow-2xl p-3 text-[11px] leading-snug text-slate-300">
              Los mensajes de este chat se borran automáticamente después de <span class="text-white font-semibold">48 horas</span> para mantener la app liviana. Guardá lo importante por otro medio.
            </div>
          </div>
          <template v-if="floating">
            <span v-if="floatMin && floatUnread" :key="'fu' + floatUnread" class="fd-bump shrink-0 min-w-5 h-5 px-1 rounded-full bg-rose-500 text-white text-[10px] font-bold grid place-items-center">{{ floatUnread > 9 ? '9+' : floatUnread }}</span>
            <button type="button" class="fd-float-btn" @click.stop="floatMin ? restoreFloat() : (floatMin = true)" :aria-label="floatMin ? 'Abrir chat' : 'Minimizar chat'" :title="floatMin ? 'Abrir' : 'Minimizar'">
              <svg v-if="floatMin" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round" class="h-4 w-4" aria-hidden="true"><path d="M6 15l6-6 6 6"/></svg>
              <svg v-else viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" class="h-4 w-4" aria-hidden="true"><path d="M5 12h14"/></svg>
            </button>
            <button type="button" class="fd-float-btn" @click.stop="backToList" aria-label="Cerrar chat" title="Cerrar">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" class="h-4 w-4" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>
            </button>
          </template>
        </div>
      <div v-show="!floatMin || !floating" class="flex flex-col flex-1 min-h-0">

        <div ref="chatContainer" class="flex-1 overflow-y-auto p-3 bg-black/10 rail-scroll">
          <div v-if="chatLoading" class="flex flex-col gap-2 items-start animate-pulse">
            <div class="h-9 w-2/5 rounded-2xl bg-slate-700/40"></div>
            <div class="h-9 w-1/2 rounded-2xl bg-slate-700/40 ml-auto"></div>
            <div class="h-7 w-1/3 rounded-2xl bg-slate-700/40"></div>
            <div class="h-9 w-2/5 rounded-2xl bg-slate-700/40 ml-auto"></div>
            <div class="h-7 w-1/4 rounded-2xl bg-slate-700/40"></div>
          </div>
          <div v-else class="flex flex-col gap-3">
            <div v-for="g in messageDayGroups" :key="g.key" class="flex flex-col gap-2">
              <div class="flex justify-center">
                <span class="text-[10px] font-semibold uppercase tracking-wide text-slate-400 bg-white/5 border border-white/10 rounded-full px-2.5 py-1">{{ g.label }}</span>
              </div>
              <ol class="flex flex-col gap-2 items-start">
                <template v-for="m in g.items" :key="m.id">
                <li :class="['fd-msg w-fit max-w-[85%] px-3.5 py-2', isOwn(m) ? 'fd-msg-own ml-auto' : 'fd-msg-peer', freshIds[m.id] ? (isOwn(m) ? 'fd-msg-out' : 'fd-msg-in') : '', m.optimistic && !m.failed ? 'opacity-80' : '', !isOwn(m) && modAvailable ? 'cursor-pointer' : '', selectedMsgId === m.id ? 'ring-1 ring-rose-400/60' : '']"
                  :tabindex="!isOwn(m) && modAvailable ? 0 : undefined" :aria-expanded="!isOwn(m) && modAvailable ? selectedMsgId === m.id : undefined"
                  @click="selectMsg(m)" @keydown.enter.prevent="selectMsg(m)">
                  <div class="whitespace-pre-line break-words text-sm">{{ m.content }}</div>
                  <div class="mt-0.5 text-[10px] flex items-center gap-1" :class="isOwn(m) ? 'justify-end text-amber-950/60' : 'justify-start text-slate-400'">
                    <span>{{ formatTimeOnly(m.created_at) }}</span>
                    <span v-if="isOwn(m) && m.failed" class="text-rose-400">⚠</span>
                    <span v-else-if="isOwn(m) && m.optimistic" class="inline-flex items-center text-amber-950/50">
                      <svg width="13" height="13" viewBox="0 0 16 15" fill="none"><path d="M1 7.5L5 11.5L11 3.5" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/></svg>
                    </span>
                    <span v-else-if="isOwn(m)" class="fd-ticks inline-flex items-center" :class="m.read ? 'is-read' : 'text-amber-950/55'" :title="m.read ? 'Visto' : 'Enviado'">
                      <svg width="13" height="13" viewBox="0 0 16 15" fill="none"><path d="M1 7.5L5 11.5L11 3.5" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/></svg>
                      <svg width="13" height="13" viewBox="0 0 16 15" fill="none" class="-ml-[7px]"><path d="M1 7.5L5 11.5L11 3.5" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/></svg>
                    </span>
                  </div>
                </li>
                <li v-if="selectedMsgId === m.id" class="-mt-1">
                  <button type="button" class="min-h-[44px] px-3 rounded-xl inline-flex items-center gap-1.5 bg-rose-500/10 border border-rose-400/40 text-rose-300 text-[13px] font-bold" @click="openReport(m)">
                    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" class="h-[15px] w-[15px]" aria-hidden="true"><path d="M5 21V4h11l-1.5 4L16 12H5"/></svg>Reportar mensaje
                  </button>
                </li>
                </template>
              </ol>
            </div>
            <Transition name="fd-typing">
              <div v-if="peerTyping" class="fd-msg fd-msg-peer w-fit px-4 py-3" role="status" aria-label="Está escribiendo">
                <span class="fd-dots" aria-hidden="true"><i></i><i></i><i></i></span>
              </div>
            </Transition>
          </div>
        </div>

        <div v-if="peerBlocked" class="p-2.5 border-t border-white/10 bg-slate-900/80 flex items-center gap-2" role="status">
          <span class="flex-1 text-[13px] text-slate-300 leading-snug">Bloqueaste a {{ peerFirstName() }}. No te puede escribir y no ves sus mensajes.</span>
          <button type="button" class="shrink-0 min-h-[44px] px-3 rounded-xl border border-white/15 text-sm font-semibold text-slate-100" :disabled="blockBusy" @click="doUnblock">Desbloquear</button>
        </div>
        <div v-if="blockConfirmOpen" class="absolute inset-0 z-40 flex items-end bg-black/70 p-3" role="alertdialog" aria-modal="true" aria-labelledby="dock-blk-t">
          <div class="w-full rounded-2xl border border-rose-400/40 bg-slate-900 p-4 flex flex-col gap-2.5">
            <h3 id="dock-blk-t" class="font-display font-bold text-white text-lg">¿Bloquear a {{ peerFirstName() }}?</h3>
            <p class="text-[13px] text-slate-300 leading-snug">No te va a poder mandar mensajes y no vas a ver los suyos. No le avisamos. Lo podés desbloquear desde Ajustes → Usuarios bloqueados.</p>
            <div class="grid grid-cols-2 gap-2">
              <button type="button" class="min-h-[48px] rounded-xl border border-white/15 text-slate-200 font-bold" :disabled="blockBusy" @click="blockConfirmOpen = false">Cancelar</button>
              <button type="button" class="min-h-[48px] rounded-xl bg-red-600 text-white font-extrabold disabled:opacity-50" :disabled="blockBusy" @click="doBlock">{{ blockBusy ? 'Bloqueando…' : 'Bloquear' }}</button>
            </div>
          </div>
        </div>
        <ReportSheet :open="report.open" source="dm" :user-id="activePeerId" :user-name="peerFirstName()" :message-id="report.messageId" :message-preview="report.preview"
          @close="report.open = false" @done="onReported" />

        <div v-if="!peerBlocked && !chatLoading" class="fd-quick flex gap-1.5 px-2.5 pt-2 overflow-x-auto rail-scroll" aria-label="Respuestas rápidas">
          <button v-for="q in quickReplies" :key="q" type="button" @click="sendQuick(q)" class="fd-chip shrink-0">{{ q }}</button>
        </div>
        <form v-if="!peerBlocked" @submit.prevent="handleSubmit" class="p-2.5 border-t-0 bg-slate-900/80" style="padding-bottom: max(10px, env(safe-area-inset-bottom))">
          <div class="flex items-center gap-2 rounded-2xl border border-white/15 bg-black/30 pl-4 pr-1.5 py-1.5 focus-within:ring-2 focus-within:ring-amber-300/30 focus-within:border-amber-300/40 transition">
            <input v-model="newMessage.content" type="text" placeholder="Escribí un mensaje…" aria-label="Mensaje" class="flex-1 min-w-0 bg-transparent outline-none text-slate-100 placeholder-slate-500 text-[15px]" @input="onType" @keydown.enter.exact.prevent="handleSubmit" />
            <button type="submit" :key="'s' + sendPulse" :disabled="!newMessage.content.trim()" aria-label="Enviar"
              class="fd-send shrink-0 h-11 w-11 grid place-items-center rounded-xl text-amber-950 transition active:scale-90 disabled:opacity-40">
              <svg viewBox="0 0 24 24" fill="currentColor" class="h-5 w-5" aria-hidden="true"><path d="M2.01 21 23 12 2.01 3 2 10l15 2-15 2z"/></svg>
            </button>
          </div>
        </form>
      </div>
    </div>
    </Transition>
    </Teleport>

    <!-- ───────── Modal: reportar bug ───────── -->
    <Teleport v-if="!embedded" to="body">
      <div v-if="bugOpen" class="fixed inset-0 z-[70] grid place-items-center p-4" @click.self="bugOpen = false">
        <div class="absolute inset-0 bg-black/70 backdrop-blur-sm"></div>
        <div class="relative w-full max-w-md rounded-2xl border border-white/15 bg-gradient-to-br from-slate-900 to-slate-800 shadow-2xl p-5">
          <div class="flex items-center gap-2.5 mb-3">
            <span class="grid place-items-center h-9 w-9 rounded-lg bg-rose-500/15 border border-rose-400/25 text-rose-300">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" class="h-5 w-5"><path d="M8 2l1.5 2.5M16 2l-1.5 2.5"/><rect x="7" y="6" width="10" height="12" rx="5"/><path d="M12 10v6M4 10h3M17 10h3M4 15h3M17 15h3"/></svg>
            </span>
            <div class="flex-1">
              <h3 class="font-display font-bold text-white leading-tight">Reportar un bug</h3>
              <p class="text-[11px] text-slate-400">Contanos qué pasó y lo revisamos</p>
            </div>
            <button @click="bugOpen = false" class="h-8 w-8 grid place-items-center rounded-lg text-slate-400 hover:text-white hover:bg-white/10 transition">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="h-5 w-5"><path d="M6 18 18 6M6 6l12 12"/></svg>
            </button>
          </div>
          <textarea v-model="bugMsg" rows="4" maxlength="2000" placeholder="¿Qué salió mal? ¿En qué parte?" class="w-full text-sm rounded-xl bg-black/30 border border-white/10 text-slate-100 placeholder:text-slate-500 px-3 py-2.5 focus:outline-none focus:ring-2 focus:ring-violet-400/30 focus:border-violet-400/30 transition resize-none"></textarea>
          <input v-model="bugContact" type="text" maxlength="200" placeholder="Contacto (opcional): mail o @usuario" class="mt-2 w-full text-sm rounded-xl bg-black/30 border border-white/10 text-slate-100 placeholder:text-slate-500 px-3 py-2 focus:outline-none focus:ring-2 focus:ring-violet-400/30 focus:border-violet-400/30 transition" />

          <input ref="bugImageInput" type="file" accept="image/*" class="hidden" @change="onBugImageSelected" />
          <div v-if="!bugImagePreview" class="mt-2">
            <button @click="$refs.bugImageInput.click()" type="button" class="w-full text-xs font-semibold rounded-xl border border-dashed border-white/15 text-slate-400 hover:text-white hover:border-white/30 transition px-3 py-2.5 flex items-center justify-center gap-2">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" class="h-4 w-4"><rect x="3" y="3" width="18" height="18" rx="2"/><circle cx="8.5" cy="8.5" r="1.5"/><path d="M21 15l-5-5L5 21"/></svg>
              Adjuntar una captura (opcional)
            </button>
          </div>
          <div v-else class="mt-2 relative inline-block">
            <img :src="bugImagePreview" alt="Captura adjunta" class="h-20 rounded-lg border border-white/10 object-cover" />
            <button @click="clearBugImage" type="button" class="absolute -top-2 -right-2 h-6 w-6 grid place-items-center rounded-full bg-slate-900 border border-white/15 text-slate-300 hover:text-white transition">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="h-3.5 w-3.5"><path d="M6 18 18 6M6 6l12 12"/></svg>
            </button>
          </div>

          <div class="mt-3 flex justify-end gap-2">
            <button @click="bugOpen = false" class="px-4 py-2 rounded-xl text-sm font-semibold text-slate-300 hover:text-white hover:bg-white/5 transition">Cancelar</button>
            <button @click="submitBug" :disabled="bugBusy" class="px-4 py-2 rounded-xl text-sm font-bold text-white bg-gradient-to-r from-indigo-500 to-purple-500 hover:brightness-110 active:scale-95 transition disabled:opacity-60">{{ bugBusy ? 'Enviando…' : 'Enviar reporte' }}</button>
          </div>
        </div>
      </div>
    </Teleport>

    <!-- ───────── Popup de Objetivos (desafíos) ───────── -->
    <ChallengesModal v-if="!embedded" :open="challengesOpen" @close="challengesOpen = false" />

    <!-- ───────── Hover card estilo Steam sobre los avatares del rail ───────── -->
    <Teleport to="body">
      <div v-if="hover.id" class="fixed z-[60] pointer-events-none" :style="{ top: hover.top + 'px', right: hover.right + 'px' }">
        <ProfileHoverCard :user-id="hover.id" :name="hover.name" :avatar-url="hover.avatarUrl" />
      </div>
    </Teleport>
  </div>
</template>

<style scoped>
/* Scroll invisible: nunca reserva ancho ni corre el contenido al aparecer/hover. */
.rail-scroll { scrollbar-width: none; -ms-overflow-style: none; }
.rail-scroll::-webkit-scrollbar { display: none; width: 0; height: 0; }

/* Transición al abrir/cerrar: en mobile (panel full-screen) es un slide-up
   sutil; en desktop (card flotante) mantiene el fade+scale de siempre. */
.dock-pop-enter-active, .dock-pop-leave-active { transition: opacity .2s ease, transform .2s ease; }
.dock-pop-enter-from, .dock-pop-leave-to { opacity: 0; transform: translateY(24px); }
@media (min-width: 1024px) {
  .dock-pop-enter-from, .dock-pop-leave-to { transform: translateY(8px) scale(.96); }
}

/* Solo en desktop el panel se centra entre el header y el borde de la pantalla
   (en mobile ocupa toda la pantalla, ver clases inset-0 de arriba). */
/* Embebido en /social: alto fijo (pantalla menos top bar, tabs y tab bar) para
   que la lista scrollee adentro y el compose del chat quede siempre a mano. */
.fd-embedded { height: calc(100dvh - var(--shell-topbar-h, 56px) - var(--shell-tabbar-h, 64px) - env(safe-area-inset-top, 0px) - env(safe-area-inset-bottom, 0px) - 150px); min-height: 380px; }
@media (min-width: 1024px) { .fd-embedded { height: 620px; } }
@media (min-width: 1024px) {
  .fd-dock-panel { top: var(--fd-top, 90px); bottom: var(--fd-bottom, 80px); }
}

/* ── Ventana de chat flotante (compu) ── */
.fd-float {
  bottom: 0; width: 360px; height: min(500px, calc(100vh - 110px));
  background: linear-gradient(180deg, #111735, #0b1024);
  border-color: rgba(252, 211, 77, .28);
  box-shadow: 0 -12px 40px rgba(0, 0, 0, .55);
  transition: height .28s cubic-bezier(.16, 1, .3, 1), right .28s cubic-bezier(.16, 1, .3, 1), border-color .2s;
}
.fd-float.is-min { height: 60px; cursor: pointer; }
.fd-float.is-min.has-new { border-color: #fcd34d; animation: fd-float-new 1.6s ease-in-out infinite; }
@keyframes fd-float-new { 50% { box-shadow: 0 -6px 24px rgba(252, 211, 77, .35); } }
.fd-float-bar {
  display: flex; align-items: center; gap: 10px; height: 60px; flex-shrink: 0; padding: 0 8px 0 12px;
  background: linear-gradient(90deg, #1a2250, #141a38); border-bottom: 1px solid rgba(255, 255, 255, .06);
}
.fd-float-btn { width: 36px; height: 36px; flex-shrink: 0; display: grid; place-items: center; border-radius: 10px; color: #cbd5e1; transition: background .15s, color .15s; }
.fd-float-btn:hover { background: rgba(255, 255, 255, .1); color: #fff; }
.fd-float-btn:focus-visible { outline: 2px solid #fcd34d; outline-offset: 1px; }
.fd-float-enter-active { transition: transform .38s cubic-bezier(.22, 1.2, .36, 1), opacity .25s; }
.fd-float-leave-active { transition: transform .22s ease, opacity .18s ease; }
.fd-float-enter-from, .fd-float-leave-to { transform: translateY(40px); opacity: 0; }

/* ── Presencia ── */
.fd-dot-play { box-shadow: 0 0 0 0 rgba(252, 211, 77, .7); animation: fd-dot 1.6s ease-out infinite; }
@keyframes fd-dot { 70% { box-shadow: 0 0 0 6px rgba(252, 211, 77, 0); } 100% { box-shadow: 0 0 0 0 rgba(252, 211, 77, 0); } }
.fd-ring-play { box-shadow: 0 0 0 2px #fcd34d, 0 0 14px rgba(252, 211, 77, .35); }
.fd-ring-on { animation: fd-on 1.6s ease-out; }
@keyframes fd-on {
  0% { box-shadow: 0 0 0 0 rgba(74, 222, 128, .9); }
  60% { box-shadow: 0 0 0 10px rgba(74, 222, 128, 0); }
  100% { box-shadow: 0 0 0 0 rgba(74, 222, 128, 0); }
}
.fd-row-play { background: rgba(252, 211, 77, .07); box-shadow: inset 3px 0 0 #fcd34d; }
.fd-row-play:hover { background: rgba(252, 211, 77, .12); }

/* Globito rojo: salta cada vez que cambia el número (se re-monta con :key) */
.fd-bump { animation: fd-bump .5s cubic-bezier(.34, 1.56, .64, 1); }
@keyframes fd-bump { 0% { transform: scale(.4); } 60% { transform: scale(1.3); } 100% { transform: scale(1); } }

/* ── Chat ── */
.fd-msg { border-radius: 16px; line-height: 1.35; }
.fd-msg-peer { background: #1b2148; border: 1px solid rgba(255, 255, 255, .06); color: #eef1ff; border-bottom-left-radius: 5px; }
.fd-msg-own { background: linear-gradient(180deg, #fde68a, #f59e0b); color: #2a1700; font-weight: 600; border-bottom-right-radius: 5px; box-shadow: 0 4px 14px rgba(245, 158, 11, .18); }
.fd-msg-in { animation: fd-in .42s cubic-bezier(.22, 1.2, .36, 1); transform-origin: bottom left; }
.fd-msg-out { animation: fd-out .38s cubic-bezier(.22, 1.2, .36, 1); transform-origin: bottom right; }
@keyframes fd-in { from { opacity: 0; transform: translateY(10px) scale(.85); } }
@keyframes fd-out { from { opacity: 0; transform: translate(14px, 12px) scale(.8); } }
.fd-ticks.is-read { color: #15803d; animation: fd-seen .4s ease; }
@keyframes fd-seen { 50% { transform: scale(1.35); } }

.fd-dots { display: inline-flex; gap: 4px; }
.fd-dots i { width: 7px; height: 7px; border-radius: 50%; background: #9aa3c0; animation: fd-dot-b 1.2s ease-in-out infinite; }
.fd-dots i:nth-child(2) { animation-delay: .15s; }
.fd-dots i:nth-child(3) { animation-delay: .3s; }
@keyframes fd-dot-b { 0%, 60%, 100% { transform: none; opacity: .5; } 30% { transform: translateY(-4px); opacity: 1; } }
.fd-typing-enter-active, .fd-typing-leave-active { transition: opacity .2s, transform .25s cubic-bezier(.22, 1.2, .36, 1); }
.fd-typing-enter-from, .fd-typing-leave-to { opacity: 0; transform: translateY(8px) scale(.9); }

.fd-chip { min-height: 36px; padding: 0 14px; border-radius: 999px; background: rgba(255, 255, 255, .06); border: 1px solid rgba(255, 255, 255, .08); color: #eef1ff; font-size: 14px; font-weight: 800; transition: transform .15s, background .15s; }
.fd-chip:hover { background: rgba(252, 211, 77, .14); border-color: rgba(252, 211, 77, .35); }
.fd-chip:active { transform: scale(.9); }
.fd-send { background: linear-gradient(180deg, #fde68a, #f59e0b); animation: fd-send .35s cubic-bezier(.34, 1.56, .64, 1); }
@keyframes fd-send { 40% { transform: translateX(4px) rotate(-8deg) scale(.92); } }

@media (prefers-reduced-motion: reduce) {
  .fd-float, .fd-float.is-min.has-new { transition: none; animation: none; }
  .fd-dot-play, .fd-ring-on, .fd-bump, .fd-msg-in, .fd-msg-out, .fd-ticks.is-read, .fd-dots i, .fd-send { animation: none; }
}
</style>
