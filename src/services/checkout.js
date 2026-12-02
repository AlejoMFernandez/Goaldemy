import { supabase } from './supabase'
import { getAuthUser } from './auth'
import { invalidatePlanCache } from './premium'

/**
 * Checkout WEB (Mercado Pago / Stripe). En la app nativa NO se usa: las compras van
 * por la tienda (services/iap.js) — Apple no permite mandar a pagar afuera.
 * period: 'monthly' | 'annual'.
 */
// mode: 'auto' = suscripción con débito automático (preapproval; MP exige el mail exacto
// de la cuenta que paga) · 'once' = pago único de 1 o 12 meses (Checkout Pro: cualquier
// cuenta de MP, tarjeta o efectivo; no se renueva solo).
export async function startCheckout(planSlug, provider = 'mercadopago', billingEmail = null, period = 'monthly', mode = 'auto') {
  const { id } = getAuthUser() || {}
  if (!id) throw new Error('No autenticado')

  const body = { plan_slug: planSlug, provider, period }
  if (mode === 'once') body.mode = 'once'
  if (billingEmail) body.billing_email = billingEmail

  const { data, error } = await supabase.functions.invoke('create-checkout', {
    body,
  })

  if (error) throw new Error(error.message || 'Error al crear checkout')
  if (data?.error) throw new Error(data.error)
  if (!data?.url) throw new Error('No se recibió URL de checkout')

  window.location.href = data.url
}

/** Compra suelta en la web (pack de Balones, pack de inicio, Platea) con Mercado Pago. */
export async function startProductCheckout(productId) {
  const { id } = getAuthUser() || {}
  if (!id) throw new Error('No autenticado')
  const { data, error } = await supabase.functions.invoke('create-checkout', { body: { product_id: productId, provider: 'mercadopago' } })
  if (error) throw new Error(error.message || 'Error al crear el pago')
  if (data?.error) throw new Error(data.error)
  if (!data?.url) throw new Error('No se recibió URL de pago')
  window.location.href = data.url
}

export async function handleReturnFromCheckout() {
  const params = new URLSearchParams(window.location.search)
  const result = params.get('result')

  if (!result) return null

  if (result === 'cancelled') {
    return { status: 'cancelled' }
  }

  invalidatePlanCache()

  if (result === 'stripe') {
    return { status: 'success', provider: 'stripe' }
  }
  if (result === 'mp') {
    return { status: 'success', provider: 'mercadopago' }
  }
  if (result === 'pending') {
    return { status: 'pending', provider: 'mercadopago' }
  }

  return null
}
