/**
 * Flujo de compra compartido por la Tienda, la hoja de Balones y el resumen.
 *
 *   const flow = usePurchaseFlow()
 *   flow.mode          'native' | 'web' | 'soon'
 *   flow.priceOf(id, usd)   precio local de la tienda (nativo) o "USD 4,99"
 *   flow.buy(id, { label, check })   compra; en nativo espera al webhook con `check`
 *   flow.busy          id en curso (o null)
 *
 * Nativo: tienda (RevenueCat) → el servidor acredita por webhook → refrescamos saldo.
 * Web: Mercado Pago (redirige). Sin claves/SQL: "Próximamente".
 */
import { ref } from 'vue'
import { iapMode, getStorePrices, buyProduct } from '../../services/iap'
import { formatUsd } from '../../services/iap-catalog'
import { pushSuccessToast, pushErrorToast, pushInfoToast } from '../../stores/notifications'
import { success, error as hapticError, tap } from '../../services/haptics'
import { loadShellStats, shellState } from '../shell/shell-state'

// Web: Mercado Pago necesita el SQL (iap_products.price_ars) y el webhook. Se prende con flag.
const WEB_PACKS = String(import.meta.env.VITE_WEB_PACKS_ENABLED || '').toLowerCase() === 'true'

export function usePurchaseFlow() {
  const mode = iapMode()
  const prices = ref({})
  const busy = ref(null)

  async function loadPrices(ids) {
    if (mode !== 'native') return
    try { prices.value = { ...prices.value, ...(await getStorePrices(ids)) } } catch { /* precio base */ }
  }

  function priceOf(id, usd) {
    return prices.value[id]?.priceString || formatUsd(usd)
  }

  /** ¿Se puede comprar acá? (en web, sólo con el checkout de Mercado Pago habilitado). */
  const canBuy = mode === 'native' || (mode === 'web' && WEB_PACKS)

  /** Compra. `check()` → true cuando el servidor ya acreditó (para cortar la espera). */
  async function buy(id, { label = 'tu compra', check = null } = {}) {
    if (busy.value) return false
    tap()
    if (!canBuy) { pushInfoToast(mode === 'web' ? 'Muy pronto en la web. Ya podés comprarlo desde la app.' : 'Las compras llegan muy pronto'); return false }
    busy.value = id
    try {
      if (mode === 'web') {
        const { startProductCheckout } = await import('../../services/checkout')
        await startProductCheckout(id)   // redirige a Mercado Pago
        return true
      }
      const res = await buyProduct(id)
      if (res.cancelled) return false
      if (!res.ok) { hapticError(); pushErrorToast('No se pudo completar la compra. No se te cobró nada.'); return false }
      pushInfoToast('¡Listo! Acreditando ' + label + '…', 3000)
      const before = shellState.stats.balones || 0
      const { waitForServer } = await import('../../services/iap')
      const done = await waitForServer(async () => {
        await loadShellStats(true)
        if (check) return await check()
        return (shellState.stats.balones || 0) > before
      })
      if (done) { success(); pushSuccessToast('¡Ya tenés ' + label + '!') }
      else pushInfoToast('La tienda confirmó tu compra. Se acredita en unos minutos.', 6000)
      return true
    } catch (e) {
      hapticError()
      pushErrorToast(e?.message || 'No se pudo completar la compra')
      return false
    } finally {
      busy.value = null
    }
  }

  return { mode, canBuy, prices, busy, loadPrices, priceOf, buy }
}
