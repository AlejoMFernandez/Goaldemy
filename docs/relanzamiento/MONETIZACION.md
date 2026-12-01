# Monetización — tiendas, Balones, ofertas, intento extra y anuncios con premio

Rama `feat/monetizacion`. Todo lo que mueve plata o monedas se **valida y acredita en el servidor** (webhooks y RPC). El cliente sólo compra/pide y después vuelve a leer saldo y plan. Si falta el SQL, una clave o una cuenta, la UI se oculta o dice "Próximamente": nada se rompe.

## 1. Qué hay

| Pieza | Dónde | Qué hace |
|---|---|---|
| Catálogo | `src/services/iap-catalog.js` | IDs de productos y precios base (USD) en un solo lugar. Espejo de la tabla `iap_products`. |
| Compras | `src/services/iap.js` | Nativo: RevenueCat (offerings, comprar, **Restaurar compras**, entitlements `pro`/`legend`). Web: checkout actual. Sin clave: "Próximamente". En nativo **nunca** se muestra el checkout web (regla de Apple). |
| Flujo de compra UI | `src/components/shop/purchase-flow.js` | Compra → espera al webhook → refresca saldo. Web → Mercado Pago (si `VITE_WEB_PACKS_ENABLED`). |
| Tienda | `src/pages/Tienda.vue` + `components/shop/` | Pestaña **Balones**: 5 packs (mejor valor marcado), **Pack de inicio**, **Platea del mes**, Restaurar compras. **Destacado**: Pack de inicio + **Oferta del día** (35 % off del servidor, precio tachado). Hoja "Te faltan Balones". |
| Planes | `src/pages/Pricing.vue` | Mensual/Anual, precios locales de la tienda en la app, texto de renovación automática, Restaurar compras. Web: Mercado Pago (anual si `plans.price_ars_annual`). |
| Borde "Debut" | `services/cosmetics.js` (`debut`) + `style.css` (`.frm-debut`) | Arte CSS propio (verde cancha + dorado, destello que gira; quieto con reduced-motion). |
| Resumen de partida | `components/shop/SummaryOffers.vue` (1 línea en `GameSummaryPopup`) | Otro intento / Revancha / Premio doble con anuncio. |
| Racha | `components/shop/StreakSaveOffer.vue` (1 línea en `Racha.vue`) | "Salvá tu racha · Ver anuncio". |
| Anuncios | `src/services/ads.js` | AdMob rewarded, carga lazy, UMP + ATT, `npa` sin consentimiento, rating Teen. |
| Límite diario | `services/premium.js` `getDailyChallengeLimit(gameId)` (+1 argumento en `game-modes.js`) | 1 + intentos extra del juego hoy. |
| Edge functions | `supabase/functions/revenuecat-webhook`, `admob-ssv`, cambios en `create-checkout` y `payment-webhook` | Ver §4. |
| SQL | `supabase/pendientes/2026-11-28-monetizacion.sql` | Todo lo de servidor (§3). Probado en un Postgres 16 local con un esquema mínimo; **falta probarlo en staging**. |

## 2. Precios y productos (crear EXACTAMENTE estos IDs)

### App Store Connect (iOS)
**Grupo de suscripciones** "FULVO Platea" (PRO y Legend en el mismo grupo, Legend con nivel más alto para que el cambio sea upgrade):

| Product ID | Tipo | Precio base |
|---|---|---|
| `fulvo_pro_mensual` | Suscripción auto-renovable, 1 mes | USD 4,99 |
| `fulvo_pro_anual` | Suscripción auto-renovable, 1 año | USD 39,99 |
| `fulvo_legend_mensual` | Suscripción auto-renovable, 1 mes | USD 9,99 |
| `fulvo_legend_anual` | Suscripción auto-renovable, 1 año | USD 79,99 |

**Compras dentro de la app**:

| Product ID | Tipo | Precio | Entrega (servidor) |
|---|---|---|---|
| `fulvo_balones_80` | Consumible | USD 0,99 | 80 Balones |
| `fulvo_balones_500` | Consumible | USD 4,99 | 500 Balones (+24 %) |
| `fulvo_balones_1200` | Consumible | USD 9,99 | 1.200 Balones (+49 %) |
| `fulvo_balones_2500` | Consumible | USD 19,99 | 2.500 Balones (+55 %) |
| `fulvo_balones_6500` | Consumible | USD 49,99 | 6.500 Balones (+61 %, **mejor valor**) |
| `fulvo_pack_inicio` | Consumible | USD 1,99 | 300 Balones + 3.000 Fichas + borde "Debut" (una vez, 72 h desde el alta) |
| `fulvo_platea_mes` | Consumible | USD 2,99 | Platea del Abono del mes (si ya la tenía, la del mes siguiente) |

