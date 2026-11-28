# Cuenta y moderación (tanda 5 · rama `feat/cuenta-moderacion`)

Los dos requisitos de tiendas sobre cuentas y contenido de usuarios:

- **Borrar la cuenta desde la app** — Apple 5.1.1(v) y Google Play (además Google pide una **URL web** para pedir el borrado).
- **Moderación del chat** — Apple 1.2 y Google Play (contenido generado por usuarios): filtro, reportar, bloquear y que el desarrollador actúe sobre los reportes.

Más los textos legales actualizados.

---

## 1. Qué hice

### Borrado de cuenta
- **Ajustes → Borrar mi cuenta** (siempre visible, al pie de la hoja de Ajustes) y **Editar perfil → Zona de peligro** llevan a `/cuenta/borrar`:
  1. Pantalla que explica qué se borra: progreso, vestuario, Fichas y Balones (**los comprados no se reembolsan**), lo social.
  2. Bloque de suscripción: si tiene un plan de tienda, aviso fuerte de cancelarlo antes; links a *Suscripciones de App Store* y *de Google Play* (según plataforma). Si pagó por la web (Mercado Pago/Stripe), se cancela solo.
  3. Confirmación escribiendo **BORRAR** → estado "Borrando tu cuenta…" con spinner.
  4. Éxito: se limpia el localStorage, se cierra la sesión y va a `/borrar-cuenta?listo=1` (pantalla final "Tu cuenta se borró").
  - Sin `VITE_ACCOUNT_DELETION=1` el botón final se reemplaza por **"Pedir el borrado por mail"** (no queda un botón que falle).
- **`/borrar-cuenta`** (pública, sin login): nombre de la app y del desarrollador, pasos en la app, cómo pedirlo por mail, qué se borra, qué se guarda y por cuánto, y suscripciones. Es la URL para Google Play → *Seguridad de los datos → Eliminación de la cuenta*.
- **Edge Function `delete-account`** (revisada):
  - Recorre **todas** las filas de `subscriptions` (antes `maybeSingle()`).
  - Suscripciones que no son de Stripe/MP (App Store / Google Play / RevenueCat) **no abortan** el borrado: el servidor no puede cancelarlas, la UI lo avisa.
  - Desengancha `user_profiles.referred_by` antes de `deleteUser` (FK sin `ON DELETE`).
  - **CORS**: antes sólo aceptaba `FRONTEND_URL` → desde la app nativa (`https://localhost` en Android, `capacitor://localhost` en iOS) el borrado iba a fallar. Ahora acepta esos orígenes + `FRONTEND_URL` (puede ser una lista separada por comas).
- **SQL `2026-11-24-03-purge-y-borrado-de-cuenta.sql`** (editado, nunca se aplicó) contra `PROD_SCHEMA.md`:
  - En prod **no existe `purge_user_data`**, pero `_purge_ghost_users_core` la llama → **la purga de fantasmas está rota hoy**. Este parche la crea.
  - Suma tablas reales que faltaban: `prode_picks`, `prode_champion_picks`, `referral_claims` (`referred_id`/`referrer_id`), `bug_reports`, y las de moderación. Tablas que no existen se saltean solas.
  - `user_profiles` sólo por `id` (no hay `user_id`).
  - `delete_user_admin` (panel admin) usa el mismo núcleo (antes dejaba billetera, pase, etc. y fallaba con referidos).
  - Consulta de diagnóstico (comentada) de FKs hacia `auth.users` sin cascada, y bloque de rollback.

### Moderación
- **Chat 1 a 1** (`/messages/:id`):
  - Menú ⋯: **Bloquear / Desbloquear** (con confirmación) y **Reportar usuario**. Silenciar sigue en "Próximamente".
  - **Tocar un mensaje del otro** → aparece "Reportar mensaje" (nada sólo en hover; target 44 px).
  - Hoja de reporte (`components/social/ReportSheet.vue`): motivo (insultos, acoso, odio, sexual, spam, trampas, suplantación, otro) + detalle opcional (500) + "Bloquear también".
  - Si lo bloqueaste: se ocultan sus mensajes, el input se reemplaza por "Bloqueaste a X · Desbloquear".
  - Enviar: si el texto tiene odio/amenazas, se frena antes de mandar; si el servidor tapó palabras, toast "Tapamos algunas palabras con ****". El optimista se reconcilia con la fila real (antes se buscaba por texto igual, y con el texto tapado se duplicaba).
  - Errores del servidor traducidos: "No podés mandarle mensajes a este usuario." / "rompe las reglas de convivencia".
