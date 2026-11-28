// CORS para funciones que llama la app: la web (FRONTEND_URL, puede ser una
// lista separada por comas) + la app nativa de Capacitor (Android sirve desde
// https://localhost, iOS desde capacitor://localhost). Sin FRONTEND_URL → '*'.
const ALLOWED_ORIGINS = [
  ...(Deno.env.get('FRONTEND_URL') || '').split(',').map((s) => s.trim()).filter(Boolean),
  'capacitor://localhost', 'https://localhost', 'http://localhost',
]

export function corsFor(req: Request): Record<string, string> {
  const origin = req.headers.get('Origin') || ''
  const allowAll = !Deno.env.get('FRONTEND_URL')
  return {
    'Access-Control-Allow-Origin': allowAll ? '*' : (ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0]),
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
  }
}
