/**
 * SECCIONES DE LA NAVEGACIÓN PRINCIPAL — una sola fuente para la tab bar
 * mobile (TabBar.vue) y la barra lateral de escritorio (DesktopSidebar.vue).
 * Sumar/sacar una sección acá la cambia en las dos.
 *  - match: prefijos de ruta que dejan la sección "activa" ('/' sólo exacto).
 *  - center: la sección JUGAR (disco navy con borde dorado).
 */
export const NAV_TABS = [
  { key: 'tienda', to: '/tienda', label: 'Tienda', match: ['/tienda', '/pricing'] },
  { key: 'coleccion', to: '/coleccion', label: 'Colección', match: ['/coleccion', '/colecciones', '/camino', '/profile-edit'] },
  // JUGAR lleva a la lista de juegos (/play/points), no al inicio: el inicio (partidos,
  // ranking, perfil) se abre con el logo. Los invitados no tienen /play/points (pide
  // cuenta): para ellos sigue yendo al inicio, que tiene los juegos sin cuenta.
  { key: 'jugar', to: '/play/points', toGuest: '/', label: 'Jugar', match: ['/play/points', '/games'], center: true },
  { key: 'pase', to: '/rewards', label: 'Pase', match: ['/rewards', '/racha', '/logros'] },
  { key: 'social', to: '/social', label: 'Social', match: ['/social', '/leaderboards', '/competiciones', '/leagues', '/teams', '/team', '/messages', '/notifications'] },
]

/** Adónde lleva la sección según haya sesión o no. */
export function tabTarget(tab, loggedIn) {
  return (!loggedIn && tab.toGuest) ? tab.toGuest : tab.to
}

/** ¿La ruta `path` cae dentro de la sección `tab`? */
export function isTabActive(tab, path) {
  const p = path || ''
  return tab.match.some(m => (m === '/' ? p === '/' : (p === m || p.startsWith(m + '/'))))
}
