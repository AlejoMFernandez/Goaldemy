/**
 * SERVICIO DE MENSAJES DIRECTOS
 * 
 * Sistema de mensajería privada 1-a-1 entre usuarios.
 * 
 * CARACTERÍSTICAS:
 * - Conversaciones privadas entre 2 usuarios
 * - Realtime: mensajes instantáneos via Supabase
 * - Marcado de leído/no leído (campo 'read')
 * - Lista de conversaciones recientes con último mensaje y contador de no leídos
 * 
 * TABLA DE BASE DE DATOS:
 * - direct_messages: { id, sender_id, recipient_id, content, read, created_at }
 * - RLS: Solo el sender y recipient pueden ver sus mensajes
 * - Moderación (services/moderation.js + SQL 2026-11-28-moderacion-chat):
 *   no ves mensajes de quien bloqueaste ni los ocultos; el insert tapa
 *   insultos con **** o rechaza odio/amenazas.
 * 
 * FLUJO DE CONVERSACIÓN:
 * 1. fetchConversation(peerId) - Carga historial de mensajes con un peer
 * 2. subscribeConversation(peerId, handlers) - Escucha nuevos mensajes en tiempo real
 * 3. sendDirectMessage(toUserId, content) - Envía mensaje
 * 4. markConversationRead(peerId) - Marca todos los mensajes de ese peer como leídos
 * 
 * LISTA DE CONVERSACIONES:
 * - fetchRecentConversations() retorna array de conversaciones ordenadas por última actividad
 * - Cada entrada incluye: peer_id, último mensaje, contador de no leídos, display_name, avatar
 * 
 * REALTIME:
 * - subscribeConversation() escucha INSERTs y UPDATEs
 * - Soporta handlers.onInsert y handlers.onUpdate
 * - Se auto-desuscribe cuando se desmonta el componente
 */
import { supabase } from './supabase'
import { getPublicProfilesByIds } from './user-profiles'
import { checkText, friendlyChatError, REJECT_MESSAGE, getBlockedIds } from './moderation'

/**
 * Helper: Obtiene el ID del usuario actual autenticado
 */
async function me() { try { return (await supabase.auth.getUser())?.data?.user?.id || null } catch { return null } }

/**
 * Envía un mensaje directo a otro usuario
 * @param {string} toUserId - UUID del destinatario
 * @param {string} content - Contenido del mensaje
 */
export async function sendDirectMessage(toUserId, content) {
  const sender = await me()
  if (!sender) throw new Error('Not authenticated')
  const payload = { sender_id: sender, recipient_id: toUserId, content: (content||'').trim() }
  if (!payload.content) throw new Error('Mensaje vacío')
  // Aviso previo: el servidor igual lo rechazaría (trigger de moderación).
  if (checkText(payload.content) === 'reject') throw new Error(REJECT_MESSAGE)
  const { data: row, error } = await supabase.from('direct_messages').insert([payload]).select().maybeSingle()
  if (error) throw new Error(friendlyChatError(error))
  try {
    const { checkChatMasterAchievement } = await import('./social-achievements')
    await checkChatMasterAchievement()
  } catch {}
  // masked = el servidor tapó palabras con ****
  return { row: row || null, masked: !!row && row.content !== payload.content }
}

export async function fetchConversation(peerId, limit = 200) {
  const uid = await me()
  if (!uid || !peerId) return { data: [] }
  const { data, error } = await supabase
    .from('direct_messages')
    .select('*')
    .or(`and(sender_id.eq.${uid},recipient_id.eq.${peerId}),and(sender_id.eq.${peerId},recipient_id.eq.${uid})`)
    .order('created_at', { ascending: true })
    .limit(limit)
  if (error) return { data: [], error }
  const rows = data || []
  // Enrich with names/avatars for the two participants
  try {
    const { data: profs } = await getPublicProfilesByIds([uid, peerId])
    const map = {}; for (const p of profs||[]) map[p.id] = p
    for (const m of rows) {
      const p = map[m.sender_id]; if (p) { m.display_name = p.display_name; m.avatar_url = p.avatar_url; m.email = p.email }
    }
  } catch {}
  return { data: rows }
}

export function subscribeConversation(peerId, handlers) {
  // handlers can be a function (onInsert) or an object { onInsert, onUpdate }
  const onInsert = typeof handlers === 'function' ? handlers : handlers?.onInsert
  const onUpdate = typeof handlers === 'object' ? handlers?.onUpdate : undefined
  const channel = supabase.channel(`dm:${peerId || 'all'}`)
  // Filtro en el servidor: sólo los mensajes de esta conversación (RLS ya
  // limita a los que me involucran; peerId en sender o recipient = este chat).
  // Realtime admite un solo filtro por listener: dos listeners por evento.
  const filters = peerId ? [`sender_id=eq.${peerId}`, `recipient_id=eq.${peerId}`] : [undefined]
  for (const filter of filters) {
    channel.on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'direct_messages', ...(filter ? { filter } : {}) }, payload => {
      const row = payload?.new
      if (!row || !onInsert) return
      onInsert(row)
    })
    channel.on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'direct_messages', ...(filter ? { filter } : {}) }, payload => {
      const row = payload?.new
      if (!row || !onUpdate) return
      onUpdate(row)
    })
  }
  channel.subscribe()
  return () => { try { channel.unsubscribe() } catch {} }
}

