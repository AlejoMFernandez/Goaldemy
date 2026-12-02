# Auditoría de seguridad de FULVO (diciembre 2026)

Revisión interna **de sólo lectura** (no se cambió nada en producción) hecha el 01/12/2026 sobre:
- la base de producción (`pihoijedkkapkilylavn`), consultada desde el SQL Editor y los paneles de Supabase: (a), (b), (c), (e) y (g);
- el código de `main` @ `0daa0c2`: (d), (f), (h) e (i).

El arreglo de lo más grave (mails y roles legibles sin login) está en el PR de la rama `seguridad/s0-perfiles` (S0).

## a. Asesores de seguridad de Supabase (01/12/2026)

Totales del Security Advisor: **1 error, 115 avisos, 54 sugerencias**.

**Error**
- `Security Definer View` → `public.v_user_profiles`. Es una vista del dueño (`postgres`), sin `security_invoker`, con `GRANT` completo a `anon` y `authenticated`. Expone `user_id` y `email` de todos los usuarios salteándose RLS. **Confirmado sin login.** Lo cierra el SQL S0.

**Avisos (agrupados)**

| Tipo | Cant. | Qué es |
|---|---|---|
| Signed-In Users Can Execute SECURITY DEFINER Function | 44+ | Funciones `SECURITY DEFINER` ejecutables por `authenticated`. Es esperable en las RPC de la app; el detalle está en (c). |
| Public Can Execute SECURITY DEFINER Function | 7+ | Funciones `SECURITY DEFINER` que también puede ejecutar `anon`, entre ellas `claim_collection_prize`, `claim_daily_*`, `claim_pass_*`, `get_leaderboard` y `get_users_cosmetic_stats`. Ver (c). |
| Function Search Path Mutable | 8 | `activate_subscription` (×2), `get_user_plan`, `use_powerup`, `app_today`, `_day_start`, `_offer_price` y `_level_up_bonus_xp` no fijan `search_path`. |
| RLS Policy Always True | 1–2 | `bug_reports`: INSERT con `CHECK (true)`. |
| Extension in Public | 1 | `pg_net` instalada en `public`. |
| Leaked Password Protection Disabled | 1 | Ver (g); requiere plan Pro. |

La lista visible en el panel tiene 61 entradas únicas; el resto son sobrecargas o repeticiones de las mismas funciones.

**Sugerencias**
- `RLS Enabled No Policy` (41): casi todas son tablas de `backup_20261126` y `backup_20261130`, que no tienen permisos para la API; ver (e).
- También aparecen tablas internas con RLS y sin políticas a propósito: `apple_auth_tokens`, `content_reports`, `iap_webhook_events`, `league_groups`, `payment_webhook_events`, `push_log`, `push_rank_snapshot` y `streak_reminder_log`. Se escriben y leen sólo desde funciones `SECURITY DEFINER` o con `service_role`.

## b. Tablas de `public`: RLS y políticas

Las **69 tablas tienen RLS activado.** Marcas:
- **[TRUE]**: la política usa `true`.
- **[SIN uid]**: la política no mira `auth.uid()` ni un chequeo de admin.

Políticas "solo admin": en prod todavía preguntan `EXISTS (SELECT 1 FROM user_profiles p WHERE p.id = auth.uid() AND p.role = 'admin')`. El SQL S0 las cambia por `public._mod_is_admin()`.

**Catálogos de lectura pública (`true`, a propósito)**

Usan `SELECT … USING (true)` [TRUE][SIN uid], salvo `iap_products` y `weekly_events`, que filtran por `active` [SIN uid].
- `achievements`, `chest_config`, `chest_pool`, `daily_challenges`, `games`, `league_divisions`, `level_thresholds`, `monthly_pass_tiers`, `news`, `progressive_challenges`.
- `pass_seasons`, `pass_season_rewards`, `cosmetics` y `shop_items`. Estas cuatro tienen además `ALL` de admin.
- `iap_products` (`USING (active)`).
- `weekly_events` (`USING (active)`), también con `ALL` de admin.

**Datos de usuarios con `true` o abiertos (hallazgos)**

| Tabla | Política | Problema |
|---|---|---|
| `user_profiles` | `SELECT TO public USING (true)` + GRANT de tabla a anon | **Mails, rol, referidos y última actividad legibles sin login.** S0 lo cierra. |
| `user_achievements` | `SELECT TO public USING (true)` (nombre engañoso: "…by authenticated") | Sin login se ve qué logro tiene cada `user_id` y cuándo. S0: solo `authenticated`. |
| `plans` | `SELECT TO public USING (true)` | Expone `stripe_price_id(_annual)` y `mp_preapproval_plan_id`. S0: GRANT por columna y vista `plans_public`. |
| `bug_reports` | `INSERT TO authenticated WITH CHECK (true)`; `UPDATE` admin con `CHECK (true)` | Cualquier usuario logueado inserta reportes con cualquier `user_id` y cualquier `url` (ver XSS en h). |
| `notifications` | `INSERT TO public WITH CHECK (auth.uid() IS NOT NULL)` | Cualquier usuario logueado puede crearle notificaciones a cualquier `to_user`, con remitente y texto falsos. **Spam o phishing interno.** |
| `global_chat_messages` | `SELECT … USING (auth.uid() IS NOT NULL)` | Todo logueado lee el chat global (diseño). La moderación agrega una política restrictiva por ocultos y bloqueados. |
| `game_sessions` | `UPDATE TO authenticated USING/CHECK (user_id = auth.uid())` | El dueño puede reescribir sus sesiones: resultado, metadata. Alimenta el anti-trampa de XP (ver d). |
| `direct_messages` | `UPDATE TO public USING (auth.uid() = recipient_id)` sin CHECK | El trigger `_mod_dm_before_update` (moderación) limita la edición a `read`. OK. |
| `connections` | `UPDATE TO public USING (auth.uid() = user_b)` sin CHECK | `user_b` puede reescribir `user_a` (por ejemplo, armarse amistad con otro). Bajo. |