> El pack de inicio y la Platea son **consumibles** (no "no consumibles"): el "una sola vez" lo controla el servidor (`user_purchase_flags`), y la Platea se puede volver a comprar el mes siguiente. Por ser consumibles, "Restaurar compras" no los devuelve (correcto según Apple).

### Google Play Console
- **Suscripciones**: `fulvo_pro` con planes base `mensual` (P1M, USD 4,99) y `anual` (P1Y, USD 39,99); `fulvo_legend` con `mensual` (USD 9,99) y `anual` (USD 79,99). RevenueCat los ve como `fulvo_pro:mensual`, etc.
- **Productos integrados (in-app)**: los mismos 7 IDs consumibles de la tabla de arriba.

### RevenueCat
1. Proyecto FULVO → apps iOS (bundle `ar.com.fulvo.app`) y Android (paquete `ar.com.fulvo.app`) con sus credenciales (App Store Connect API key / Service account de Play).
2. **Entitlements**: `pro` (adjuntar `fulvo_pro_*` y `fulvo_pro:*`) y `legend` (adjuntar `fulvo_legend_*` y `fulvo_legend:*`). Los identificadores tienen que ser exactamente `pro` y `legend`.
3. **Offering** `default` (current) con paquetes para todo: `$rc_monthly`/`$rc_annual` por plan y paquetes custom para los consumibles. La app busca primero en los offerings y si un ID no está lo pide directo.
4. **Webhook** (Integrations → Webhooks): URL `https://<proyecto>.supabase.co/functions/v1/revenuecat-webhook`, Authorization header = el mismo valor que `REVENUECAT_WEBHOOK_AUTH` (ej. `Bearer <cadena-aleatoria-larga>`). Eventos: todos. Entorno: producción y sandbox.
5. Claves públicas del SDK → `VITE_REVENUECAT_IOS_KEY` / `VITE_REVENUECAT_ANDROID_KEY`. (Opcional) clave secreta v1 → secreto `REVENUECAT_SECRET_API_KEY` para sincronizar eventos TRANSFER.
6. El `appUserID` es el id de usuario de Supabase (lo pone `iap.js`). Sin sesión no se puede comprar.

## 3. SQL pendiente — orden

1. `supabase/pendientes/2026-11-28-monetizacion.sql` (una sola transacción, idempotente, rollback comentado al final). **Antes de aplicarlo, revisá los `price_ars`** (son recomendación, ver §6). No depende de los parches 2026-11-24, pero:
   - el **webhook de Mercado Pago** (`payment-webhook`) ya requería el parche `2026-11-24-09`;
   - "Salvá tu racha" sirve de verdad con `2026-11-24-08` (es el que consume los protectores).

Qué agrega: precios nuevos y columnas anuales en `plans`; `subscriptions.provider` acepta `app_store`/`play_store`/`revenuecat`; tablas `iap_products`, `iap_webhook_events`, `iap_grants`, `user_purchase_flags`, `platea_passes`, `extra_attempts`, `ad_rewards` (todas con RLS: sólo lectura propia, escritura únicamente por funciones); `user_is_premium()` ahora también cuenta la Platea suelta del mes (sólo la usan las funciones del Abono); cosmético `frame_debut`; RPC de cliente `get_starter_pack`, `get_daily_offer`, `purchase_daily_offer`, `get_extra_attempts`, `buy_extra_attempt`, `ad_reward_intent`, `ad_reward_status`; funciones de servidor (sólo `service_role`) `iap_event_begin/finish`, `iap_grant_product`, `iap_refund_grant`, `iap_sync_subscription`, `iap_expire_subscription`, `ad_reward_fulfill`.

Sugerido para el agente de juegos/seguridad: en el trigger del parche 07 (`tg_game_sessions_guard`) reemplazar el tope fijo de 10 partidas por `public.challenge_attempts_allowed(NEW.user_id, NEW.game_id)` para que el límite de intentos también se haga cumplir en el servidor (hoy lo hace el cliente).

## 4. Edge functions y secretos

```bash
supabase functions deploy revenuecat-webhook --no-verify-jwt
supabase functions deploy admob-ssv --no-verify-jwt
supabase functions deploy create-checkout
supabase functions deploy payment-webhook
supabase secrets set REVENUECAT_WEBHOOK_AUTH="Bearer <cadena-aleatoria-larga>"   # obligatorio
supabase secrets set REVENUECAT_SECRET_API_KEY=sk_...                          # opcional (TRANSFER)
supabase secrets set REVENUECAT_ALLOW_SANDBOX=true                              # default true (TestFlight / revisión de Apple)
```

