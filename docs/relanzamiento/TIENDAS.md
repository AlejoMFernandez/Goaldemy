# FULVO en las tiendas (App Store y Google Play)

Rama `feat/tiendas-nativo` · noviembre 2026.

Esta guía es para vos, Alejo, que nunca publicaste una app. Está todo lo que Apple y Google piden **del lado del código** ya resuelto; lo que falta son **cuentas y claves** que sólo podés sacar vos. Seguila en orden. Donde dice "copiá en base64" está explicado al final ([Anexo: base64](#anexo-pasar-un-archivo-a-base64)).

> **No necesitás una Mac.** Las apps se compilan en GitHub Actions (el workflow `Builds mobile (tiendas)`), que alquila una Mac por un rato.

---

## 0. Qué quedó hecho en el código

| Pieza | Dónde | Estado |
|---|---|---|
| Login con **Google nativo** (Android e iOS) y **Sign in with Apple** (iOS y web) | `src/services/social-auth.js`, `src/pages/auth/AuthPage.vue` | ✅ Aparece sólo si cargás los client IDs (ver §5) |
| Regla de Apple "si hay Google, tiene que haber Apple" | `socialProviders()` en `social-auth.js` | ✅ En iOS, sin Apple configurado no se muestra Google |
| Links de emails (confirmar cuenta, recuperar contraseña) desde la app | `publicOrigin()` en `src/services/native.js` | ✅ Apuntan a `https://fulvo.com.ar` |
| **Proyecto iOS** (Capacitor 8, Swift Package Manager) | `ios/` | ✅ Generado en Linux; se compila en el workflow |
| `Info.plist` en español, `ITSAppUsesNonExemptEncryption=false`, sólo iPhone y vertical | `ios/App/App/Info.plist` | ✅ |
| Permisos: push + Sign in with Apple | `ios/App/App/App.entitlements` | ✅ |
| Manifiesto de privacidad | `ios/App/App/PrivacyInfo.xcprivacy` | ✅ |
| **Notificaciones push** (FCM; iOS vía FCM) con pantalla previa propia después de la 1ª partida | `src/services/push.js`, `src/components/push/` | ✅ Apagado hasta `VITE_PUSH_ENABLED=1` |
| Switches por tipo en Ajustes (racha, sobre, ranking) | `src/components/push/PushSettings.vue` | ✅ Oculto en web |
| Tabla `device_tokens` + preferencias + RPC | `supabase/pendientes/2026-11-28-push-notificaciones.sql` | ⏳ **Sin aplicar** |
| Edge function `send-push` (FCM HTTP v1) + push en `send-streak-reminders` | `supabase/functions/` | ⏳ Sin deployar |
| Íconos de tienda (1024 sin alfa, 512 Play), adaptive de Android, splash, ícono de notificación | `npm run icons` → `store/`, `android/`, `ios/` | ✅ |
| Firma de Android desde secrets | `android/app/build.gradle` | ✅ |
| **Workflow de builds** (AAB + IPA + TestFlight opcional) | `.github/workflows/mobile-builds.yml` | ✅ Manual |

Lo que **no** está en esta rama (lo hacen otras): compras dentro de la app (RevenueCat / IAP), anuncios.

---

## 1. Apple Developer (USD 99 por año)

1. Entrá a <https://developer.apple.com/programs/enroll/> con tu Apple ID (tiene que tener **verificación en dos pasos** activada).
2. Elegí **Individual / Sole proprietor** (persona). No te pide D-U-N-S. En la tienda vas a figurar como "Alejo Martín Fernández".
3. Pagá con tarjeta. La aprobación tarda de unas horas a 2 días. Te llega un mail.
4. Anotá tu **Team ID**: developer.apple.com → Account → Membership details (10 letras/números, ej. `AB12CD34EF`).

### 1.1 Identificador de la app (App ID)

developer.apple.com → **Certificates, Identifiers & Profiles** → Identifiers → **+** → App IDs → App.

- Description: `FULVO`
- Bundle ID: **Explicit** → `ar.com.fulvo.app` (tiene que ser exactamente este, es el mismo de Android).
- Capabilities: tildá **Push Notifications** y **Sign in with Apple**. Guardar.

### 1.2 Sign in with Apple para la web (Services ID)

Identifiers → **+** → **Services IDs**.

- Description: `FULVO Web`, Identifier: `ar.com.fulvo.web` → este valor es **`VITE_APPLE_CLIENT_ID`**.
- Abrilo, tildá **Sign in with Apple** → Configure:
  - Primary App ID: `ar.com.fulvo.app`
  - Domains: `pihoijedkkapkilylavn.supabase.co` y `fulvo.com.ar`
  - Return URL: `https://pihoijedkkapkilylavn.supabase.co/auth/v1/callback`

### 1.3 Clave para Sign in with Apple (.p8)

Keys → **+** → nombre `FULVO Apple Login` → tildá **Sign in with Apple** → Configure → App ID `ar.com.fulvo.app` → Continue → Register → **Download** (se baja UNA sola vez: guardala en un lugar seguro). Anotá el **Key ID**.

Esta misma clave sirve para **revocar el token de Apple cuando alguien borra la cuenta** (Apple lo exige). Cargala como secrets de las Edge Functions (`APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY`, `APPLE_CLIENT_IDS`, `APPLE_TOKEN_ENC_KEY`): ver [CUENTA-MODERACION.md §Sign in with Apple](CUENTA-MODERACION.md#sign-in-with-apple-revocar-el-token-al-borrar-la-cuenta).

### 1.4 Clave para push (APNs, .p8)

Keys → **+** → nombre `FULVO Push` → tildá **Apple Push Notifications service (APNs)** → Register → Download. Anotá el **Key ID**. Esta va a Firebase (§4), no a GitHub.

### 1.5 Certificado de distribución (sin Mac)

Necesitás `openssl` (en Windows viene con Git Bash; en Mac/Linux ya está).

```bash
# 1) Pedido de certificado
openssl genrsa -out fulvo-dist.key 2048
openssl req -new -key fulvo-dist.key -out fulvo-dist.csr -subj "/emailAddress=TU_MAIL/CN=Alejo Martin Fernandez/C=AR"
```

2. developer.apple.com → Certificates → **+** → **Apple Distribution** → subí `fulvo-dist.csr` → descargá `distribution.cer`.
3. Convertilo a `.p12` (elegí una contraseña y anotala):

```bash
openssl x509 -in distribution.cer -inform DER -out fulvo-dist.pem -outform PEM
openssl pkcs12 -export -legacy -inkey fulvo-dist.key -in fulvo-dist.pem -out fulvo-dist.p12
```

(Si tu openssl dice que no conoce `-legacy`, sacalo.) Guardá `fulvo-dist.key` y `fulvo-dist.p12` fuera del repo.

### 1.6 Perfil de aprovisionamiento (App Store)

Profiles → **+** → **App Store Connect** (Distribution) → App ID `ar.com.fulvo.app` → el certificado del paso anterior → nombre `FULVO App Store` → Download (`.mobileprovision`).

> Cada vez que agregues una capability al App ID, regenerá el perfil y actualizá el secret.

---

## 2. App Store Connect (la ficha de la app)

<https://appstoreconnect.apple.com> → Apps → **+** → New App.

- Platform: iOS · Name: **FULVO** (si está tomado: "FULVO: fútbol trivia") · Primary language: **Spanish (Mexico)** · Bundle ID: `ar.com.fulvo.app` · SKU: `fulvo-ios`.

### 2.1 API key para subir a TestFlight desde GitHub

Users and Access → **Integrations** → App Store Connect API → **Team Keys** → **+** → nombre `GitHub`, acceso **App Manager** → Download (`AuthKey_XXXX.p8`, una sola vez). Anotá **Key ID** e **Issuer ID** (arriba de la tabla).

### 2.2 Qué completar en la ficha

- **App Privacy** (privacidad): "Sí, recopilamos datos". Todo **vinculado al usuario**, **no** usado para rastreo, propósito **Funcionalidad de la app**:
  - Información de contacto → Email · Nombre
  - Identificadores → ID de usuario · ID del dispositivo (token de push)
  - Contenido del usuario → Fotos (foto de perfil) · Otro contenido (chat y mensajes)
  - Uso → Interacción con el producto (partidas) · Contenido de juego
  - Compras → Historial de compras (cuando estén las compras dentro de la app)
  - Es lo mismo que declara `PrivacyInfo.xcprivacy`; si algo cambia, actualizá los dos.
- **Privacy Policy URL**: `https://fulvo.com.ar/privacidad` · **Support URL**: `https://fulvo.com.ar`.
- **Age rating**: respondé el cuestionario con honestidad. Hay **chat entre usuarios** (contenido generado por usuarios) → marcá que sí y que hay herramientas de reporte/bloqueo. Debería quedar en **13+**.
- **Category**: Games → Trivia (secundaria: Sports).
- **Screenshots**: como la app es sólo iPhone, alcanza con capturas de **6,9"** (1320 × 2868). Mínimo 3.
- **App Review Information**: cargá una **cuenta de prueba** (email + contraseña de un usuario de FULVO ya confirmado). Sin esto, rechazan.
- **Export compliance**: no te lo va a preguntar (ya está `ITSAppUsesNonExemptEncryption=false`).
- **Borrar cuenta**: Apple lo exige. Está en Ajustes → "Borrar mi cuenta" (con `VITE_ACCOUNT_DELETION=1`; si el usuario entró con Apple, también se revoca su token).

---

## 3. Google Play Console (USD 25, una sola vez)

1. <https://play.google.com/console/signup> → cuenta **Personal**. Pagás USD 25 y verificás identidad (DNI + a veces un video selfie). Tarda unos días.
2. **Regla de cuentas personales nuevas**: antes de publicar en producción tenés que hacer una **prueba cerrada con al menos 12 testers que la tengan instalada 14 días seguidos**. Arrancá esto lo antes posible:
   - Armá un **Grupo de Google** (groups.google.com) tipo `fulvo-testers@googlegroups.com` y sumá a 15-20 amigos (por las dudas de que alguno se baje).
   - Ellos tienen que: aceptar la invitación (link de "opt-in" que te da la consola), instalar la app desde Play y **no desinstalarla** en 14 días.
   - Pasados los 14 días: Panel → "Solicitar acceso a producción" (te hacen unas preguntas sobre la prueba).
3. Crear app: **Create app** → nombre FULVO · idioma Español (Latinoamérica) · App · Gratis.

### 3.1 Keystore de subida (una sola vez, guardalo como oro)

Necesitás Java (si no lo tenés: instalá "Temurin 21" de adoptium.net).

```bash
keytool -genkeypair -v -keystore fulvo-upload.jks -alias fulvo -keyalg RSA -keysize 2048 -validity 10000
```

Te pide contraseña (keystore) y datos personales. Anotá la contraseña y el alias (`fulvo`). Si usás la misma contraseña para la clave, mejor.

> Google re-firma la app con su propia clave (**Play App Signing**, viene activado). Si perdés el keystore de subida se puede resetear desde la consola, pero es un trámite: hacé backup (Drive + pendrive).

### 3.2 Primer upload (manual, una vez)

1. Corré el workflow (§6) con `platform = android`. Bajá el artefacto `fulvo-android-…` → adentro está `app-release.aab`.
2. Play Console → tu app → Test and release → Testing → **Closed testing** → crear pista → **Create release** → subí el `.aab` → testers: el Grupo de Google → Guardar y enviar a revisión.
3. Después de esto, las siguientes versiones las podés subir a mano igual, o automáticas a la pista **internal** con `PLAY_SERVICE_ACCOUNT_JSON` (opcional, ver §6).

### 3.3 Huellas SHA-1 (para el login con Google en Android)

- **Upload key**: `keytool -list -v -keystore fulvo-upload.jks -alias fulvo` → copiá la línea SHA1.
- **Play App Signing key**: Play Console → Test and release → Setup → **App integrity** → App signing → "App signing key certificate" → SHA-1.
Las dos van en Google Cloud (§5.1).

### 3.4 Qué completar en la ficha (Policy → App content)

- **Privacy policy**: `https://fulvo.com.ar/privacidad`.
- **App access**: "Algunas funciones requieren login" → cargá la misma cuenta de prueba que en Apple.
- **Ads**: "No, mi app no tiene anuncios" (si más adelante se prende `VITE_ADS_ENABLED`, cambialo a Sí).
- **Content rating** (cuestionario IARC): categoría Juego/Trivia; marcá que **los usuarios pueden interactuar** (chat) y que **no** hay apuestas con dinero real. Queda ~PEGI 12 / Teen.
- **Target audience**: **13 años o más** (no marques menores de 13: te mete en las reglas de Familias).
- **Data safety**: mismos datos que en Apple: Email, Nombre, ID de usuario, Fotos, Mensajes en la app, Actividad en la app, ID del dispositivo (push). Todos: recopilados, **no compartidos**, cifrados en tránsito, **el usuario puede pedir que se borren**. Link de borrado de cuenta: `https://fulvo.com.ar/borrar-cuenta`.
- **Government / Financial / Health / News**: No.
- **Store listing**: ícono `store/play-store-512.png` (lo genera `npm run icons`), **feature graphic** 1024 × 500 (falta diseñarlo), mínimo 2 capturas de celular, descripción corta (80) y larga.

---

## 4. Firebase (para las notificaciones push)

1. <https://console.firebase.google.com> → Add project → `fulvo` (Analytics: podés decir que no).
2. **Android**: Add app → Android → package `ar.com.fulvo.app` → descargá `google-services.json`.
3. **iOS**: Add app → Apple → bundle `ar.com.fulvo.app` → descargá `GoogleService-Info.plist`. (Los pasos de "agregar SDK" ignoralos: ya está hecho.)
4. Project settings → **Cloud Messaging** → Apple app configuration → **APNs Authentication Key** → subí la clave `.p8` del §1.4 con su Key ID y tu Team ID.
5. Project settings → **Service accounts** → **Generate new private key** → se baja un JSON. Ese JSON entero va como secret de Supabase `FCM_SERVICE_ACCOUNT` (§7). **No** va a GitHub ni al repo.

---

## 5. Login con Google y Apple

### 5.1 Google Cloud (mismo proyecto donde está el login de Google de la web)

console.cloud.google.com → APIs & Services → **Credentials**:

- El client **Web application** que ya usa Supabase → su Client ID es **`VITE_GOOGLE_WEB_CLIENT_ID`**.
- **+ Create credentials → OAuth client ID → Android**: package `ar.com.fulvo.app` + SHA-1 de la upload key. Creá **otro** igual con el SHA-1 de Play App Signing. (No se usan en el código, sólo autorizan la app.)
- **+ Create credentials → OAuth client ID → iOS**: bundle `ar.com.fulvo.app`. Su Client ID es **`VITE_GOOGLE_IOS_CLIENT_ID`** y el "iOS URL scheme" (`com.googleusercontent.apps.…`) es **`GOOGLE_IOS_REVERSED_CLIENT_ID`**.

### 5.2 Supabase → Authentication → Providers

- **Google**: en "Client IDs" (Authorized Client IDs) poné, separados por coma: el Web, el iOS (y los de Android). Dejá **apagado** "Skip nonce check".
- **Apple**: activalo.
  - Client IDs: `ar.com.fulvo.web,ar.com.fulvo.app` (el Services ID para la web y el bundle para la app).
  - Secret Key (para OAuth web): Supabase te deja generarla desde la `.p8` del §1.3 (Team ID + Key ID + Services ID). **Vence a los 6 meses**: agendá renovarla. La app de iOS no la necesita.
- Authentication → URL Configuration → Redirect URLs: que estén `https://fulvo.com.ar/**`.

---

## 6. GitHub: variables, secrets y cómo correr el workflow

Repo → **Settings → Secrets and variables → Actions**.

**Variables** (pestaña Variables; son públicas):

| Nombre | Valor |
|---|---|
| `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY` | los mismos de Vercel |
| `VITE_GOOGLE_WEB_CLIENT_ID` | §5.1 |
| `VITE_GOOGLE_IOS_CLIENT_ID` | §5.1 |
| `GOOGLE_IOS_REVERSED_CLIENT_ID` | §5.1 (`com.googleusercontent.apps.…`) |
| `VITE_APPLE_CLIENT_ID` | `ar.com.fulvo.web` |
| `VITE_PUSH_ENABLED` | `1` cuando terminaste §4 y §7 |
| `VITE_SERVER_ECONOMY`, `VITE_ACCOUNT_DELETION` | igual que en Vercel (`VITE_ACCOUNT_DELETION=1` es obligatorio para las tiendas) |

En **Vercel** agregá también `VITE_APPLE_CLIENT_ID` (botón de Apple en la web).

**Secrets** (pestaña Secrets; nadie los puede volver a ver):

| Secret | Qué es |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | `fulvo-upload.jks` en base64 |
| `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD` | §3.1 (alias `fulvo`) |
| `ANDROID_GOOGLE_SERVICES_JSON` | `google-services.json` en base64 (§4) |
| `PLAY_SERVICE_ACCOUNT_JSON` | opcional: JSON (texto plano) de una cuenta de servicio de Google Cloud invitada en Play Console → Users and permissions con permiso de "Release to testing tracks" |
| `IOS_TEAM_ID` | §1 |
| `IOS_DIST_CERT_P12_BASE64` / `IOS_DIST_CERT_PASSWORD` | §1.5 |
| `IOS_PROVISIONING_PROFILE_BASE64` | §1.6 |
| `IOS_GOOGLE_SERVICE_INFO_PLIST` | `GoogleService-Info.plist` en base64 (§4) |
| `ASC_KEY_ID` / `ASC_ISSUER_ID` / `ASC_KEY_P8_BASE64` | §2.1 (el `.p8` en base64) |

**Correrlo**: pestaña **Actions** → "Builds mobile (tiendas)" → **Run workflow** → elegí la rama, plataforma (ambas / android / ios), versión (`1.0.0`), si sube a Play (pista interna) y si sube a TestFlight. Al terminar (10-25 min), abajo en la corrida están los **Artifacts** para descargar (`.aab`, `.apk`, `.ipa`).

- El número de build (`versionCode` / `CFBundleVersion`) es el número de corrida: sube solo.
- Sin secrets de firma, Android sale sin firmar y iOS sólo se compila para simulador (sirve para ver que el proyecto anda). Arrancá corriéndolo así para probar.
- El `.apk` lo podés instalar directo en tu Android para probar (habilitá "instalar apps de orígenes desconocidos").
- TestFlight: después de subir, el build aparece en App Store Connect → TestFlight en ~15 min. Agregate como tester interno y probalo con la app TestFlight. Cuando esté OK: App Store → tu versión → elegí el build → **Submit for Review**.

---

## 7. Supabase: SQL y funciones de push

Orden (después de los parches de seguridad de `supabase/pendientes/README.md`):

1. **Staging primero.** SQL Editor → pegá `supabase/pendientes/2026-11-28-push-notificaciones.sql` → Run. Es idempotente y transaccional. (Lo probé en un Postgres 16 local con tablas falsas: aplica dos veces sin error y el RLS no deja ver tokens ajenos.)
2. Secrets de funciones:
   ```bash
   supabase secrets set FCM_SERVICE_ACCOUNT="$(cat fulvo-firebase-adminsdk.json)"
   supabase secrets set CRON_SECRET=una-frase-larga-al-azar   # si no existe ya
   ```
3. Deploy (la función valida `CRON_SECRET`, por eso sin verificación de JWT):
   ```bash
   supabase functions deploy send-push --no-verify-jwt
   supabase functions deploy send-streak-reminders --no-verify-jwt
   ```
4. Crons: descomentá el bloque `cron.schedule` del final del `.sql` (sobre del día 18 h, ranking cada 3 h). La racha ya sale con el cron de `send-streak-reminders` (email + push).
5. En GitHub poné `VITE_PUSH_ENABLED=1` y volvé a correr el workflow.

**Ganchos para más avisos**: `send-push` acepta un envío puntual:
```json
{ "kind": "duelo", "user_ids": ["…"], "title": "Te desafiaron", "body": "Aceptá el duelo de hoy", "route": "/social" }
```
Respeta el log del día (no repite el mismo tipo el mismo día). Para que un tipo nuevo tenga switch propio, sumá la columna en `push_preferences` y el ítem en `PUSH_KINDS` (`src/services/push.js`).

---

## 8. Cómo probar

- **Web**: con `VITE_APPLE_CLIENT_ID` en `.env.local`, `/login` muestra "Continuar con Apple" arriba de Google. Sin la variable, sólo Google (como antes).
- **Android** (APK del workflow): login con Google abre la hoja del sistema; tras la primera partida terminada aparece "¿TE AVISAMOS?"; en Ajustes aparece "Avisos en el celu".
- **iOS** (TestFlight): igual + "Continuar con Apple".
- **Push a mano** (sin esperar al cron):
  ```bash
  curl -X POST https://pihoijedkkapkilylavn.supabase.co/functions/v1/send-push \
    -H "x-goaldemy-cron-secret: TU_CRON_SECRET" -H "Content-Type: application/json" \
    -d '{"kind":"prueba","user_ids":["TU_USER_ID"],"title":"Hola","body":"Push de prueba","route":"/"}'
  ```
  Con `"dry_run": true` te dice a cuántos celus le llegaría sin mandar nada.

---

## 9. Variables nuevas (resumen)

`VITE_GOOGLE_WEB_CLIENT_ID`, `VITE_GOOGLE_IOS_CLIENT_ID`, `VITE_APPLE_CLIENT_ID`, `VITE_PUSH_ENABLED`, `VITE_APP_VERSION` (la pone el workflow), `VITE_PUBLIC_URL` (opcional, default `https://fulvo.com.ar`). Todas en `.env.example`.

## 10. Pendientes / avisos

- **No se compiló nativo acá** (el entorno del agente no tiene Android SDK ni Xcode). La primera corrida del workflow es la verdadera prueba: si falla, mirá el log del paso que se pone rojo.
- El proyecto iOS usa **Firebase por Swift Package Manager** agregado a mano en `project.pbxproj`; la primera compilación descarga los paquetes (tarda unos minutos).
- **Logo**: el master (`public/goaldemy.png`) mide 194 px; el 1024 de App Store sale blando. Si tenés el logo en SVG o 1024+, corré `node scripts/generate-icons.mjs ruta/al/logo.png`.
- Falta diseñar el **feature graphic** de Play (1024 × 500) y sacar las **capturas**.
- **Compras dentro de la app**: Apple y Google no aceptan MercadoPago/Stripe para contenido digital en la app (lo cubre otra rama).
- El secret de Apple para OAuth web en Supabase **vence cada 6 meses**.
