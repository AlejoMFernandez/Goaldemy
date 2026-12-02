# Seguridad S1 · web, proxy y cliente (rama `seguridad/s1-web`)

Sale de `docs/auditoria-seguridad-2026-12.md` (secciones b, h, i y "Extra"). Parte de `seguridad/s0-perfiles`.

## Orden para aplicar

1. **Front** (esta rama): se puede deployar antes o después del SQL; todo degrada con gracia.
2. **SQL pendientes** (en este orden, ninguno aplicado):
   1. `supabase/pendientes/2026-12-01-perfil-links-seguros.sql`
   2. `supabase/pendientes/2026-12-01-notificaciones-seguras.sql`
3. Después de deployar, mirar la consola del navegador en fulvo.com.ar (inicio, una liga, un partido, perfil, tienda, checkout de Mercado Pago, login con Google) buscando errores `Content-Security-Policy`.

## 1. Cabeceras (`vercel.json`)

Para todo el sitio:

| Cabecera | Valor |
|---|---|
| `X-Content-Type-Options` | `nosniff` |
| `Referrer-Policy` | `strict-origin-when-cross-origin` |
| `X-Frame-Options` | `DENY` (para navegadores viejos; el que manda es `frame-ancestors`) |
| `Permissions-Policy` | cámara, micrófono, geolocalización, pagos, USB, sensores, etc. apagados; `fullscreen`, `web-share` y `clipboard-write` sólo propios (la app comparte y copia links) |
| `Strict-Transport-Security` | `max-age=63072000` (2 años). Sin `includeSubDomains` ni `preload` hasta confirmar que ningún subdominio de fulvo.com.ar sirve sólo HTTP. |
| `Cross-Origin-Opener-Policy` | `same-origin-allow-popups` |

**CSP en modo enforcing** (no Report-Only). En `fulvo.com.ar`:

```
default-src 'self';
script-src 'self';
style-src 'self' 'unsafe-inline';
img-src 'self' data: blob: https://images.fotmob.com https://flagcdn.com https://pihoijedkkapkilylavn.supabase.co https://*.googleusercontent.com;
font-src 'self' data:;
connect-src 'self' https://pihoijedkkapkilylavn.supabase.co wss://pihoijedkkapkilylavn.supabase.co https://images.fotmob.com https://flagcdn.com;
media-src 'self' blob:; worker-src 'self' blob:; manifest-src 'self';
frame-src 'none'; frame-ancestors 'none'; object-src 'none'; base-uri 'self'; form-action 'self';
upgrade-insecure-requests
```

Por qué estoy seguro de que no rompe nada (revisé `src/`, `index.html` y el `dist/` compilado):

- **Scripts**: el build no tiene ningún `<script>` inline ejecutable (los dos `application/ld+json` son datos, CSP no los bloquea). No hay `eval`/`new Function` ni templates en runtime. AdMob, RevenueCat y el login social nativo se importan sólo dentro de la app nativa, donde estas cabeceras no aplican.
- **Estilos**: Vue usa `:style` y hay `style=""` en templates, por eso `'unsafe-inline'` en `style-src` (aceptable: no ejecuta código).
- **connect-src**: Supabase (REST, Auth, Storage, Functions y Realtime por `wss://`), `/api/fotmob` y los sonidos (mismo origen). `images.fotmob.com` y `flagcdn.com` están porque el **service worker** de Workbox los pide con `fetch()` (reglas `NetworkOnly`/`CacheFirst` de `vite.config.js`), y eso cuenta como `connect-src`.
- **img-src**: escudos y jugadores de FotMob, banderas de flagcdn, Storage de Supabase (capturas de reportes en el admin), `blob:` (preview de la captura) y `*.googleusercontent.com` por si algún avatar viene de Google. Los `icon_url` de icons8 de la tabla `achievements` no se pintan como imagen.
- **Pagos**: Mercado Pago y Stripe se usan por redirección (`window.location.href = data.url` en `checkout.js`), no hay SDK en el navegador. La navegación no la limita la CSP.
- **Login con Google/Apple en web**: OAuth de Supabase por redirect. Igual que arriba.
- **Push/analytics**: no hay en web (push es sólo nativo, por FCM). Tampoco Vercel Analytics.