**Datos de usuarios con `auth.uid()` (OK)**

`achievement_xp_awards`, `ad_rewards`, `career_claims`, `chest_openings`, `currency_ledger`, `device_tokens`, `duel_challenges`, `extra_attempts`, `game_result_reports`, `guest_game_claims`, `iap_grants`, `league_members`, `level_up_bonus_claims`, `platea_passes`, `powerup_inventory`, `prode_*`, `push_preferences`, `referral_claims`, `reto_claims`, `subscriptions`, `user_blocks`, `user_chest_state`, `user_cosmetics`, `user_daily_*`, `user_event_claims`, `user_league`, `user_monthly_pass`, `user_pass_*`, `user_progressive_progress`, `user_purchase_flags`, `user_wallet` y `xp_events` tienen políticas `… USING (user_id = auth.uid())`, propias. Varias están declaradas `TO public`, pero con `auth.uid()` anon no ve nada.

**Permisos de tabla.** `anon` y `authenticated` tienen `INSERT, UPDATE, DELETE, TRUNCATE` de tabla en `plans` y `user_profiles`. Es el default de Supabase: RLS frena las filas, y `TRUNCATE` no pasa por RLS pero PostgREST no lo expone. S0 los limpia en esas dos tablas. Conviene repetirlo para el resto en S1.

## c. Funciones de `public`

Hay 132 funciones propias (sin contar extensiones).
- **Todas las `SECURITY DEFINER` tienen `search_path` fijo**, salvo `activate_subscription` (×2), `get_user_plan` y `use_powerup`.
- Entre las invocador hay 4 utilidades sin `search_path`: `app_today`, `_day_start`, `_offer_price` y `_level_up_bonus_xp`.
- **Las funciones que reciben el usuario por parámetro y acreditan** no son ejecutables por `anon` ni `authenticated`. El bloqueo `2026-11-24-02` funcionó. Son estas:
  - `award_fichas`, `add_balones`, `grant_cosmetic`, `grant_powerup`;
  - `unlock_achievement_for_user`, `activate_subscription` (las dos firmas);
  - `iap_*`, `ad_reward_fulfill`, `_grant_*`, `_touch_daily_streak`;
  - `ensure_*_challenges`, `settle_prode_*`, `webhook_event_*`;
  - `renew_subscription_period`, `set_subscription_status`.

**Ejecutables por `anon` (sin login)**

| Función | Definer | Usuario | Comentario |
|---|---|---|---|
| `get_leaderboard(p_period, p_game_id, p_limit, p_offset)` | sí | — | **Devolvía `email`** y usaba el mail como nombre. Sin tope de `p_limit`. S0 lo corrige. |
| `get_users_cosmetic_stats(p_user_ids uuid[])` | sí | parámetro | Devuelve nivel, racha y **`last_activity_date`** de cualquier lista de ids. Ese dato queda privado en la tabla con S0 pero sigue saliendo por acá. **Pendiente S1.** |
| `get_user_plan(p_user_id)` | sí | parámetro | Plan de cualquier usuario. Sin `search_path`. Bajo. |
| `get_plan_badge`, `get_user_level`, `get_user_xp_by_game`, `get_user_max_streak_by_game` | sí | parámetro | Estadísticas públicas de perfil. OK, pero sin login. |
| `count_real_users`, `pass_rewards_month`, `pass_overtime_earned` | sí | — | Datos agregados o catálogo. OK. |
| `claim_collection_prize`, `claim_daily_challenge`, `claim_daily_reward`, `claim_pass_overtime`, `claim_pass_tier`, `claim_progressive`, `equip_cosmetic`, `get_cosmetics`, `get_daily_challenges`, `get_daily_reward`, `get_monthly_pass`, `get_progressive_challenges`, `get_shop`, `get_wallet`, `purchase_shop_item`, `set_icon_bg`, `use_powerup` | sí | `auth.uid()` | Sin sesión, `auth.uid()` es NULL y salen con error o vacías. Conviene **REVOKE a anon** igual (S1), para no depender de eso. |
| `app_today`, `_day_start`, `_offer_price`, `_level_up_bonus_xp`, `league_week_*`, `generate_referral_code`, `tg_user_profiles_protect_streak` | no | — | Utilidades sin efecto. `generate_referral_code` pasa a definer en S0. |

**Ejecutables sólo por `authenticated` y con `auth.uid()` adentro (OK)**

`ad_reward_intent/status`, `award_game_xp`, `award_xp` (invocador), `award_xp_client`, `buy_extra_attempt`, `claim_career_reward`, `claim_event_milestone`, `claim_guest_game_reward`, `claim_level_up_bonus`, `claim_referral`, `claim_reto_reward`, `delete_my_account`, `get_active_event`, `get_blocked_users`, `get_chest_info`, `get_daily_offer`, `get_extra_attempts`, `get_friends_leaderboard`, `get_my_league`, `get_referral_stats`, `get_reto_duel_board`, `get_starter_pack`, `join_week_league`, `mark_league_result_seen`, `open_chest`, `purchase_daily_offer`, `register_device_token`, `report_game_result`, `send_duel_challenge`, `submit_prode_*`, `touch_daily_streak`, `unlock_achievement`, `unregister_device_token`.

