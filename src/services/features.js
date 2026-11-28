/**
 * FLAGS DE FUNCIONALIDADES (build-time, variables VITE_*).
 * Todo lo que no entra en esta versión queda en el código pero apagado.
 *
 * PRODE (pronósticos de partidos reales): afuera del lanzamiento en tiendas.
 *  - VITE_PRODE_ENABLED=1 lo vuelve a prender. Apagado por defecto.
 *  - Apagado: /prode y /pronosticos redirigen a /competiciones, los logros
 *    prode_* no se muestran en el catálogo, y cualquier entrada nueva a Prode
 *    (pestaña "Pronósticos", tarjetas del inicio, menús) tiene que chequear
 *    PRODE_ENABLED antes de renderizarse.
 *  - Las vistas de partidos de las ligas (/competiciones, /leagues/:slug)
 *    NO dependen de este flag: siguen siempre visibles.
 */
const flag = (v) => v === '1' || v === 'true'

export const PRODE_ENABLED = flag(import.meta.env.VITE_PRODE_ENABLED)

/** Códigos de logro que pertenecen a Prode (prefijo prode_). */
export function isProdeAchievement(code) {
  return typeof code === 'string' && code.startsWith('prode_')
}