**Previews de Vercel**: cualquier host que no sea `fulvo.com.ar` (`*.vercel.app`) recibe la misma CSP más lo que necesita la Vercel Toolbar (`vercel.live`, `vercel.com`, `assets.vercel.com`, `wss://ws-us3.pusher.com`). Si hiciera falta, se puede pasar esa variante a `Content-Security-Policy-Report-Only`.

**Pendiente**: la app nativa sirve el bundle local, así que estas cabeceras no le llegan. Se puede sumar una CSP por `<meta>` sólo para nativo más adelante (tiene que permitir `https://fulvo.com.ar/api/fotmob`).

## 2. Proxy de FotMob

Antes: rewrite `/fotmob/:path*` → `https://www.fotmob.com/:path*`. Servía **cualquier** página de FotMob (HTML y JS) bajo `fulvo.com.ar`, con acceso al `localStorage` de la app, y era un proxy anónimo con el ancho de banda de Vercel.

Ahora:

- **`api/fotmob.js`** (Vercel Function, Node, `export default { fetch }`) con la lógica en **`api/_lib/fotmob-core.js`** (los archivos con `_` no se publican como función).
- **Lista blanca** (todo lo demás → 400):
  - `?kind=league&id=<1-9 dígitos>&tab=table|stats|fixtures|overview`
  - `?kind=team&id=<dígitos>`
  - `?kind=match&path=/matches/<slug>/<código>` (con o sin prefijo de idioma)
- **Siempre JSON**: el `buildId` de Next y el `__NEXT_DATA__` del partido se sacan del HTML **en el servidor**. Del partido sólo se devuelve `general`, `header`, `content.matchFacts` y `content.stats` (lo que usa `parseMatchDetails`).
- Sólo `GET`/`HEAD` (`OPTIONS` → 204, el resto → 405). No reenvía cookies ni cabeceras del cliente y no devuelve `Set-Cookie`. Sigue redirects sólo si quedan dentro de `www.fotmob.com`. Timeout de 8 s.
- Respuestas: `Content-Type: application/json`, `nosniff`, `CSP: default-src 'none'`, `Access-Control-Allow-Origin: *`, porque son datos públicos sin credenciales y la app nativa los pide desde `https://localhost` o `capacitor://localhost`. CORS no frena a un cliente que no sea un navegador, así que abrirlo no agrega riesgo.
- **Caché en la CDN**: liga y partido `s-maxage=30, stale-while-revalidate=120`; equipo `s-maxage=600`; errores 10 s y 400 una hora. Así casi nunca se llega a FotMob.
- `src/services/fotmob.js` pide a `/api/fotmob` (web y PWA). En la app nativa usa `publicOrigin()` + `/api/fotmob`, o sea `https://fulvo.com.ar/api/fotmob` (o `VITE_PUBLIC_URL`). `VITE_FOTMOB_API` lo pisa si hace falta.
- **Dev**: `vite.config.js` monta la misma lógica como middleware en `npm run dev` y `npm run preview`. Se fue el proxy `/fotmob` de Vite.
- Service worker: `navigateFallbackDenylist` y `NetworkOnly` pasan de `/fotmob/` a `/api/`.
- El catch-all de la SPA en `vercel.json` excluye `/api/` (Vercel ya resuelve primero las funciones; queda explícito).

**Transición**: una PWA con el bundle viejo pide `/fotmob/…`, que ahora devuelve el `index.html`, así que las ligas fallan con "Reintentar" hasta que el service worker se actualiza (`autoUpdate` + `skipWaiting`: en la próxima apertura).