Estas reciben un usuario por parámetro, pero **como objetivo y no como autor**: `block_user`, `unblock_user`, `report_content`.

Las de admin chequean `_mod_is_admin` o `_caller_can_manage_user`: `admin_*`, `change_user_role_admin`, `delete_user_admin`, `get_admin_dashboard`, `get_users_admin`, `purge_ghost_users`, `purge_user_data`.

Sin filtro de usuario: `get_fanbase_leaderboard` y `get_fanbase_members`, que devuelven rankings públicos por equipo.

Lo que **validan o confían** estas RPC (montos de XP declarados por el cliente, logros, eventos) está en (d).

## d. RPCs de economía: qué valida el servidor y qué le cree al cliente

Contexto común:
- **Tope de XP de juego** (`supabase/pendientes/2026-11-24-04-xp-servidor.sql:163-223`, `_award_game_xp_checked`):
  - por llamada: `XP_PER_CALL_BASE = 5000` × multiplicador del plan (línea 170). El multiplicador sale de la base y va de 1 a 3.
  - por día: tope por llamada × (sesiones iniciadas hoy + 1), con un máximo de 60 sesiones (líneas 199-202).
- **Partidas** (`2026-11-24-07-sesiones.sql:61-110`): el **cliente** las crea por INSERT directo. Máximo 10 por juego por día (línea 64), y el resultado (`metadata.result`) lo escribe el cliente antes de cerrarla.
- **Fichas automáticas**: el trigger `trg_xp_to_fichas` (`supabase/mejoras11-currency-shop.sql:90-112`) suma Fichas según el motivo de la XP: `daily_challenge` 15, `daily_reward` 10, `monthly_pass` 20, `achievement` 25, `progressive_challenge` 40.

