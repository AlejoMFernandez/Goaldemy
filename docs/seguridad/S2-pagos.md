# S2 · Pagos — firmas, reembolsos, contracargos y conciliación

Rama `seguridad/s2-pagos` (01/12/2026). Sale de la sección **f** de `docs/auditoria-seguridad-2026-12.md`.

## Qué cambió

| Función | Antes | Ahora |
|---|---|---|
| `payment-webhook` (MP) | Sin `MERCADOPAGO_WEBHOOK_SECRET` **se salteaba la firma**. Sin ventana de tiempo. | Sin secreto → **500** (no procesa nada). Firma `x-signature` (ts+v1 sobre `id:<data.id>;request-id:<x-request-id>;ts:<ts>;`), **ventana de 5 min**, comparación en tiempo constante. Firma mala/vieja → 401. |
| `payment-webhook` (Stripe) | Firma obligatoria (ya estaba). | Misma lógica, ahora en el módulo compartido y testeada. |
| `payment-webhook` (validación) | MP suscripciones: no comparaba monto. Stripe anual: plan por metadata. | Pagos sueltos: monto ≥ `iap_products.price_ars`, moneda ARS, `user_id` UUID, producto de la referencia = ítem cobrado. Preapproval: monto ≥ `plans.price_ars` (o `price_ars_annual` si es anual), moneda, plan. Stripe: el plan sale del `price` (mensual **o anual**); `checkout.session.completed` re-consulta la sesión y la suscripción. |
| `payment-webhook` (reembolsos/contracargos) | Sólo MP pagos sueltos. | Ver tabla de abajo. |
| `payment-webhook` / `create-checkout` / `send-push` / `send-streak-reminders` / `revenuecat-webhook` | Devolvían `e.message` interno. | Mensaje genérico; el detalle queda en el log (y en `payment_webhook_events` / `iap_webhook_events`). |
| `revenuecat-webhook` | Secreto obligatorio OK. Tomaba el **primer** UUID de los alias. Sandbox **habilitado** por defecto. | Igual el secreto. Usuario = `app_user_id`; alias sólo si hay uno solo. Ventana: eventos de más de 72 h se registran como `ignored` sin acreditar. Con `REVENUECAT_SECRET_API_KEY` confirma en la API de RevenueCat que el usuario tiene esa compra antes de acreditar/activar. **Sandbox deshabilitado por defecto.** |
| `admob-ssv` | Firma de Google OK; sin ventana. | Ventana de 2 h sobre `timestamp` firmado (igual que el vencimiento del nonce). `user_id` que no es UUID → no acredita. |
| `send-streak-reminders` | **Sin `CRON_SECRET` quedaba abierta.** | Sin secreto → 500 siempre; header incorrecto → 401. Escapa el nombre en el HTML del mail. Sin CORS abierto. |
| `send-push` | Ya exigía `CRON_SECRET`. | Comparación en tiempo constante. |
| `reconcile-subscriptions` | No existía. | Nueva (ver abajo). |

La lógica de verificación vive en `supabase/functions/_shared/signatures.ts` (sin `Deno.*`, sólo Web Crypto) y la prueba `scripts/test-webhook-signatures.mjs`:

```bash
node scripts/test-webhook-signatures.mjs   # 43 casos, offline
```

Cubre firma válida, firma falsa, sin firma, sin secreto, ts vencido/futuro, evento repetido (misma semántica que `webhook_event_begin`), cuerpo y monto alterados, preapproval con monto alterado o anual cobrado como mensual, secretos de cron y ventana de RevenueCat. (No agregué `npm run test:webhooks` porque `package.json` es de la zona Plataforma: queda sugerido.)

## Reembolsos, contracargos y cancelaciones