**Probado**: con `fetch` simulado (en el sandbox FotMob da 403) probé liga, buildId vencido (404, buildId nuevo y reintento), equipo, partido (recorta el payload), rutas con `../`, `//evil.com`, ids no numéricos, `POST` (405) y `OPTIONS` (204). El middleware lo probé con `vite preview` (400 para `kind=raw`, 502 sin red). **Falta probarlo con FotMob real**, en el preview de Vercel.

## 3. Links de perfil

- **`src/services/safe-url.js`**:
  - `safeUrl(raw, {hosts})`: sólo `https://`; descarta espacios, control y `usuario:clave@`; con `hosts`, el dominio o un subdominio.
  - `safeSocialUrl(type, raw)`: los dominios por red son `instagram.com`, `x.com`/`twitter.com`, `linkedin.com` y `github.com`.
  - `normalizeSocialInput` (al guardar): acepta `instagram.com/vos` (le agrega `https://`) y pasa `http://` a `https://`.
- **`Profile.vue`**: los íconos de redes sólo salen si `safeSocialUrl` devuelve algo (`rel="noopener noreferrer"`).
- **`ProfileEdit.vue`**: valida los cuatro links antes de guardar y muestra el error debajo del campo y en un toast. Topes: nombre 40, bio 280, carrera 80 (`maxlength` y recorte).
- `avatar_url` sólo se usa en `<img src>` (un `javascript:` ahí no ejecuta) y ninguna pantalla deja cargarlo. Igual la base lo limita a `https://`.
- No encontré otros `:href` con datos de usuario. Los `mailto:` y los links de tiendas son constantes. `window.location.href` sólo recibe la URL que devuelve la edge function de checkout.
- **SQL** (`2026-12-01-perfil-links-seguros.sql`): trigger `user_profiles_sanitize` (BEFORE INSERT/UPDATE, para todos los roles):
  - las redes quedan en `NULL` si no son `https://` del dominio esperado o pasan de 300 caracteres; `avatar_url`, si no es `https://` o pasa de 500;
  - recorta `display_name` 40, `bio` 280, `career` 80 y los favoritos 80, y saca los caracteres de control;
  - `nationality_code` tiene que ser `ar` o `gb-eng`.
  - Limpia las filas existentes. Lo que cambia queda en `backup_20261201.s1_user_profiles_links`.

## 4. `bug_reports` (XSS contra el admin)

- **`AdminBugReports.vue`**: la `url` sólo es link si es una ruta de la propia app (mismo origen, se pinta el path relativo). Si no, va como texto.
- **SQL** (mismo archivo que el punto 3):
  - Se borran todas las políticas INSERT, sea cual sea su nombre, y se crea `"bug_reports insert own"` (`TO authenticated WITH CHECK (user_id = auth.uid())`). Reportar sin sesión no está permitido: `submitBugReport` manda `user_id` de la sesión y la política vieja ya era sólo `authenticated`.
  - Trigger `bug_reports_before_insert`, sin `SECURITY DEFINER` porque mira `current_user`:
    - desde el cliente fuerza `user_id = auth.uid()` y `status = 'open'`;
    - tope de **10 por hora** por usuario, contado con `_s1_bug_reports_recent()` (`SECURITY DEFINER`, sólo cuenta los tuyos);
    - `url` `http(s)://` o `capacitor://` (la app iOS) de hasta 2048 caracteres, si no `NULL` (el reporte entra igual);
    - `message` hasta 2000, `contact` 200, `user_agent` 500.
  - Pone en `NULL` las `url` peligrosas que ya estaban guardadas.

## 5. `notifications`

Quién inserta (revisé `src/` y `supabase/`):

| Origen | Tipo | De → a |
|---|---|---|
| `connections.sendRequest` | `connection_request` | yo → user_b |
| `connections.acceptRequest` | `friend_accepted` + `friend_added` | user_b(yo) → user_a; user_a → yo (historial) |
| `connections.disconnectWith` | `friend_removed` ×2 | cada uno → el otro (`initiator_id` = yo) |
| `send_duel_challenge` (SQL, SECURITY DEFINER) | `duel_challenge` | servidor; no pasa por RLS |