| Función (archivo vigente) | Usuario | Lo que valida el servidor | Lo que confía del cliente | Clasificación y ataque concreto |
|---|---|---|---|---|
| `award_xp` (04:250-280) | `auth.uid()` | Si la llama el cliente (`current_user` anon/authenticated), pasa por `award_xp_client`: solo acepta los motivos `correct_answer` y `level_up_bonus` (este último ignora el monto). Si la llama otra función SECURITY DEFINER, entra por la ruta confiable sin topes. | El monto de `correct_answer`, hasta el tope. | **Riesgo alto.** Es el mismo agujero que `award_game_xp`, ver abajo. |
| `award_game_xp` (04:283-297) | `auth.uid()` | Busca el juego por slug y aplica el multiplicador y los topes del servidor. | **Todo el monto** (`p_base_amount`): el servidor no sabe cuántos aciertos hubo. | **Riesgo alto.** Con solo `rpc('award_game_xp',{p_game_slug:'guess-player',p_base_amount:5000})` se ganan 5000 XP por día sin jugar. Si además se insertan 60 filas en `game_sessions` por REST (10 por juego en 6 juegos), el tope sube a 61 × 5000 = **305.000 XP por día** (×3 con Legend). Esa XP alimenta niveles (y los cosméticos por nivel), el ranking, la liga semanal (Fichas y cosmético de campeón, `2026-11-28-liga-semanal.sql:124-130, 347-366`) y los hitos de eventos (ver `claim_event_milestone`). |
| `unlock_achievement` (05:75-145) | `auth.uid()` | Que el logro exista y esté activo; al menos 1 partida terminada (salvo los logros sociales); `daily_streak_N` contra `best_daily_streak`; tope de 10 por día (línea 124); XP pagada una sola vez en la vida (tabla `achievement_xp_awards`, línea 135). | **Que el logro se haya ganado**: las reglas se evalúan en el cliente (`achievement-rules.js`). | **Riesgo medio.** Cualquiera puede pedir todos los logros, 10 por día, y cobrar la suma de sus `points` en XP más 25 Fichas por logro. También desbloquea los cosméticos atados a logros secretos. No es infinito, pero en pocos días se vacía el catálogo. |
| `report_game_result` (06:185-261) | `auth.uid()` | El juego tiene que existir. Tiene que haber una partida de **desafío terminada hoy** de ese juego. Cuenta una vez por (usuario, juego, día ART) gracias a la PK de `game_result_reports`. La fecha es del servidor. | `p_won` y `metadata.result='win'` de la partida, que también escribe el cliente. | **Riesgo bajo.** Se puede declarar "ganado" en todos los juegos todos los días: +3 puntos de pase, retos diarios y progresivos y 10 Fichas por juego. Queda acotado a 1 por juego por día (unos 14 juegos). |
| `purchase_shop_item` (`supabase/mejoras11-currency-shop.sql:236-277`) | `auth.uid()` | El precio sale de `shop_items` y la moneda está validada. La billetera se bloquea con `FOR UPDATE`, se controla el saldo y queda en el libro. | Nada relevante. | **OK.** Detalle menor: el chequeo `already_owned` se hace antes del lock, así que dos compras simultáneas cobran dos veces. Solo perjudica al que compra. |
| `claim_daily_reward` (`supabase/mejoras7-pass-timezone.sql:141-171`) | `auth.uid()` | Día del servidor. PK `(user_id, day, kind)`: si hay una carrera, el segundo INSERT falla y se deshace todo, incluida la XP. | Nada. | **OK.** |
| `claim_daily_challenge` (mejoras7:80-112) | `auth.uid()` | Día del servidor; el progreso tiene que llegar al objetivo y el premio sale de la tabla. | Nada directo (el progreso lo mueve `report_game_result`). | **Riesgo bajo, por carrera.** Hace `SELECT` sin `FOR UPDATE` (línea 90) y un `UPDATE` que no filtra por `claimed=false` (línea 98). N llamadas en paralelo pueden pagar N veces la XP más 15 Fichas. |
| `claim_progressive` (`supabase/rewards-phase3.sql:134-180`) | `auth.uid()` | Que el progreso alcance el objetivo del tier. | Nada directo. | **Riesgo bajo, por carrera.** Mismo patrón sin lock: dos llamadas simultáneas pagan dos veces y suben dos tiers. |
| `claim_career_reward` (06:130-160) | `auth.uid()` | Día del servidor (ignora `p_day_key`). Grado contra una tabla fija. PK `(user, day)`. | **El grado** (la simulación corre 100% en el cliente). | **Riesgo bajo.** Siempre `legend`: 200 XP y 80 Fichas por día. |
| `claim_reto_reward` (06:41-75) | `auth.uid()` | Día del servidor, aciertos acotados a 0..20 y PK `(user, day)`. | **Aciertos y total.** | **Riesgo bajo.** Siempre perfecto: 150 XP y 60 Fichas por día. |
| `claim_guest_game_reward` (06:78-127) | `auth.uid()` | El juego tiene que existir y estar activo, la cuenta tiene que tener menos de 7 días, día del servidor y PK `(user, juego, día)`. | **Aciertos, total y racha.** | **Riesgo bajo o medio.** En los primeros 7 días: 14 juegos × (150 XP + 60 F) × 7 días ≈ 14.700 XP y 5.880 Fichas por cuenta nueva, sin jugar. |
| `claim_level_up_bonus` (04:299-306) | `auth.uid()` | El servidor calcula los bonus pendientes, cobra una vez por nivel (PK) y usa advisory lock. | Nada. | **OK** por sí misma. Hereda el agujero de `award_game_xp`: XP inflada da más niveles y más bonus. |
| `claim_pass_tier` (`2026-11-26-abono-temporada.sql:116-179`) | `auth.uid()` | Puntos del servidor contra `points_required`. Premium leído de la base (`user_is_premium`). Mes del servidor. Primero inserta en `user_pass_claims` (PK) y recién después paga, así que es idempotente. | Nada. | **OK.** Los puntos solo los suma `report_game_result`, que está acotado. |
| `claim_pass_overtime` (abono:86-113) | `auth.uid()` | Talones ganados calculados en el servidor, PK `(user, mes, pista, n)` y control de premium. | Nada. | **OK.** |
| `claim_collection_prize` (`2026-11-24-11-colecciones.sql:227-258`) | `auth.uid()` | Que tenga todas las piezas activas de la colección, vía `owns_cosmetic`. Premio con `ON CONFLICT`. | Nada directo. | **OK** por sí misma. `owns_cosmetic` mira nivel y logros, que se pueden falsear como se explica arriba. |
| `claim_event_milestone` (`2026-11-28-eventos-semanales.sql:176-224`) | `auth.uid()` | Evento activo, ventana de reclamo de hasta 48 h y puntos calculados en el servidor desde `xp_events` con `game_id` (`_event_points`, líneas 104-113). Unicidad por `ON CONFLICT`. | Nada directo, pero los puntos salen de XP que el cliente puede fabricar. | **Riesgo alto, por herencia.** Una sola llamada `award_game_xp(slug_del_evento, 5000)` supera el último hito (3500 puntos): cobra todos los hitos (unas 1500 Fichas) y el título exclusivo **todas las semanas**, y además encabeza el tablero público del evento. |
| `claim_referral` (`supabase/referrals.sql:79-124`) | `auth.uid()` | Que el código exista, que no sea el propio y una vez por cuenta referida (PK). | El código. | **Riesgo medio.** No controla la antigüedad de la cuenta ni el dispositivo. Cada cuenta descartable le da 150 Fichas al referente (y 80 a sí misma). Dos cuentas viejas se pueden referir en cruz. |
| `open_chest`, `purchase_daily_offer`, `buy_extra_attempt` / `_grant_extra_attempt` (`2026-11-28-cofre.sql:119-224`, `2026-11-28-monetizacion.sql:398-428`, `2026-12-01-sin-revancha.sql:14-72`) | `auth.uid()` | Precio del servidor, billetera con `FOR UPDATE`, tope de 3 extras por día, tipo calculado en el servidor y `random()` del servidor. | Nada. | **OK.** Pero ver el hallazgo 7: el límite de intentos de desafío **no se aplica** en el servidor, así que pagar un intento extra no es necesario. |
| `ad_reward_intent` / `ad_reward_fulfill` (monetizacion:620-731) | `auth.uid()` (intent) / la firma de AdMob la verifica la edge function | Elegibilidad recalculada al acreditar, nonce de un solo uso, expiración de 2 h y tope de 300 XP al duplicar. | Nada. | **OK.** No audité `admob-ssv` en detalle. |

Funciones internas: `award_fichas`, `add_balones`, `grant_cosmetic`, `grant_powerup` y `activate_subscription` de 6 argumentos quedaron revocadas para el cliente (`2026-11-24-02-revocar-funciones-internas.sql:36-55`). Los helpers nuevos de monetización también (monetizacion:734-771).