- **Lista de conversaciones**: no muestra a los que bloqueaste.
- **Ajustes → Usuarios bloqueados** (`/cuenta/bloqueados`): lista con Desbloquear.
- **Admin → Reportes** (`components/admin/AdminReports.vue`): filtros Abiertos/Resueltos/Descartados/Todos, copia del mensaje, cuántos reportes abiertos tiene el usuario, **Ocultar/Mostrar mensaje**, **Marcar resuelto**, **Descartar**, **Reabrir**, nota.
- **Filtro de insultos** en español rioplatense:
  - **Servidor** (lo que vale): trigger `BEFORE INSERT` en `direct_messages` y `global_chat_messages`. Insultos → `****`; odio/amenazas/incitar a lastimarse → rechaza (`mod_rejected`). Tolera mayúsculas, tildes, leet (`p3l0tud0`) y letras estiradas (`pelotuuudo`), y no matchea dentro de otras palabras (`disputa`, `computadora`, `pijama` pasan).
  - **Cliente** (`services/moderation.js`): misma lista, sólo para frenar los rechazos antes de mandar.
  - "boludo" **no** está a propósito (se usa entre amigos). Si se cambia una lista, cambiar la otra (`MASK_WORDS`/`REJECT_WORDS` ↔ `_mod_filter_text`).
- **Chat global**: la tabla `global_chat_messages` existe en prod pero **la app no tiene pantalla de chat global** hoy. Quedó moderada del lado servidor (filtro, `hidden`, bloqueos en RLS, reportes con `source = 'global_chat'`, auto-ocultar con 3 reportes). `reportContent({ source: 'global_chat', messageId })` ya funciona si se reactiva.
- Hueco viejo arreglado: la política "DM update read by recipient" dejaba al destinatario **reescribir el texto** de mensajes ajenos. Un trigger `BEFORE UPDATE` deja cambiar sólo `read`.

### Textos legales
`components/legal/PrivacyContent.vue` y `TermsContent.vue` (los usan `/privacidad`, `/terminos` y el popup del login): compras dentro de la app y monedas virtuales, suscripciones (renovación automática, cancelar 24 h antes, cómo cancelar en cada tienda), borrado de cuenta, reglas de convivencia y moderación, notificaciones push, anuncios con premio opcionales, edad mínima 13 años, retención (DMs 48 h, reportes 1 año, backups 30 días), proveedores, Ley 25.326 (AAIP) y Ley 24.240 (arrepentimiento 10 días).

> **Revisión legal pendiente.** Los textos los redacté sin abogado. Antes de publicar en las tiendas conviene que los revise alguien con matrícula, en especial: arrepentimiento de compras digitales (Ley 24.240 art. 34 y el "botón de arrepentimiento" de la Res. 424/2020 para ventas web), no reembolso de monedas virtuales, tratamiento de datos de menores de 13–18, transferencia internacional de datos (Ley 25.326 art. 12) y si hace falta inscribir la base en la AAIP. Revisar también que los proveedores listados (AdMob, Firebase, RevenueCat) coincidan con lo que finalmente se integre y con el formulario de *Seguridad de los datos* de Google y las *etiquetas de privacidad* de Apple.

---

## 2. Archivos