- `revenuecat-webhook`: autorización por header (tiempo constante), idempotente por `event.id` y por transacción. Altas/renovaciones usan la fecha de vencimiento real; CANCELLATION mantiene el plan hasta el vencimiento (salvo reembolso); EXPIRATION lo vence (sólo si es la misma suscripción de tienda: no pisa una web más nueva). Consumibles → `iap_grant_product`. Reembolso de consumible → `iap_refund_grant` (descuenta lo que haya, nunca deja saldo negativo, anota lo que faltó).
- `admob-ssv`: verifica la firma ECDSA de Google con sus claves públicas y acredita con el nonce de un solo uso. Firma inválida → 403.
- `create-checkout`: ahora acepta `period: 'annual'` (MP cada 12 meses / `stripe_price_id_annual`) y `product_id` (pago único con Checkout Pro; precio desde `iap_products.price_ars`, nunca del cliente).
- `payment-webhook`: tópico `payment` → re-consulta el pago en MP, valida moneda ARS y monto ≥ `price_ars`, y acredita. En el panel de MP activá también el tópico **Pagos**.

## 5. Anuncios con premio (AdMob)

**Siempre opcionales** (el usuario toca "Ver anuncio"), sólo *rewarded*, **nunca** para PRO/Legend (lo rechaza el servidor) y **nunca en la web**. Apagados por defecto: `VITE_ADS_ENABLED=true` para prenderlos.

| Lugar | Premio | Tope (servidor) |
|---|---|---|
| Resumen de partida: "o mirá un anuncio y jugalo gratis" | 1 intento extra / revancha de ese juego | Comparte el tope de **3 intentos extra por día** (todas las fuentes) |
| Resumen de partida: "Duplicá tu XP y Fichas" | XP de la partida otra vez (máx. 300) + 10 Fichas si ganaste | **1 por partida**, **5 por día** |
| Racha: "Salvá / Asegurá tu racha" | 1 protector de racha | **1 por semana** (lun–dom, ART); sólo si la racha está en riesgo y 1 protector alcanza |

Freno extra: máx. 20 pedidos de anuncio por usuario por día.

Flujo: `ad_reward_intent` (valida plan, topes, elegibilidad → nonce) → anuncio con `ssv.customData = nonce` → AdMob llama a `admob-ssv` → `ad_reward_fulfill` (re-chequea topes) → la app consulta `ad_reward_status`.

Configurar:
1. AdMob → app Android + app iOS. Una unidad **Rewarded** por plataforma → `VITE_ADMOB_REWARDED_ANDROID` / `VITE_ADMOB_REWARDED_IOS`.
2. En cada unidad: **Verificación del lado del servidor** → URL `https://<proyecto>.supabase.co/functions/v1/admob-ssv` (el botón "Verificar" de AdMob tiene que dar OK).
3. **Android**: el App ID va en `android/app/src/main/res/values/strings.xml` (`admob_app_id`). Hoy tiene el de **prueba** de Google (obligatorio para que la app no se cierre con el plugin instalado): cambialo por el real antes de publicar.
4. **iOS** (el `ios/` lo crea `feat/tiendas-nativo`; no lo toqué): en `Info.plist` agregar
   - `GADApplicationIdentifier` = App ID de AdMob iOS;
   - `NSUserTrackingUsageDescription` = **"Usamos este permiso para mostrarte anuncios más relevantes. Si no lo das, igual vas a ver anuncios con premio, pero no personalizados."**;
   - `SKAdNetworkItems` (lista que publica Google para AdMob).
5. **Consentimiento**: AdMob → Privacidad y mensajes → crear mensaje **GDPR (UMP)** y el de **regulaciones de EE. UU.**; la app los muestra solos (`requestConsentInfo` / `showConsentForm`). Sin consentimiento o con ATT denegado → anuncios **no personalizados** (`npa`). `showAdsPrivacyOptions()` en `ads.js` está listo para un botón "Privacidad de anuncios" en Ajustes (zona Shell: pendiente de montar).
6. Clasificación: `maxAdContentRating = Teen`. En las tiendas declarar **13+** (App Store: 12+ con anuncios; Play: cuestionario IARC "Teen") y "contiene anuncios".
7. Pruebas: en `npm run dev` se usan las unidades de prueba de Google, que **no disparan el SSV propio** → el premio queda "pendiente". Para probar la acreditación de punta a punta usá tu unidad real con tu celular registrado como dispositivo de prueba.

## 6. Precio regional — Argentina (recomendación)