**Dos funciones que existen en prod pero no en el repo, y por eso no las cubre el REVOKE de 02:**
- `activate_subscription(..., p_auto_renew boolean)`, la sobrecarga de **7 argumentos** (aparece en `PROD_SCHEMA.md`).
- `unlock_achievement_for_user(p_uid, p_code, p_meta)`.

Si siguen con el EXECUTE por defecto para `authenticated`, la primera da **PRO gratis a cualquiera** y la segunda desbloquea logros (con XP y Fichas) **a cualquier usuario**, sin pasar por los chequeos de 05. Hay que verificarlo en prod. La consulta final de 02 lista `activate_subscription` por nombre, así que debería haber mostrado la sobrecarga; `unlock_achievement_for_user` no entra en esa consulta.

---

## e. Esquemas de backup

| Esquema | Dueño | `USAGE` anon / authenticated | Tablas |
|---|---|---|---|
| `backup_20261126` | postgres | no / no | ~57 |
| `backup_20261130` | postgres | no / no | ~65 |

- **No están expuestos.** Sin `USAGE` sobre el esquema, PostgREST no puede leer ninguna tabla, aunque muchas no tienen RLS (por eso salen en "RLS Enabled No Policy" o "sin RLS"). Tampoco tienen `GRANT SELECT` a anon ni authenticated. La API sólo expone `public` y `graphql_public` (no hay `pgrst.db_schemas` modificado).
- **Quién los lee:** el dueño (`postgres`, el SQL Editor) y `service_role`.
- **Contienen datos personales:** copias de `user_profiles` con mails, mensajes directos y suscripciones. **Recomendación:** borrarlos cuando la v5 esté estable, por ejemplo a 30 días, o pasarlos a un backup fuera de la base.

## f. Edge functions (versión de origin/main)

### `supabase/functions/payment-webhook/index.ts`

- **Firma de Stripe:** es obligatoria.
  - Sin `STRIPE_WEBHOOK_SECRET` devuelve 500 (línea 178). Sin header o con firma inválida, 400 (179-183).
  - La verificación es HMAC-SHA256 manual sobre `t.body` (líneas 242-262), con 5 minutos de tolerancia y comparación en tiempo constante. Funciona igual que `constructEvent`, aunque no lo usa.
- **Firma de Mercado Pago:** se valida `x-signature` con el manifest `id:…;request-id:…;ts:…;` (276-297).
  - **Si falta `MERCADOPAGO_WEBHOOK_SECRET`, la firma se saltea** y se devuelve `true` (278-281).
  - Lo mitiga que todo se vuelve a consultar en la API de MP con el access token, así que un payload falso no acredita nada. Igual cualquiera puede disparar re-sincronizaciones y escrituras en `payment_webhook_events`.
  - La firma no tiene ventana de tiempo (`ts` no se compara con la hora actual), así que una notificación firmada se puede repetir. Queda mitigado por la idempotencia.
- **Idempotencia:** `webhook_event_begin` / `webhook_event_finish` envuelven todo (61-79). Un duplicado devuelve 200 y uno en curso, 409.
  - En MP, si la notificación no trae `id` se arma uno compuesto que incluye `x-request-id` (345). Los reintentos con otro request-id no se deduplican, pero las operaciones de abajo son idempotentes: `iap_grants` tiene PK por transacción y `renew` extiende con `GREATEST`.
- **Usuario y plan:**
  - Stripe: `metadata.user_id` y `plan_slug` del checkout. Los pone `create-checkout` en el servidor desde el JWT (`create-checkout/index.ts:157-160`), así que es confiable. El plan se recalcula por `stripe_price_id` (148), salvo en el anual, que no está mapeado y cae a la metadata.
  - MP: `external_reference`, también armado en el servidor (create-checkout:125 y 188).
- **Consulta al proveedor antes de acreditar:**
  - Stripe: sí, en `stripeGet('subscriptions/…')` (196, 206, 212), pero no se compara el monto pagado. Tampoco hace falta mientras el precio lo fije Stripe.
  - MP, pagos sueltos: sí. `v1/payments/{id}` compara **monto ≥ `price_ars` y moneda ARS** (390-396) y acredita con `iap_grant_product` (idempotente por `mp:<id>`). No compara el pagador con el usuario, que no es necesario porque el usuario viene de la referencia del servidor.
  - MP, suscripciones: re-consulta `preapproval/{id}`, pero **no compara `auto_recurring.transaction_amount` ni la moneda contra el plan**. El riesgo es bajo porque el preapproval solo se puede crear con el token del comercio.
- **Renovaciones:** Stripe procesa `invoice.paid`, `invoice.payment_succeeded` y `customer.subscription.created/updated` con re-consulta. MP procesa `subscription_authorized_payment` (solo si está `approved/processed`) y `subscription_preapproval`. El fin de período sale del proveedor (`next_payment_date` + 2 días).
- **Cancelaciones:** Stripe procesa `customer.subscription.deleted` (cancelled, respetando lo pagado), `past_due/unpaid` e `incomplete_expired`. MP procesa `paused` y `cancelled`.
- **Contracargos y reembolsos:**
  - MP de pagos sueltos: sí (`refunded`/`charged_back` llaman a `iap_refund_grant`, 381-385).
  - **Stripe: no.** No maneja `charge.refunded` ni `charge.dispute.created`.
  - **MP en cobros de suscripción: tampoco.** Los `payment` de suscripción se ignoran porque no traen `product_id` (379).
  - Resultado: si alguien pide reembolso o contracargo de una suscripción, el plan sigue activo hasta el fin del período (riesgo bajo o medio).