| Evento | Qué hace |
|---|---|
| Stripe `charge.refunded` (total) | Busca la suscripción del cargo (`charge.invoice` o `invoice_payments` en la API 2025+), **quita el plan ya** (`payment_revoke_subscription`, `expired` + período cortado en `now()`) y cancela la renovación en Stripe. Parcial: sólo log. |
| Stripe `charge.dispute.created` / `funds_withdrawn` | Quita el plan ya y **marca la cuenta** (`payment_account_flags`, kind `chargeback`). Mientras el contracargo esté abierto, ningún evento la reactiva. |
| Stripe `charge.dispute.closed` | `won` → cierra el flag y re-sincroniza la suscripción. `lost` → deja el flag (outcome `lost`) y cancela la renovación. |
| Stripe `customer.subscription.deleted/updated`, `invoice.payment_failed` | Como antes: cancelación respeta lo pagado, `past_due`/`unpaid` → `past_due`. |
| MP `payment` de pago suelto `refunded` / `charged_back` / `cancelled` | `iap_revoke_grant(mp:<id>, motivo)`: descuenta Balones/Fichas, saca el marco del pack de inicio, borra la Platea del mes. `charged_back` con `status_detail = reimbursed` (ganado) cierra el flag. |
| MP `payment` de cobro de suscripción `refunded` (total) / `charged_back` | Ubica el preapproval (`metadata.preapproval_id`, `point_of_interaction…subscription_id` o la fila local del usuario), quita el plan ya y cancela el preapproval (reembolso o contracargo perdido `settled`). `reimbursed` → re-sincroniza. |
| MP preapproval `cancelled` / `paused` | Como antes: `cancelled` respeta lo pagado, `paused` → `past_due`. |
| RevenueCat | Sin cambios de lógica: `CANCELLATION` con `CUSTOMER_SUPPORT` (reembolso de tienda) vence la suscripción; consumibles → `iap_refund_grant` (que ahora usa `iap_revoke_grant`). |

Todo es idempotente: los eventos por `payment_webhook_events` / `iap_webhook_events`, los consumibles por `iap_grants.refunded_at`, las suscripciones porque `payment_revoke_subscription` no toca una fila ya vencida y los flags por `(provider, ref, kind)`.

### Decisión: Balones ya gastados

**No se deja saldo negativo** (el cliente y varias funciones asumen saldo ≥ 0). Se descuenta lo que haya y la diferencia queda como **deuda** en `payment_account_flags` (kind `refund_debt`, `details.balones_missing` / `fichas_missing`) para revisar a mano. El flag `starter_pack` **no** se borra: un pack de inicio reembolsado no se puede volver a comprar (corta el ciclo comprar → gastar → reembolsar).

Consulta para el admin:

```sql
select f.*, p.display_name from payment_account_flags f
left join user_profiles p on p.id = f.user_id
where f.resolved_at is null order by f.created_at desc;
```

## Conciliación diaria — `reconcile-subscriptions`

Compara `subscriptions` (Stripe/MP, activas, `past_due` o vencidas hace < 3 días) con el proveedor y, al revés, las suscripciones activas en Stripe y los preapprovals `authorized` de MP contra la base. Anota en `payment_reconcile_log` (RLS sin acceso cliente): `remote_not_active`, `missing_remote`, `missing_local`, `plan_mismatch`, `period_mismatch`, `error`. **No corrige nada** (se revisa a mano o se reenvía el webhook desde el proveedor). `{"dry_run": true}` devuelve el resumen sin escribir. El cron está comentado al final del SQL.

No está deployada.

## Secrets por función

