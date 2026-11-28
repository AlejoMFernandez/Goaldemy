# Escritorio + Prode afuera + ligas (rama `feat/escritorio-prode`)

## Qué se hizo

### 1. Barra lateral en escritorio (≥1024px)
- La navbar de arriba de escritorio se reemplazó por **`DesktopSidebar`**, fija a la izquierda. Mobile (<1024px) no cambia: siguen `TopBar` + `TabBar`.
- **Mismas secciones y mismo criterio de ruta activa** que la tab bar: las dos leen `src/components/shell/nav-tabs.js`. Para sumar o sacar una sección, se toca sólo ese archivo.
- Arriba: logo FULVO y botón para contraer. Después: tu cuenta (avatar con su borde, nombre, rango + nivel + barra de XP → abre la hoja de ajustes) y la billetera (Fichas · Balones → `/tienda`). Sin sesión: **Entrar** + "Creá tu cuenta gratis".
- **JUGAR destacado** con el mismo disco navy, aro dorado e `/iconclaro.png` del TabBar.
- Estado activo: una **pastilla dorada que se desliza** a la sección actual (resorte suave; sin animación con `prefers-reduced-motion`).
- **Contraíble a íconos** (se recuerda en `localStorage` → `fulvo:nav_collapsed`; si nunca se eligió, arranca contraída por debajo de 1280px). Contraída, el nombre de cada acceso aparece al pasar el mouse **y** al enfocar con teclado, y siempre queda como nombre accesible.
- Accesos secundarios: **Buscar** (panel al lado de la barra, también con **Ctrl/⌘+K**, Esc lo cierra), **Notificaciones** (con contador), **Hacete PRO** (`/pricing`) y **Ajustes** (la misma hoja de ajustes de mobile, que en escritorio se ve como panel centrado).
- Teclado: la barra es lo primero en el orden de Tab, foco dorado visible en todo, ↑/↓/Inicio/Fin para moverse entre accesos, link "Saltar al contenido" (aparece al apretar Tab).
- El contenido queda centrado con un ancho cómodo (máx. 1360px en escritorio) y se corre con la barra (animado al contraer/expandir). Los elementos que ocupan todo el ancho (hero del inicio, ticker de partidos) ahora usan `--fb-w` = ancho de la pantalla menos la barra.
- `AppNavBar.vue` sigue montada pero invisible: mantiene usuario, cosméticos y notificaciones en tiempo real y los pasa a `shellState`. Su `<nav>` oculto sigue siendo el primero del documento, así `GameShell` calcula bien el alto del juego (en escritorio los juegos ahora usan todo el alto de la pantalla).

### 2. Prode afuera de esta versión
- Flag **`VITE_PRODE_ENABLED`** (apagado por defecto), en `src/services/features.js` (`PRODE_ENABLED`, `isProdeAchievement`).
- En esta rama base **no había UI de Prode** (la pestaña "Pronósticos", las RPCs y la edge function viven en la rama `worktree-prode`, que nunca se mergeó). Lo que sí se apaga:
  - `/prode/*` y `/pronosticos/*` → redirigen a `/competiciones` (links viejos o compartidos no dan 404).
  - Los logros `prode_*` (que existen en la tabla `achievements` de producción) no se listan en el catálogo, así nadie ve como "pendientes" logros que no se pueden conseguir.
- No se borró nada. **Si se mergea `worktree-prode` más adelante**: envolver la pestaña "Pronósticos" de `CompetitionPage.vue` y cualquier tarjeta/menú nuevo con `PRODE_ENABLED`.
- Las vistas de partidos de las ligas **no dependen del flag**.