- **Otros:**
  - Devuelve `e.message` interno al que llama (45), lo que filtra detalles de los errores (bajo).
  - CORS `*` (no es un problema en un webhook).
  - Que `authorized` + `next_payment_date` extienda el período cada vez que llega un `preapproval` puede regalar días si MP mueve la próxima fecha sin cobrar (bajo).

### `supabase/functions/create-checkout/index.ts`

- El usuario sale del JWT (`supabase.auth.getUser()`, 15-26). El plan y el producto se buscan en `plans` e `iap_products` con service_role (35, 74-78). **El precio nunca viene del cuerpo**: el cliente solo elige `plan_slug`, `provider`, `period` y `product_id`.
- `billing_email` se valida con una regex y solo se usa como `payer_email` de MP (61-67), así que no es un riesgo.
- El pack de inicio controla la marca de compra anterior (41-48), pero no la ventana de 72 h. Si alguien paga después, igual se acredita (bajo, es plata real).
- Devuelve `e.message` de MP o Stripe al cliente (104), una filtración menor.
- CORS `*` con `Authorization`. No usa el helper `_shared/cors.ts`, que sí restringe orígenes. Bajo.

### `delete-account` (por encima)

Revisa el JWT con `admin.auth.getUser(jwt)` y exige `confirm: "BORRAR"`. Cancela Stripe y MP y **aborta si falla**, revoca Apple, borra Storage `<uid>/` y llama a `purge_user_data` (service_role, permitido por `_caller_can_manage_user`) y `deleteUser`. Solo actúa sobre el usuario del token. **OK.** CORS restringido con `corsFor`.

### `send-streak-reminders` (por encima)

- **Si `CRON_SECRET` no está configurado, cualquiera puede dispararla** (`index.ts:29-34`). Con `verify_jwt` alcanza con la anon key pública. El daño queda acotado por `streak_reminder_log` (un mail por usuario por día) y por los push, pero se puede usar para quemar la cuota de Resend o FCM. Verificar que el secreto esté puesto.
- `display_name` se interpola sin escapar en el HTML del mail (57, 80-86). Es inyección de HTML solo en el mail del propio usuario (bajo).
- `get_streak_reminder_targets` está restringida a service_role. OK.

---

## g. Configuración de Auth

| Ítem | Estado | Recomendación |
|---|---|---|
| Largo mínimo de contraseña | **6** | Subir a 8 o más. |
| Caracteres requeridos | ninguno | Letras y dígitos como mínimo. |
| Protección de contraseñas filtradas (HIBP) | **apagada**, sólo plan Pro | Prenderla al pasar a Pro. |
| CAPTCHA (Turnstile/hCaptcha) | **apagado** | Prenderlo en registro, login y recuperación (S3). |
| Confirmación de mail | prendida | OK. |
| Cambio de mail seguro (confirma viejo y nuevo) | prendido | OK. |
| Cambio de contraseña seguro (sesión reciente) | **apagado** | Prender. |
| Pedir contraseña actual al cambiarla | **apagado** | Prender. |
| Magic link / OTP por mail | prendido; OTP de 8 dígitos, vence en 3600 s | Bajar la vigencia a 600–900 s. |
| Límites de intentos | mails 30/h; refresh 150 cada 5 min; verificación 30 cada 5 min; registro y login 30 cada 5 min por IP; mínimo 60 s entre mails al mismo usuario | Razonables para hoy. Revisar los mails/h cuando haya más altas (depende del SMTP). |
| MFA | no hay cuentas admin con MFA | Obligatorio para admins (S3). |
| URL del sitio | `https://fulvo.com.ar/` | OK. |
| URLs de redirección | `https://www.fulvo.com.ar/**`, `https://fulvo.com.ar/**`, `http://localhost:5173/**` | Lista cerrada: bien. `localhost` conviene sacarlo en prod. Las previews de Vercel no están, a propósito. |
| Claves viejas (JWT `anon` / `service_role`) | **siguen activas** (botón "Disable JWT-based API keys" disponible) | La app ya usa la publicable nueva. **Antes de desactivarlas**, confirmar que las Edge Functions y los crons usen las claves nuevas: hoy leen `SUPABASE_SERVICE_ROLE_KEY`, que puede ser la JWT vieja. |

## h. Sinks de HTML y links de perfil

| Archivo:línea | Qué pinta | ¿Puede venir de un usuario? | Riesgo XSS |
|---|---|---|---|
| `src/components/game/PlayerSearch.vue:193` (`v-html="highlight(p.name)"`) | Nombre del jugador (dataset de planteles) con `<mark>` | No (es `dataGAMES.json`). Además escapa todo con `escapeHtml` (99-117). | Ninguno |
| `src/components/social/GameThumb.vue:20`, `src/components/game/GamePoster.vue:68-69`, `src/components/game/GameSummaryPopup.vue:397`, `src/App.vue:308`, `src/pages/profile/Profile.vue:469` | SVG de `GAME_ART` / `POSTER_RIBBONS` (`src/services/game-art`), indexados por slug | No, son constantes del bundle (el slug solo elige la clave). | Ninguno |
| `src/components/game/GamePreviewModal.vue:277, 288, 355`, `src/components/missions/MonthlyChallengeCard.vue:26` | `art`, `STEP_ICON`, `BALL_SVG` | No, son constantes. | Ninguno |
| `src/services/game-fx.js:57` (`el.innerHTML = html`) | Lo que pasan `flyTo` (`timedChallenge.js:202-271`, `FootballGrid.vue:243`, `HigherOrLower.vue:291`, `OnceIdeal.vue:315`, `reward-flight.js:82-106`) | No: números de XP, emojis, SVG constantes y colores o glifos de tablas internas. | Ninguno |
| `src/services/rank-forge.js:66, 245, 280, 338` | SVG del escudo de rango, armado con datos de tiers constantes | No. | Ninguno |
| `index.html` | No tiene ningún sink. | No aplica. | Ninguno |