| Archivo | Cambio |
|---|---|
| `supabase/pendientes/2026-11-24-03-purge-y-borrado-de-cuenta.sql` | Editado (ver arriba) |
| `supabase/pendientes/2026-11-28-moderacion-chat.sql` | **Nuevo** |
| `supabase/functions/delete-account/index.ts` | Suscripciones, referidos, CORS nativo |
| `src/services/moderation.js` | **Nuevo**: bloqueos, reportes, filtro, admin, detección de SQL |
| `src/services/direct-messages.js` | Filtro previo, insert con `select()`, errores traducidos, oculta bloqueados en la lista |
| `src/services/account.js` | `SUPPORT_EMAIL`, `STORE_SUBSCRIPTION_LINKS`, BORRAR sin distinguir mayúsculas |
| `src/components/social/ReportSheet.vue` | **Nuevo** |
| `src/pages/social/DirectChat.vue` | Bloquear/desbloquear/reportar |
| `src/pages/profile/AccountDelete.vue` | **Nuevo** (`/cuenta/borrar`) |
| `src/pages/profile/BlockedUsers.vue` | **Nuevo** (`/cuenta/bloqueados`) |
| `src/pages/profile/ProfileEdit.vue` | Zona de peligro → link a `/cuenta/borrar` |
| `src/pages/legal/DeleteAccountInfo.vue` | **Nuevo** (`/borrar-cuenta`, pública) |
| `src/components/legal/PrivacyContent.vue`, `TermsContent.vue` | Reescritos |
| `src/components/admin/AdminReports.vue` | **Nuevo** |
| `src/pages/admin/AdminPanel.vue` | Pestaña "Reportes" |
| `src/components/FriendsDock.vue` *(zona shell, rama `fix/cuenta-apple-dock`)* | Reportar/bloquear + fix del duplicado |
| `src/router/router.js` *(compartido)* | 3 rutas lazy, agregado aislado |
| `src/components/shell/SettingsSheet.vue` *(compartido, zona shell)* | Fila "Usuarios bloqueados"; "Borrar mi cuenta" siempre visible y navega a la pantalla; se sacó el diálogo inline |

**Chat de escritorio (`src/components/FriendsDock.vue`)** — rama `fix/cuenta-apple-dock`: mismo menú ⋯ (Bloquear/Desbloquear, Reportar usuario), "Reportar mensaje" al tocar un mensaje del otro (reusa `ReportSheet.vue`), input reemplazado por "Desbloquear" si lo bloqueaste, y el optimista se reemplaza por la fila que devuelve el insert (ya no se duplica cuando el servidor tapa palabras). Tocar la hoja de reporte no cierra el dock.

---

## 3. SQL pendiente y orden

Ninguno se aplicó. Probados contra un Postgres 16 local con un esquema de prueba tipo Supabase (roles `anon`/`authenticated`/`service_role`, `auth.uid()` por `request.jwt.claims`): corren **dos veces seguidas sin error** (idempotentes) y pasan los casos de abajo. Igual: **staging primero**.

1. `2026-11-28-moderacion-chat.sql` — independiente de todo lo demás.
2. `2026-11-24-03-purge-y-borrado-de-cuenta.sql` — después de los 01/02 de seguridad según `APLICAR-2026-11-26.md` (rama `chore/sql-prod`). Si se corre antes que el de moderación, saltea `user_blocks`/`content_reports` solo.
3. Después del 03, correr la **consulta de diagnóstico** del final del archivo: si aparece alguna tabla con FK a `auth.users` sin cascada que no esté en la lista, sumarla.
4. Opcional: programar `SELECT cron.schedule('purge-old-content-reports', '17 5 * * *', $$SELECT public._purge_old_content_reports()$$);` (lo promete la política: reportes cerrados se borran al año).

Rollback: bloque comentado al final de cada archivo.

---

## 4. Lo que necesita Alejo

