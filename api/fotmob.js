/**
 * GET /api/fotmob — proxy de FotMob con lista blanca (Vercel Function, Node).
 * La lógica está en api/_lib/fotmob-core.js (la comparte el dev server de Vite).
 */
import { handleFotmob } from './_lib/fotmob-core.js'

export const config = { maxDuration: 15 }

export default {
  async fetch(request) {
    const { status, headers, body } = await handleFotmob({ method: request.method, url: request.url })
    return new Response(request.method === 'HEAD' || status === 204 ? null : body, { status, headers })
  },
}