Chat, bio, nombres, títulos de reportes y datos de FotMob se pintan siempre con `{{ }}`: no encontré ningún `v-html`, `innerHTML` ni `insertAdjacentHTML` sobre ellos. Tampoco hay `outerHTML`, `document.write` ni "linkify".

**Links (donde sí hay riesgo):**
- **`src/pages/profile/Profile.vue:195-198, 403`**: `<a :href="s.url" target="_blank" rel="noopener">`, con `s.url` sacado de `instagram_url`, `x_url`, `linkedin_url` y `github_url` **sin ninguna validación**.
  - Vue 3 no sanea `href`. El `<input type="url">` de `ProfileEdit.vue:159-192` **acepta `javascript:alert(1)`**, que es una URL válida. Además cualquiera puede hacer UPDATE directo por REST, y no hay ningún CHECK en la base.
  - Un `javascript:` en el perfil de un atacante se ejecuta cuando la víctima toca el ícono, aunque con `target=_blank` + `noopener` el comportamiento depende del navegador y del WebView.
  - Como la sesión vive en `localStorage` (ver el apartado de Capacitor), el impacto es robar el token. **Riesgo medio o alto.**
  - Arreglo: aceptar solo `^https://` al guardar (CHECK en la base) y al pintar.
- **`src/components/admin/AdminBugReports.vue:176`**: `<a :href="r.url">`, con `r.url` de `bug_reports`.
  - La política de INSERT es `with check (true)` (`supabase/mejoras10-bug-reports.sql:19-20`), así que cualquier logueado inserta un reporte con `url: 'javascript:…'`. Si el **admin** hace clic, el XSS corre con la sesión de admin. **Riesgo medio.**
- `avatar_url` solo va en `<img src>` o en estilos de fondo de componentes de avatar. `javascript:` ahí no ejecuta. Bajo.
- `src/components/rewards/CosmeticIcon.vue:114` (`:href="rasterSrc"`) es un recurso interno. OK.

**Relacionado (no es XSS): emails expuestos.**
- La política de prod `"Profiles are viewable by everyone"` (PROD_SCHEMA.md:18), más `schema.sql:433-434` (anon ve los perfiles con `is_public`), hacen que la columna **`user_profiles.email` se pueda leer** con la anon key: `GET /rest/v1/user_profiles?select=email`.
- El propio cliente la pide y busca por ella: `src/services/user-profiles.js:96, 102, 118-119` (`searchPublicProfiles` hace `.or(display_name.ilike…,email.ilike…)` con el texto del usuario sin escapar, lo que además permite inyectar filtros de PostgREST).
- **Riesgo alto** (datos personales; Ley 25.326 y revisión de tiendas). Hay que verificarlo en prod.

---

## i. `npm audit`

Lo corrí sobre `package-lock.json` de origin/main (sin `node_modules`).

**`npm audit` completo:** 15 vulnerabilidades (1 crítica, 10 altas, 4 moderadas).

| Severidad | Paquete (versión instalada) | Por dónde entra | Tipo | ¿Fix? |
|---|---|---|---|---|
| Crítica | `cross-spawn` 7.0.0-7.0.6 | transitiva (herramientas) | dev | `npm audit fix` |
| Alta | `vue` 3.5.22 / `@vue/server-renderer` | directa | runtime, pero la vulnerabilidad es del **SSR**, que la app no usa | `npm audit fix` (≥3.5.42) |
| Alta | `vite` 7.1.9 | directa, y además la arrastran `@tailwindcss/vite`/`tailwindcss`, que están en `dependencies` | build y dev server (fs.deny y path traversal del servidor de desarrollo) | `npm audit fix` (≥7.3.7) |
| Alta | `postcss` 8.5.6, `nanoid` 3.3.11, `picomatch` 4.0.3, `source-map-js`, `tar` 7.5.23 | transitivas de vite/tailwind | build | `npm audit fix` |
| Alta | `ws` 8.18.3 | transitiva (`@supabase/realtime-js` en Node y herramientas) | en el navegador se usa el WebSocket nativo: build y Node | `npm audit fix` |
| Alta | `sharp` 0.35.2 | directa | dev (`npm run icons`) | `npm audit fix` |
| Moderada | `vite-plugin-pwa` ≥1.2.0 → `workbox-build` → `glob`, `minimatch` | directa | dev y build | Solo bajando a `vite-plugin-pwa@1.1.0` (cambio mayor). Mejor esperar un parche. |

**`npm audit --omit=dev`:** 9 altas, 0 críticas. Son `vue`/`@vue/server-renderer`, `vite`, `postcss`, `nanoid`, `picomatch`, `source-map-js`, `tar` y `ws`.
- Figuran como "prod" solo porque `@tailwindcss/vite` y `tailwindcss` están en `dependencies` y no en `devDependencies`.
- **Ninguna afecta el código que corre en el navegador o el celular**: la de Vue es de SSR y el resto es tooling de build.
- Todas tienen fix sin cambio mayor (`npm audit fix`).
- Recomendación: mover `@tailwindcss/vite` y `tailwindcss` a `devDependencies`.