### 3. Ligas (partidos, tablas, goleadores)
- **Lista de ligas en un solo lugar**: `src/services/competitions.js` (`COMPETITIONS`). El comentario de arriba explica cómo sumar una liga en 4 pasos. `fotmob.js` ya no tiene su propia lista: deriva `LEAGUES` (ticker de partidos del inicio y filtro de Equipos) de las entradas con `home: true` (las mismas 7 de antes). Campos nuevos opcionales: `home`, `featured`, `flag`.
- `fotmob.js`: caché de 25 s por liga y pestaña con pedidos en vuelo compartidos; el `buildId` se pide una sola vez (antes el hub bajaba ~30 veces el HTML de FotMob al abrir). `getLeagueOverview` devuelve `failed: true` si FotMob no respondió nada; `getSeasonStatus` devuelve `unknown: true` en vez de "Fuera de temporada" cuando no sabe. Los errores de red van como `warn`, sin rojos en consola.
- **Hub `/competiciones`**: destacada dinámica (la `featured` en vivo, si no la que esté en temporada, si no la primera), estados en vivo que se prenden a medida que llegan (4 pedidos a la vez), aviso con **Reintentar** si FotMob no responde, filtros de 44px con `aria-pressed`, contador "N en vivo", "En vivo" escrito en la tarjeta (no sólo en hover), iniciales cuando un logo no carga. 2 columnas en 375px.
- **Página de liga `/leagues/:slug`**: link para volver a Competiciones, esqueleto de carga, estados de **error** (con Reintentar) y de **competición inexistente**, en mobile los **partidos van primero** y después la tabla y los goleadores; filas de partidos, flechas de fecha y pestañas de 44px, resultado más grande, hora en 24 h. El refresco automático es cada 30 s sólo si hay un partido en vivo (5 min si no) y no pide nada con la pestaña en segundo plano.

## Archivos
- Nuevos: `src/components/shell/DesktopSidebar.vue`, `DesktopSearch.vue`, `desktop-nav.js`, `nav-tabs.js`, `src/services/features.js`, `.env.example`.
- Tocados (zona Shell): `src/App.vue`, `src/components/AppNavBar.vue` (sólo se oculta el header), `src/components/shell/TabBar.vue` (lee `nav-tabs.js`), `src/components/shell/SettingsSheet.vue` (CSS de escritorio), `src/components/home/MatchTicker.vue` y `src/pages/Landing.vue` (sólo el CSS full-bleed).
- Ligas: `src/pages/leagues/CompetitionsHub.vue`, `CompetitionPage.vue`, `src/services/competitions.js`, `src/services/fotmob.js`.
- **De otras zonas (cambios mínimos)**: `src/router/router.js` (2 redirects de Prode), `src/services/achievements.js` (filtro `prode_*`, Progresión), `src/services/fotmob.js` (Plataforma, pedido explícito de esta tarea).

## SQL pendiente
Ninguno.

## Variables / cuentas
- `VITE_PRODE_ENABLED` (vacío = apagado). Documentada en `.env.example`. Ojo: `.gitignore` tiene `.env*`, así que `.env.example` se agregó con `git add -f`; conviene sumar `!.env.example` al `.gitignore`.
- Nada más: FotMob sigue por el proxy `/fotmob` de siempre.

## Cómo probarlo
1. `npm run dev`.
2. Escritorio (≥1024px): ver la barra, navegar las 5 secciones (la pastilla dorada sigue a la activa), contraer/expandir (y recargar: se recuerda), Tab desde el principio de la página (primero "Saltar al contenido", después la barra), ↑/↓ dentro de la barra, Ctrl+K → buscar "messi" → Esc. Entrar a un juego: el juego usa todo el alto y la barra queda al costado.
3. Mobile (375px en DevTools): todo igual que antes (TopBar + TabBar), sin barra lateral.
4. `/prode` y `/pronosticos/algo` → caen en `/competiciones`.
5. `/competiciones` y `/leagues/liga-argentina` en 375px y en escritorio. Para ver el estado de error, cortá la red en DevTools (o bloqueá `/fotmob`): tiene que aparecer "No pudimos traer los datos" con Reintentar, sin errores rojos de la app en consola. `/leagues/no-existe` → "No encontramos esa competición".

## Pendiente / notas
- En el sandbox FotMob está bloqueado (403), así que la página de liga se probó con datos simulados (Playwright interceptando `/fotmob`). Falta mirarla con datos reales, sobre todo la vista de llaves.
- No se pudo probar con sesión iniciada (sin usuario de prueba): el bloque de cuenta/billetera de la barra lee el mismo `shellState` que la TopBar mobile.
- `AppNavBar.vue` quedó con ~900 líneas de template que ya no se ven; en otro PR se puede pasar su lógica (realtime de notificaciones) a `shell-state.js` y borrarla.