- **Deploy**: `supabase functions deploy delete-account`. Secrets: `STRIPE_SECRET_KEY` y `MERCADOPAGO_ACCESS_TOKEN` (si hay suscripciones web; sin ellos, el borrado de alguien con plan web activo aborta a propósito), y opcional `FRONTEND_URL=https://fulvo.com.ar` (los orígenes de Capacitor ya se suman solos).
- **Variable**: `VITE_ACCOUNT_DELETION=1` en Vercel y en el build nativo (`.env.local`; ya figura en `.env.example`). **Tiene que estar en 1 antes de mandar a revisión**: Apple no acepta "pedilo por mail".
- La moderación **no necesita variable**: se prende sola cuando el SQL existe (`get_blocked_users` responde). Sin el SQL, los botones dicen "Próximamente", sin errores en consola.
- **Google Play Console → Seguridad de los datos → Eliminación de datos**: URL `https://fulvo.com.ar/borrar-cuenta`.
- **App Store Connect**: en las notas de revisión decir que el borrado está en *Avatar → Ajustes → Borrar mi cuenta*, y el reporte/bloqueo en *Mensajes → ⋯* y tocando un mensaje. Dejar una cuenta de prueba con un amigo y un mensaje para que lo prueben.
- Mirar **Admin → Reportes** seguido: las guías piden actuar rápido (apunté a < 24 h en los términos).
- **Sign in with Apple**: cargar los secrets de la sección siguiente, aplicar `2026-11-28-apple-tokens.sql` y deployar `apple-token` + `delete-account`.

---

## Sign in with Apple: revocar el token al borrar la cuenta

Apple exige que, si el usuario entró con Sign in with Apple y borra la cuenta, la app **revoque su token** (`POST https://appleid.apple.com/auth/revoke`). Para revocar hace falta un refresh (o access) token, y lo único que da el login es un *authorization code* que vence a los 5 minutos. Por eso:

1. **Al iniciar sesión con Apple** el cliente llama, sin bloquear el login, a la Edge Function **`apple-token`**:
   - **iOS nativo** (`social-auth.js`): manda el authorization code que devuelve `@capgo/capacitor-social-login` (en el modo actual del plugin viene en `result.accessToken.token`; con `useProperTokenExchange` vendría en `result.authorizationCode`; se toman los dos) y el `aud` del id token como `client_id` (el bundle `ar.com.fulvo.app`). El servidor lo canjea en `/auth/token` por un **refresh token**.
   - **Web** (OAuth de Supabase, `auth.js`): en el `SIGNED_IN` del callback manda `session.provider_refresh_token` con `client_id = VITE_APPLE_CLIENT_ID` (Services ID). El servidor lo valida contra Apple antes de guardarlo. *A verificar en staging*: que Supabase entregue `provider_refresh_token` para Apple; si no viene, ese usuario queda sin token guardado (ver punto 3).
   - El refresh token se guarda **cifrado con AES-GCM** (clave en un secret, la base nunca lo ve en claro) en `apple_auth_tokens`, sin acceso para `anon`/`authenticated`.
2. **Al borrar la cuenta**, `delete-account` (antes de borrar datos) arma el `client_secret` (JWT ES256 firmado con la clave .p8), descifra el token y lo revoca.
3. **Nunca bloquea el borrado**: sin secrets, sin tabla, sin token guardado (p. ej. cuentas de Apple creadas antes de deployar esto) o si Apple responde error → queda en los logs de la función (`delete-account: usuario de Apple sin revocar…`) y el borrado sigue.

**Secrets de las Edge Functions** (Supabase → Project Settings → Edge Functions → Secrets; nunca al repo):

| Secret | Qué es |
|---|---|
| `APPLE_TEAM_ID` | Team ID (developer.apple.com → Membership, 10 caracteres) |
| `APPLE_KEY_ID` | Key ID de la clave "Sign in with Apple" (TIENDAS.md §1.3) |
| `APPLE_PRIVATE_KEY` | Contenido entero del `.p8` (con `-----BEGIN PRIVATE KEY-----`; se aceptan `\n` escapados) |
| `APPLE_CLIENT_IDS` | `ar.com.fulvo.app,ar.com.fulvo.web` (bundle + Services ID). Por defecto sólo el bundle |
| `APPLE_TOKEN_ENC_KEY` | 32 bytes en base64 para cifrar: `openssl rand -base64 32`. **No cambiarla** después: los tokens guardados quedarían ilegibles |