Como `friend_added` y `friend_removed` tienen un `from_user` que no es el que llama, una política `from_user = auth.uid()` no alcanzaba. Por eso van **RPC `SECURITY DEFINER`** (`2026-12-01-notificaciones-seguras.sql`):

- `notify_connection_request(p_connection_id)`: la conexión existe, está `pending` y la mandaste vos. No avisa si el destinatario te bloqueó (`user_blocks`, si existe). Una sola vez por solicitud.
- `notify_friend_accepted(p_connection_id)`: está `accepted` y vos sos `user_b`. Una sola vez.
- `remove_connection(p_connection_id)`: sos parte. Borra la conexión y deja los dos `friend_removed`, todo atómico.
- Tope: 30 avisos por minuto por usuario (`payload.actor_id`).
- Se borran **todas** las políticas INSERT/ALL de `notifications` y se revoca `INSERT` (y `DELETE`/`TRUNCATE`) a `anon` y `authenticated`. Lectura y "marcar leída" propias siguen.

Cliente (`connections.js`): llama a las RPC. Si la función no existe (`PGRST202`/`42883`) cae al insert directo de antes. Un front viejo con el SQL aplicado sólo pierde el aviso, porque los inserts eran best-effort con `try/catch`.

## 6. Realtime

- `achievements-realtime.js`: `user_achievements` con `filter: user_id=eq.<uid>`. Antes recibía los logros de **todos** (la política SELECT de `user_achievements` es para todo `authenticated`) y los descartaba en el cliente.
- `levelup-realtime.js`: `xp_events` con `filter: user_id=eq.<uid>`. Un comentario viejo decía que con filtro "dejaban de llegar" eventos. Si pasara, `xp.js → detectAndToastLevelUp()` detecta la subida igual, porque lo llaman `awardXp` y los reclamos.
- `direct-messages.js` (`subscribeConversation`): dos listeners por evento, `sender_id=eq.<peer>` y `recipient_id=eq.<peer>`, en vez de toda la tabla.
- Ya filtraban bien: `AppNavBar` (notifications/connections) y `FriendsDock` (DM).
- Los canales sólo se recrean si **cambia el usuario** (`channelUserId`), no en cada `TOKEN_REFRESHED`/`USER_UPDATED`. Ahora `levelup-realtime` guarda el `unsubscribe` del listener de Auth, y los nombres de canal llevan el uid.
- **Falta probarlo contra Realtime real**: que lleguen el toast de logro y la subida de nivel.

## 7. Dependencias

- `npm audit fix` (sin `--force`): `vue` 3.5.46, `vite` 7.3.8, `sharp` 0.35.6 y transitivas (`postcss`, `nanoid`, `picomatch`, `ws`, `cross-spawn`…).
- `tailwindcss` y `@tailwindcss/vite` pasan a `devDependencies`. Vercel y el CI instalan las dev con `npm ci`.
- `npm audit --omit=dev`: **0 vulnerabilidades**.
- Quedan 5, todas de build:
  - `tar` 7.x (alta): lo piden `@capacitor/cli` y `@tailwindcss/oxide`; el fix sólo está en 8.x.
  - `glob`/`minimatch` de `workbox-build` (moderadas): el fix es bajar `vite-plugin-pwa` a 1.1.0, un cambio mayor. Conviene esperar un parche.

## 8. Android / Capacitor

- `AndroidManifest.xml`: `allowBackup="false"`, `fullBackupContent="false"`, `dataExtractionRules="@xml/data_extraction_rules"` (excluye todo, en la nube y entre equipos, Android 12+) y `usesCleartextTraffic="false"`.
- `capacitor.config.json`: sin cambios. No tiene `server.url`, `allowNavigation` ni `cleartext`, y tiene `android.allowMixedContent: false`. El esquema es el `https` que trae Capacitor 8 por defecto.
- iOS: `Info.plist` no tiene excepciones de ATS.
- No hay Android SDK en el sandbox: el manifest se validó como XML y el build nativo lo prueba el job de Android del CI.
