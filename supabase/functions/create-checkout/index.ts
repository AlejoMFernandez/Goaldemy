import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

// Error con mensaje apto para el usuario. Cualquier otro error (MP, Stripe,
// base) se loguea y al cliente le llega un mensaje genérico (S2).
class UserError extends Error {}

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_ANON_KEY')!,
      { global: { headers: { Authorization: req.headers.get('Authorization')! } } }
    )

    const { data: { user }, error: authError } = await supabase.auth.getUser()
    if (authError || !user) {
      return new Response(JSON.stringify({ error: 'No autenticado' }), {
        status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const { plan_slug, provider, billing_email, period, product_id, mode } = await req.json()
    const frontendUrlEarly = Deno.env.get('FRONTEND_URL') || 'http://localhost:5173'

    // Compra suelta (pack de Balones, pack de inicio, Platea) con Mercado Pago Checkout Pro.
    // El precio sale de iap_products (servidor), nunca del cliente.
    if (product_id) {
      const adminDb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!)
      const { data: prod } = await adminDb.from('iap_products').select('*').eq('product_id', String(product_id)).eq('active', true).maybeSingle()
      if (!prod || prod.kind === 'subscription' || !prod.price_ars) {
        return new Response(JSON.stringify({ error: 'Producto no disponible en la web' }), {
          status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        })
      }
      if (prod.kind === 'starter') {
        const { data: flag } = await adminDb.from('user_purchase_flags').select('flag').eq('user_id', user.id).eq('flag', 'starter_pack').maybeSingle()
        if (flag) {
          return new Response(JSON.stringify({ error: 'Ya compraste el pack de inicio' }), {
            status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
          })
        }
      }
      const url = await createMercadoPagoPreference(prod, user, frontendUrlEarly)
      return new Response(JSON.stringify({ url }), { headers: { ...corsHeaders, 'Content-Type': 'application/json' } })
    }

    if (!plan_slug || !provider) {
      return new Response(JSON.stringify({ error: 'Faltan parámetros' }), {
        status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    // Mail de facturación opcional: permite pagar con una cuenta de Mercado Pago
    // cuyo e-mail sea distinto al de Fulvo. Si no viene o es inválido, usamos el de la cuenta.
    const emailRe = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
    if (billing_email && !emailRe.test(String(billing_email).trim())) {
      return new Response(JSON.stringify({ error: 'El e-mail de facturación no es válido' }), {
        status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }
    const payerEmail = billing_email ? String(billing_email).trim() : user.email

    const adminSupabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    )

    const { data: plan } = await adminSupabase
      .from('plans')
      .select('*')
      .eq('slug', plan_slug)
      .single()

    if (!plan || plan.price_usd_cents === 0) {
      return new Response(JSON.stringify({ error: 'Plan inválido' }), {
        status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const frontendUrl = Deno.env.get('FRONTEND_URL') || 'http://localhost:5173'
    let checkoutUrl = ''

    if (provider === 'mercadopago' && mode === 'once') {
      // Pago único (Checkout Pro): no pide que el mail de MP coincida con el de FULVO.
      checkoutUrl = await createMercadoPagoPlanPass(plan, user, frontendUrl, period === 'annual')
    } else if (provider === 'mercadopago') {
      checkoutUrl = await createMercadoPagoCheckout(plan, user, frontendUrl, payerEmail, period === 'annual')
    } else if (provider === 'stripe') {
      checkoutUrl = await createStripeCheckout(plan, user, frontendUrl, period === 'annual')
    } else {
      return new Response(JSON.stringify({ error: 'Proveedor inválido' }), {
        status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    return new Response(JSON.stringify({ url: checkoutUrl }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  } catch (e) {
    console.error('create-checkout error:', e)
    const msg = e instanceof UserError ? e.message : 'No pudimos iniciar el pago. Probá de nuevo en un rato.'
    return new Response(JSON.stringify({ error: msg }), {
      status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
})

async function createMercadoPagoCheckout(plan: any, user: any, frontendUrl: string, payerEmail: string, annual = false) {
  const accessToken = Deno.env.get('MERCADOPAGO_ACCESS_TOKEN')
  if (!accessToken) throw new Error('MERCADOPAGO_ACCESS_TOKEN no configurado')
  if (annual && !plan.price_ars_annual) throw new UserError('El plan anual todavía no está disponible')

  const body = {
    reason: `Fulvo ${plan.name}${annual ? ' anual' : ''}`,
    auto_recurring: {
      frequency: annual ? 12 : 1,
      frequency_type: 'months',
      transaction_amount: (annual ? plan.price_ars_annual : plan.price_ars) / 100,
      currency_id: 'ARS',
    },
    payer_email: payerEmail,
    back_url: `${frontendUrl}/pricing?result=mp`,
    external_reference: JSON.stringify({ user_id: user.id, plan_slug: plan.slug }),
  }

  const res = await fetch('https://api.mercadopago.com/preapproval', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Authorization': `Bearer ${accessToken}`,
    },
    body: JSON.stringify(body),
  })

  const data = await res.json()
  if (!res.ok) throw new Error(data.message || 'Error creando suscripción en MP')

  return data.init_point
}

async function createStripeCheckout(plan: any, user: any, frontendUrl: string, annual = false) {
  const secretKey = Deno.env.get('STRIPE_SECRET_KEY')
  if (!secretKey) throw new Error('STRIPE_SECRET_KEY no configurado')

  const stripePriceId = annual ? plan.stripe_price_id_annual : plan.stripe_price_id
  if (!stripePriceId) throw new Error('stripe_price_id no configurado para este plan')

  const params = new URLSearchParams({
    'mode': 'subscription',
    'success_url': `${frontendUrl}/pricing?result=stripe&session_id={CHECKOUT_SESSION_ID}`,
    'cancel_url': `${frontendUrl}/pricing?result=cancelled`,
    'customer_email': user.email,
    'line_items[0][price]': stripePriceId,
    'line_items[0][quantity]': '1',
    'metadata[user_id]': user.id,
    'metadata[plan_slug]': plan.slug,
    'subscription_data[metadata][user_id]': user.id,
    'subscription_data[metadata][plan_slug]': plan.slug,
  })

  const res = await fetch('https://api.stripe.com/v1/checkout/sessions', {
    method: 'POST',
    headers: {
      'Authorization': `Basic ${btoa(secretKey + ':')}`,
      'Content-Type': 'application/x-www-form-urlencoded',
    },
    body: params.toString(),
  })

  const data = await res.json()
  if (!res.ok) throw new Error(data.error?.message || 'Error creando sesión de Stripe')

  return data.url
}

/** Pago único (Checkout Pro). El webhook (tópico 'payment') acredita al aprobarse. */
async function createMercadoPagoPreference(prod: any, user: any, frontendUrl: string) {
  const accessToken = Deno.env.get('MERCADOPAGO_ACCESS_TOKEN')
  if (!accessToken) throw new Error('MERCADOPAGO_ACCESS_TOKEN no configurado')
  const title = prod.kind === 'balones' ? `FULVO · ${prod.balones} Balones de Oro`
    : prod.kind === 'starter' ? 'FULVO · Pack de inicio'
    : prod.kind === 'platea' ? 'FULVO · Platea del mes' : 'FULVO'
  const body = {
    items: [{ id: prod.product_id, title, quantity: 1, unit_price: prod.price_ars / 100, currency_id: 'ARS' }],
    // Sin payer.email: que pague con cualquier cuenta de MP (o como invitado).
    external_reference: JSON.stringify({ user_id: user.id, product_id: prod.product_id }),
    notification_url: `${Deno.env.get('SUPABASE_URL')}/functions/v1/payment-webhook?provider=mercadopago`,
    back_urls: {
      success: `${frontendUrl}/tienda?result=mp`,
      pending: `${frontendUrl}/tienda?result=pending`,
      failure: `${frontendUrl}/tienda?result=cancelled`,
    },
    auto_return: 'approved',
    statement_descriptor: 'FULVO',
  }
  const res = await fetch('https://api.mercadopago.com/checkout/preferences', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'Authorization': `Bearer ${accessToken}` },
    body: JSON.stringify(body),
  })
  const data = await res.json()
  if (!res.ok) throw new Error(data.message || 'Error creando el pago en MP')
  return data.init_point
}

/**
 * Plan PRO como pago único de 1 o 12 meses (Checkout Pro). A diferencia del preapproval,
 * Mercado Pago NO exige que la cuenta que paga tenga el mismo mail que el usuario de FULVO:
 * se puede pagar con cualquier cuenta, tarjeta, débito o efectivo. No se renueva solo.
 * El precio sale de la tabla plans (servidor). payment-webhook activa el plan al aprobarse
 * (external_reference.kind = 'plan_pass').
 */
async function createMercadoPagoPlanPass(plan: any, user: any, frontendUrl: string, annual = false) {
  const accessToken = Deno.env.get('MERCADOPAGO_ACCESS_TOKEN')
  if (!accessToken) throw new Error('MERCADOPAGO_ACCESS_TOKEN no configurado')
  const cents = annual ? plan.price_ars_annual : plan.price_ars
  if (!cents) throw new UserError(annual ? 'El plan anual todavía no está disponible' : 'Plan no disponible')
  const body = {
    items: [{ id: `${plan.slug}-${annual ? '12m' : '1m'}`, title: `FULVO ${plan.name} · ${annual ? '12 meses' : '1 mes'}`, quantity: 1, unit_price: cents / 100, currency_id: 'ARS' }],
    external_reference: JSON.stringify({ user_id: user.id, plan_slug: plan.slug, period: annual ? 'annual' : 'monthly', kind: 'plan_pass' }),
    notification_url: `${Deno.env.get('SUPABASE_URL')}/functions/v1/payment-webhook?provider=mercadopago`,
    back_urls: {
      success: `${frontendUrl}/pricing?result=mp`,
      pending: `${frontendUrl}/pricing?result=pending`,
      failure: `${frontendUrl}/pricing?result=cancelled`,
    },
    auto_return: 'approved',
    statement_descriptor: 'FULVO',
  }
  const res = await fetch('https://api.mercadopago.com/checkout/preferences', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'Authorization': `Bearer ${accessToken}` },
    body: JSON.stringify(body),
  })
  const data = await res.json()
  if (!res.ok) throw new Error(data.message || 'Error creando el pago en MP')
  return data.init_point
}