- **Google Play** cobra en ARS: usá precios redondos y más bajos que la conversión directa (poder adquisitivo). Propuesta (misma que dejé en `price_ars` para la web con Mercado Pago):
  PRO $4.999/mes · $39.999/año — Legend $9.999/mes · $79.999/año — Platea $2.999 — Pack de inicio $1.999 — Balones $999 / $4.999 / $9.999 / $19.999 / $49.999.
  Equivale a ~30–35 % menos que el dólar oficial con impuestos: el usuario argentino paga con tarjeta + percepciones, así que el precio "con impuestos" queda cerca del USD base. Revisalo cada 2–3 meses por inflación (en Play se puede cambiar el precio de un país sin tocar los demás; a los suscriptores existentes Play les avisa).
- **App Store**: en Argentina el App Store cobra en USD (verificalo en App Store Connect → Precios). Para la tienda de Argentina conviene bajar un escalón: PRO USD 2,99 / 24,99, Legend USD 5,99 / 49,99, Balones con la misma curva un escalón abajo.
- **Brasil** (por si se abre): Play/App Store en BRL; empezar con R$ 14,90 PRO mensual.
- La web muestra ARS sólo para Mercado Pago; el resto de la UI usa el precio local que devuelve la tienda, así que no hace falta tocar código para cambiar precios en las tiendas.

## 7. Variables (`.env.example`)

`VITE_REVENUECAT_IOS_KEY`, `VITE_REVENUECAT_ANDROID_KEY`, `VITE_WEB_PACKS_ENABLED` (packs por MP en la web), `VITE_ADS_ENABLED`, `VITE_ADMOB_REWARDED_ANDROID`, `VITE_ADMOB_REWARDED_IOS`. Ojo: `.gitignore` ignora `.env*`; `.env.example` se agregó con `git add -f` (conviene sumar `!.env.example` al `.gitignore`).

## 8. Cómo probarlo

1. Staging: aplicar el SQL; deployar las 4 functions con los secretos.
2. Web, plan Gratis: Tienda → Destacado muestra la Oferta del día con precio tachado y -35 %; comprar con Fichas → `currency_ledger` con `daily_offer`. Balones: precios en USD y "llegan muy pronto" (o Mercado Pago con `VITE_WEB_PACKS_ENABLED=true`).
3. Sandbox iOS (TestFlight) / prueba interna de Play con claves de RevenueCat: comprar 500 Balones → en segundos el saldo sube (`iap_grants`, `iap_webhook_events` en `done`). Reenviar el evento desde RevenueCat → `duplicate`.
4. Pack de inicio con una cuenta nueva: aparece con contador de 72 h; al comprarlo desaparece y queda el borde Debut en el vestuario.
5. Suscribirse a PRO mensual en sandbox → `subscriptions` con `provider = app_store/play_store` y `current_period_end` real; esperar la renovación acelerada del sandbox → se extiende sin resetear ayudas. Cancelar → sigue PRO hasta el vencimiento. "Restaurar compras" en otro celular con la misma cuenta.
6. Perder un desafío → "Otro intento · 10". Con 10 Balones: tocar, "¿Confirmás?", tocar → se descuentan y la previa del juego vuelve a dejarte jugar. Ganarlo → "Revancha · 20". A los 3 extra del día desaparece. PRO: el primero dice "GRATIS · PRO".
7. Con `VITE_ADS_ENABLED=true` en un build de prueba y cuenta Gratis: aparecen "Duplicá tu XP y Fichas" y "o mirá un anuncio"; con PRO no aparecen.

## 9. Pendiente / no hecho

- **Probar el SQL en staging** (sólo se probó en un Postgres local con un esquema mínimo que imita el de prod).
- iOS `Info.plist` (ATT, `GADApplicationIdentifier`, SKAdNetwork): lo tiene que sumar `feat/tiendas-nativo`.
- `npx cap sync` después del merge (agrega los plugins de RevenueCat y AdMob a `android/`). No lo corrí para no tocar archivos generados.
- Al cerrar sesión, llamar `iapLogout()` de `services/iap.js` (está en `auth.js`, zona Shell; si no se llama, el próximo login hace `logIn` con el usuario nuevo igual).
- Botón "Privacidad de anuncios" en Ajustes → `showAdsPrivacyOptions()`.
- "Salvá tu racha" con **Balones**: no había precio decidido, no lo agregué (hoy sólo con anuncio, más los protectores del plan).
- El intento extra se hace cumplir en el cliente (límite de sesiones); para el servidor, ver la sugerencia del trigger del parche 07 en §3.
- Premio doble: la XP extra entra como `xp_events` con motivo `ad_double` (el trigger de Fichas le da 0; las Fichas se suman aparte). Si el parche 04 cambia cómo se calcula el nivel, revisar que lo cuente.
