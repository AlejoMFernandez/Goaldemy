/**
 * ESTADO DE LA BARRA LATERAL DE ESCRITORIO (≥1024px).
 * - collapsed: sólo íconos. Se recuerda la elección del usuario (localStorage);
 *   si nunca eligió, arranca contraída en pantallas angostas (<1280px).
 * - App.vue lee navWidth() para correr el contenido y los elementos full-bleed.
 */
import { reactive } from 'vue'

const KEY = 'fulvo:nav_collapsed'
export const NAV_W_EXPANDED = 248
export const NAV_W_COLLAPSED = 84

function initialCollapsed() {
  try {
    const v = localStorage.getItem(KEY)
    if (v === '1') return true
    if (v === '0') return false
  } catch {}
  return typeof window !== 'undefined' && window.innerWidth < 1280
}

export const desktopNav = reactive({
  collapsed: initialCollapsed(),
  searchOpen: false,
})

export function navWidth() {
  return desktopNav.collapsed ? NAV_W_COLLAPSED : NAV_W_EXPANDED
}

export function toggleNavCollapsed() {
  desktopNav.collapsed = !desktopNav.collapsed
  try { localStorage.setItem(KEY, desktopNav.collapsed ? '1' : '0') } catch {}
}