---

## Extra: Capacitor, sesión y Vercel

- **`capacitor.config.json`:** no tiene `server.url`, `allowNavigation` ni `cleartext`, y `android.allowMixedContent: false`. Está bien: el WebView sirve el bundle local y no navega a orígenes externos.
  - `android/app/src/main/AndroidManifest.xml:5` tiene `android:allowBackup="true"`: el `localStorage` del WebView, con el token, entra en el backup de Android. Bajo; conviene `false` o reglas de exclusión.
- **Sesión:** `src/services/supabase.js:25-29` usa `createClient` con `flowType: 'pkce'` y el almacenamiento por defecto, o sea, **`localStorage`** (`sb-<ref>-auth-token`), tanto en la web como en el WebView. Cualquier XSS (ver h) se puede llevar el refresh token. No usa almacenamiento seguro nativo (Keychain/Keystore).
  - La anon/publishable key y la URL están como fallback en el código (líneas 18-19). Son públicas por diseño, así que no hay problema.
- **`vercel.json`:**
  - El proxy `/fotmob/:path*` → `https://www.fotmob.com/:path*` reescribe hacia un host fijo, así que no hay SSRF. Pero **sirve cualquier página de fotmob.com bajo el origen `fulvo.com.ar`**: un HTML o script de FotMob, o algo inyectado en FotMob, corre con acceso al `localStorage` de la app.
    - Arreglo: hacer el proxy solo de los endpoints de API que se usan (`/fotmob/api/...`) o pasarlo a una edge function que devuelva JSON con `Content-Type: application/json` y `nosniff`. Riesgo medio.
    - Además, cualquiera puede usarlo como proxy anónimo hacia FotMob con el ancho de banda de Vercel.
  - **No hay cabeceras de seguridad:** faltan CSP, `X-Frame-Options`/`frame-ancestors` (la app se puede embeber en un iframe y sufrir clickjacking), `X-Content-Type-Options`, `Referrer-Policy` y `Permissions-Policy`. HSTS lo pone Vercel por defecto. Riesgo bajo o medio.

---

## Hallazgos más graves (ordenados)

1. **Mails y roles de todos los usuarios, legibles sin login, por tres caminos:**
   - la tabla `user_profiles` (`USING (true)` + GRANT completo a anon);
   - la vista `v_user_profiles` (SECURITY DEFINER, GRANT a anon);
   - la RPC pública `get_leaderboard`, que devuelve `email` y usaba el mail como nombre.

   Confirmado sin login. **S0 lo cierra.**
2. **La XP de partida la declara el cliente** (`award_game_xp`, `award_xp('correct_answer')`): hasta 5.000 XP por día sin jugar, y mucho más creando sesiones vacías. Mueve nivel, ranking y liga (que paga Fichas y un cosmético). Ver (d).
3. **Eventos semanales se vacían con una sola llamada:** `claim_event_milestone` cuenta la XP de juegos que declara el cliente. Ver (d).
4. **`notifications`:** cualquier usuario logueado puede crearle notificaciones a cualquiera (`WITH CHECK (auth.uid() IS NOT NULL)`). Sirve para spam y phishing interno. Ver (b).
5. **Links de perfil con `javascript:`** sin validar (UI ni base) y sesión en `localStorage`. Ver (h).
6. **XSS contra el admin** por `bug_reports.url`: cualquier usuario inserta reportes (`CHECK (true)`) y el panel pinta la URL como link. Ver (b) y (h).
7. **Logros e intentos se controlan en el cliente:** `unlock_achievement` cree que el logro se ganó, y el tope de intentos por juego es fijo en el trigger. Ver (d).
8. **Proxy abierto `/fotmob/:path*`** y **sin cabeceras de seguridad** (CSP, `frame-ancestors`, `nosniff`). Ver "Extra".
9. **`get_users_cosmetic_stats`** (ejecutable por anon) devuelve `last_activity_date` de cualquier lista de usuarios. Lo dejamos privado en la tabla, pero sigue saliendo por acá. **Pendiente S1.**
10. **Auth débil para el lanzamiento:**
    - contraseña de 6 caracteres sin requisitos;
    - sin CAPTCHA, sin protección de contraseñas filtradas y sin MFA para admins;
    - claves JWT viejas (`anon` / `service_role`) todavía activas.

    Ver (g). Le siguen los pagos: reembolsos y contracargos no quitan el plan, y si falta `MERCADOPAGO_WEBHOOK_SECRET` se saltea la firma. Ver (f).

**Descartados:**
- `activate_subscription` y `unlock_achievement_for_user` **no** son ejecutables por `anon` ni por `authenticated` en prod (verificado con `has_function_privilege`).
- Los esquemas de backup no son legibles por la API.

## No pude revisar

- **Ataques reales contra prod** (pedidos con sesión de otro usuario, carreras en `claim_*`, webhook con firma falsa): son de S1/S2 y escriben datos. Acá sólo hubo lecturas, más una corrida en seco del SQL S0 que terminó con error a propósito y no dejó nada aplicado.
- **Secrets cargados en las Edge Functions:** el panel no los muestra; sólo los nombres.
- **Funciones nuevas sin secrets todavía** (`admob-ssv`, `revenuecat-webhook`, `apple-token`, `send-push`): no están deployadas.
- **Políticas de Storage, más allá de `bug-report-images`.**