export async function markConversationRead(peerId) {
  const uid = await me(); if (!uid) return
  await supabase
    .from('direct_messages')
    .update({ read: true })
    .eq('recipient_id', uid)
    .eq('sender_id', peerId)
}

// Fetch recent conversations (peers) for current user, with last message and unread count per peer
export async function fetchRecentConversations(limitPeers = 30) {
  const uid = await me(); if (!uid) return { data: [] }
  // 1) Fetch last N messages involving me (both directions)
  const { data: msgs, error } = await supabase
    .from('direct_messages')
    .select('*')
    .or(`sender_id.eq.${uid},recipient_id.eq.${uid}`)
    .order('created_at', { ascending: false })
    .limit(1000)
  if (error) return { data: [], error }

  // 2) Build threads: for each peer id, pick latest message and compute unread counter from a second query
  const threadsMap = {}
  for (const m of (msgs || [])) {
    const peer = m.sender_id === uid ? m.recipient_id : m.sender_id
    if (!peer) continue
    if (!threadsMap[peer]) threadsMap[peer] = { peer_id: peer, last: m, last_from_me: m.sender_id === uid }
  }
  let peers = Object.values(threadsMap)
  // Sin conversaciones con gente que bloqueaste (sus mensajes ya no llegan por RLS).
  try {
    const blocked = await getBlockedIds()
    if (blocked.size) peers = peers.filter(p => !blocked.has(p.peer_id))
  } catch {}
  // Cap to limitPeers
  if (peers.length > limitPeers) peers = peers.slice(0, limitPeers)
  const peerIds = peers.map(p => p.peer_id)

  // 3) Unread counts for messages where I am recipient and read=false
  const { data: unreadRows } = await supabase
    .from('direct_messages')
    .select('sender_id')
    .eq('recipient_id', uid)
    .eq('read', false)
  const unreadMap = {}
  for (const r of (unreadRows || [])) unreadMap[r.sender_id] = (unreadMap[r.sender_id] || 0) + 1

  // 4) Enrich with profiles
  let profiles = []
  try {
    const { data: profs } = await getPublicProfilesByIds(peerIds)
    profiles = profs || []
  } catch {}
  const profMap = {}; for (const p of profiles) profMap[p.id] = p

  const result = peers.map(p => ({
    peer_id: p.peer_id,
    last: p.last,
    last_from_me: !!p.last_from_me,
    unread: unreadMap[p.peer_id] || 0,
    profile: profMap[p.peer_id] || { id: p.peer_id }
  }))
  return { data: result }
}

export async function fetchUnreadCountFrom(peerId) {
  const uid = await me(); if (!uid) return { data: 0 }
  const { data, error } = await supabase
    .from('direct_messages')
    .select('id', { count: 'exact', head: true })
    .eq('recipient_id', uid)
    .eq('sender_id', peerId)
    .eq('read', false)
  return { data: data?.length || 0, error }
}

/**
 * "Escribiendo…" en vivo, sin tocar la base: canal broadcast de Supabase
 * compartido por los dos de la charla (ids ordenados → mismo nombre de canal).
 *
 *   const t = openTypingChannel(myId, peerId, (isTyping) => { … })
 *   t.ping()   // llamalo en cada tecla (tiene su propio antirrebote)
 *   t.stop()   // al enviar
 *   t.close()  // al salir del chat
 */
export function openTypingChannel(myId, peerId, onPeerTyping) {
  if (!myId || !peerId) return { ping() {}, stop() {}, close() {} }
  const name = 'typing:' + [myId, peerId].sort().join(':')
  const ch = supabase.channel(name, { config: { broadcast: { self: false } } })
  let hideTimer = null
  let lastSent = 0
  ch.on('broadcast', { event: 'typing' }, ({ payload }) => {
    if (!payload || payload.from !== peerId) return
    clearTimeout(hideTimer)
    if (payload.on) {
      onPeerTyping(true)
      hideTimer = setTimeout(() => onPeerTyping(false), 4000)
    } else {
      onPeerTyping(false)
    }
  })
  ch.subscribe()
  const send = (on) => { try { ch.send({ type: 'broadcast', event: 'typing', payload: { from: myId, on } }) } catch {} }
  return {
    ping() {
      const now = Date.now()
      if (now - lastSent < 2000) return
      lastSent = now
      send(true)
    },
    stop() { lastSent = 0; send(false) },
    close() { clearTimeout(hideTimer); try { ch.unsubscribe() } catch {} },
  }
}