```bash
supabase secrets set APPLE_TEAM_ID=... APPLE_KEY_ID=... APPLE_CLIENT_IDS=ar.com.fulvo.app,ar.com.fulvo.web
supabase secrets set APPLE_PRIVATE_KEY="$(cat AuthKey_XXXXXXXXXX.p8)"
supabase secrets set APPLE_TOKEN_ENC_KEY="$(openssl rand -base64 32)"
supabase functions deploy apple-token
supabase functions deploy delete-account
```

SQL: `supabase/pendientes/2026-11-28-apple-tokens.sql` (tabla nueva, independiente; aplicarlo antes de deployar `apple-token`).

Archivos: `supabase/functions/_shared/apple.ts` (client secret, canje, revocación, cifrado), `supabase/functions/_shared/cors.ts` (CORS web + Capacitor, ahora compartido), `supabase/functions/apple-token/index.ts`, `supabase/functions/delete-account/index.ts`, `src/services/apple-token.js`, `src/services/social-auth.js`, `src/services/auth.js` (3 líneas en el listener).

Verificado localmente (Node 22 con WebCrypto, misma API que Deno): el `client_secret` sale con header `ES256`/`kid`, claims `iss`/`aud`/`sub` correctos y la firma valida con la clave pública; el cifrado AES-GCM ida y vuelta da el mismo token. **No** se pudo probar contra Apple (sin cuenta ni claves): probarlo en staging con una cuenta de Apple de prueba → borrar la cuenta → en <https://appleid.apple.com> → *Iniciar sesión con Apple* FULVO tiene que desaparecer, y en los logs de `delete-account` tiene que aparecer `token de Apple revocado`.

---

## 5. Cómo probarlo

Casos SQL verificados localmente:
- `_mod_filter_text('sos un pelotuuudo')` → `mask`, `"sos un ****"`; `'qué golazo, boludo'` → `ok`; `'MATATE'` → `reject`; `'computadora disputa pijama'` → `ok`; `'hijo de   puta, p3l0tud0'` → tapado.
- A le manda a B "hola pelotudo" → se guarda "hola ****". B intenta reescribir el texto con `update` → sólo cambia `read`.
- B reporta el DM (sale `ok`; el segundo reporte igual da `duplicate`), B bloquea a A → B ve 0 mensajes; A sigue viendo los suyos y **no** ve la tabla de bloqueos; A le escribe a B → `mod_blocked`.
- Insert en chat global con "matate" → `mod_rejected`. Usuario común: `select` directo a `content_reports` → sin permiso; `admin_list_reports()` → `not_authorized`; `purge_user_data(<otro>)` → `forbidden`.
- Admin: lista el reporte con la copia del texto y nombres; oculta el mensaje → ninguno de los dos lo ve; resuelve con nota.
- `purge_user_data(A)` como service_role + borrar A de `auth.users` (A había invitado a B) → anda; el reporte contra A queda con `reported_user_id = NULL` y la copia del texto; bloqueos de A borrados.

En la app (staging, con el SQL y la función):
1. Dos cuentas amigas. A le escribe "sos un forro" → B ve "sos un ****" y A ve el toast.
2. A escribe "matate" → no se manda, aviso de reglas de convivencia.
3. B toca un mensaje de A → "Reportar mensaje" → motivo → con "Bloquear también" → "¡Gracias por avisar!", desaparecen los mensajes de A y el input pasa a "Desbloquear".
4. A le escribe a B → "No podés mandarle mensajes a este usuario."
5. B: Ajustes → Usuarios bloqueados → aparece A → Desbloquear.
6. Admin → Reportes: aparece el reporte; Ocultar mensaje; Marcar resuelto.
7. Cuenta de prueba: Ajustes → Borrar mi cuenta → leer → escribir `borrar` (acepta minúsculas) → "Borrando…" → `/borrar-cuenta?listo=1`. Verificar que no está en Auth ni en `user_profiles`. Repetir en Android (Capacitor) para confirmar el CORS.
8. Sin `VITE_ACCOUNT_DELETION`: la pantalla muestra "Pedir el borrado por mail".
9. Sin el SQL de moderación: menú ⋯ con "Próximamente", Usuarios bloqueados "Próximamente", Admin → Reportes avisa qué SQL falta.

`npm run build` y `npm run test:achievements` pasan.