| Función | Obligatorios | Opcionales |
|---|---|---|
| `payment-webhook` (`--no-verify-jwt`) | `STRIPE_WEBHOOK_SECRET` (si se usa Stripe), `STRIPE_SECRET_KEY`, `MERCADOPAGO_WEBHOOK_SECRET` (**sin él, MP queda rechazado**), `MERCADOPAGO_ACCESS_TOKEN` | `WEBHOOK_SIGNATURE_TOLERANCE_SEC` (300) |
| `create-checkout` | `MERCADOPAGO_ACCESS_TOKEN`, `STRIPE_SECRET_KEY` (si hay Stripe), `FRONTEND_URL` | — |
| `revenuecat-webhook` (`--no-verify-jwt`) | `REVENUECAT_WEBHOOK_AUTH` (valor exacto del header Authorization, p. ej. `Bearer <secreto-largo>`) | `REVENUECAT_SECRET_API_KEY` (recomendado: verifica cada compra y resuelve TRANSFER), `REVENUECAT_REQUIRE_API_VERIFY=true`, `REVENUECAT_ALLOW_SANDBOX=true` (sólo mientras se prueba), `REVENUECAT_MAX_EVENT_AGE_HOURS` (72) |
| `admob-ssv` (`--no-verify-jwt`) | — (firma de Google) | `ADMOB_SSV_MAX_AGE_SEC` (7200) |
| `send-streak-reminders` | `CRON_SECRET`, `RESEND_API_KEY` | `STREAK_EMAIL_FROM`, `FRONTEND_URL`, `FCM_SERVICE_ACCOUNT` |
| `send-push` | `CRON_SECRET` | `FCM_SERVICE_ACCOUNT` |
| `reconcile-subscriptions` (`--no-verify-jwt`) | `CRON_SECRET` | `STRIPE_SECRET_KEY`, `MERCADOPAGO_ACCESS_TOKEN` (sin la de un proveedor, se saltea) |

`SUPABASE_URL` y `SUPABASE_SERVICE_ROLE_KEY` vienen inyectados en todas.

Los crons (`pg_cron` + `pg_net`) que llaman a `send-streak-reminders`, `send-push` y `reconcile-subscriptions` tienen que mandar el header `x-goaldemy-cron-secret`; si hoy alguno no lo manda, **va a empezar a recibir 401/500 al deployar** esta versión.

## Orden para aplicar

1. Verificar en el dashboard que estén `MERCADOPAGO_WEBHOOK_SECRET` (MP → Tus integraciones → Webhooks → "Clave secreta"), `STRIPE_WEBHOOK_SECRET` y `CRON_SECRET`. **Si falta el de MP, el webhook nuevo rechaza todos los avisos de MP.**
2. SQL `supabase/pendientes/2026-12-01-pagos-reembolsos.sql` (idempotente; backup en `backup_20261201.s2_pagos_functions`; rollback comentado). El webhook viejo sigue andando con él.
3. Deploy de `payment-webhook`, `revenuecat-webhook`, `admob-ssv`, `send-push`, `send-streak-reminders`, `create-checkout`. Sin el SQL, el webhook nuevo degrada: usa `set_subscription_status(…,'expired', false)` e `iap_refund_grant`, y no marca cuentas.
4. En Stripe → Webhooks, sumar los eventos `charge.refunded`, `charge.dispute.created`, `charge.dispute.funds_withdrawn`, `charge.dispute.closed`.
5. (Opcional) Deploy de `reconcile-subscriptions` y activar el cron.

## Riesgos y cosas a mirar

- **Ventana de 5 min en MP:** si MP reintentara con el `ts` original (no debería: firma cada envío), los reintentos tardíos se rechazarían. Mirar los logs las primeras semanas; se puede subir con `WEBHOOK_SIGNATURE_TOLERANCE_SEC`. La conciliación diaria detecta lo que se pierda.
- **Sandbox de RevenueCat apagado por defecto:** los testers de TestFlight / Play no reciben nada salvo que pongas `REVENUECAT_ALLOW_SANDBOX=true`. Sacalo antes del lanzamiento.
- **Reembolso total de suscripción cancela la renovación** en el proveedor. Si querés devolver plata y que siga suscripto, hacé un reembolso parcial.
- `create-checkout` todavía no controla la ventana de 72 h del pack de inicio (bajo; sin cambios).
- No probado contra Stripe/MP reales (sin credenciales de prueba): la forma de los objetos sale de la documentación de las APIs.
