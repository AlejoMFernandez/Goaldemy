# Auditoría de performance FULVO — diciembre 2026

Base: `origin/main` @ `0daa0c2` (merge PR #4 `feat/v5-lanzamiento`), worktree aparte, sólo lectura. Build con `vite build` (Vite 7.1, config real + un plugin temporal de medición que se borró al final). Los tamaños "crudo/gzip" son los que imprime Vite. Los tamaños por módulo son `renderedLength` de Rollup (código **antes** de minificar), útiles para comparar entre sí, no como bytes finales.

---

## a. `npm run build`: chunks

**Ruta crítica del primer arranque** (lo que baja sí o sí antes de pintar algo útil):

| Recurso | Crudo | Gzip | Cómo entra |
|---|---:|---:|---|
| `index-BCSatkTC.js` (entrada) | 637,52 kB | 195,40 kB | `<script type=module>` |
| `vendor-*.js` (vue + vue-router) | 131,86 kB | 51,42 kB | `modulepreload` |
| `supabase-*.js` | 130,97 kB | 35,87 kB | `modulepreload` |
| `index-MfMV9Z8m.css` | **437,96 kB** | 64,99 kB | `<link rel=stylesheet>` (bloquea render) |
| **Subtotal** | **1.338 kB** | **347,7 kB** | |
| `dataGAMES-*.js` | 541,58 kB | 63,03 kB | `import()` disparado en `main.js:42` al arrancar (ver b) |
| **Total arranque real** | **~1.880 kB** | **~411 kB** | + fuentes woff2 según se usen |

Totales del build: 118 chunks JS = 2.575,7 kB crudo / 755,6 kB gzip; 56 CSS = 683,9 kB / 133,3 kB gzip. Vite avisa "Some chunks are larger than 500 kB" (index y dataGAMES).

Además, el service worker (Workbox) **precachea 213 entradas = 3.754,9 KiB** (`globPatterns: ['**/*.{js,css,html,woff2}', ...]` en `vite.config.js:36`): en la primera visita web, apenas se registra el SW, baja en segundo plano TODOS los chunks de todas las rutas (admin incluido) + todas las fuentes, compitiendo por red con la primera pantalla.

### Módulos más pesados dentro de `index-BCSatkTC.js`

186 módulos, 1.321.609 B renderizados (pre-minify). Por carpeta: `src/components` 795 kB (60 %), `src/services` 338 kB (26 %), `src/pages` (sólo Landing) 60 kB, `src/data` 51 kB, `@capacitor/core` 24 kB. Hay **51 componentes .vue** en el chunk de entrada (852 kB renderizados = 64 % del chunk).

| # | Módulo | Renderizado (B, pre-minify) | Original (B) | % del chunk |
|---:|---|---:|---:|---:|
| 1 | `src/components/AppNavBar.vue` | 93.790 | 62.917 | 7.1% |
| 2 | `src/components/rewards/AchievementTile.vue` | 90.394 | 20.880 | 6.8% |
| 3 | `src/components/FriendsDock.vue` | 83.156 | 51.299 | 6.3% |
| 4 | `src/pages/Landing.vue` | 60.145 | 47.262 | 4.6% |
| 5 | `src/components/rewards/CosmeticIcon.vue` | 58.128 | 22.492 | 4.4% |
| 6 | `src/components/rewards/LevelUpOverlay.vue` | 44.608 | 50.715 | 3.4% |
| 7 | `src/data/player-fame.json` | 32.660 | 37.333 | 2.5% |
| 8 | `src/services/game-art.js` | 29.990 | 30.013 | 2.3% |
| 9 | `src/components/shell/DesktopSidebar.vue` | 28.659 | 28.182 | 2.2% |
| 10 | `src/services/cosmetics.js` | 28.175 | 29.337 | 2.1% |
| 11 | `src/services/rank-forge.js` | 25.043 | 25.026 | 1.9% |
| 12 | `src/components/rewards/MonthlyPass.vue` | 24.671 | 25.443 | 1.9% |
| 13 | `src/services/games.js` | 24.394 | 24.629 | 1.8% |
| 14 | `src/components/shell/SettingsSheet.vue` | 23.956 | 20.164 | 1.8% |
| 15 | `node_modules/@capacitor/core/dist/index.js` | 23.876 | 24.267 | 1.8% |
| 16 | `src/components/rewards/AchievementUnlockOverlay.vue` | 23.743 | 26.839 | 1.8% |
| 17 | `src/router/router.js` | 19.486 | 17.177 | 1.5% |
| 18 | `src/App.vue` | 18.993 | 20.192 | 1.4% |
| 19 | `src/services/auth.js` | 18.842 | 20.077 | 1.4% |
| 20 | `src/data/rank-tiers.json` | 18.160 | 15.907 | 1.4% |
| 21 | `src/components/common/BannerScene.vue` | 17.953 | 11.047 | 1.4% |
| 22 | `src/components/rewards/ChallengesModal.vue` | 17.498 | 11.278 | 1.3% |
| 23 | `src/services/sounds.js` | 17.436 | 17.925 | 1.3% |
| 24 | `src/components/home/MatchSummaryModal.vue` | 16.624 | 8.247 | 1.3% |
| 25 | `src/components/rewards/PrizeCard.vue` | 16.119 | 16.795 | 1.2% |
Notas sobre el top 25:
- `AchievementTile.vue` (116 nodos SVG) y `CosmeticIcon.vue` (95 nodos SVG) pesan 4× su fuente porque el template compilado inlinea todo el SVG. Entran porque `AchievementUnlockOverlay` (estático en `App.vue:8`) y `LevelUpOverlay`/`PassPrize`/`ProfileHoverCard` los importan estáticos.
- Las escenas de recompensa están todas en el chunk inicial aunque se ven pocas veces: `LevelUpOverlay` (44,6 kB) + `rank-forge.js` (25 kB) + `rank-tiers.json` (18 kB) + `AchievementUnlockOverlay` (23,7 kB) + `CosmeticUnlockOverlay`/`CosmeticUnlockGroup`/`RarityReveal`/`PrizeCard` (~47 kB) → **~160 kB renderizados** sólo de overlays, importados estáticos en `src/App.vue:8-12`.
- `MonthlyPass.vue` (24,7 kB) + todo `components/pass/*` entran al chunk inicial aunque `Landing.vue:35` lo pide con `defineAsyncComponent`: lo anula `ChallengesModal.vue:8` (`import MonthlyPass from './MonthlyPass.vue'`), que a su vez es estático en `FriendsDock.vue:45`, que es estático en `App.vue:4`.
- `player-fame.json` (32,7 kB) entra por `import fameData from '../data/player-fame.json'` en `src/services/players.js:38`; `players.js` es estático desde `main.js:36` y `router.js:6`. Sólo lo usan los juegos.
- `DesktopSidebar.vue` (28,7 kB) + `DesktopSearch.vue` se bajan también en celular (estáticos en `App.vue:16`, se renderizan con `v-if="showDesktopNav"`).
- `AppNavBar.vue` (93,8 kB): según el comentario de `App.vue` "ya no se ve (ni en mobile ni en escritorio), pero sigue montada" para alimentar `shellState`. Es el módulo más pesado del bundle y su template completo (buscador, menús, notificaciones) se baja y monta sin mostrarse.
- Vite reporta 15 módulos con `import()` que **no separan chunk** porque también se importan estáticos en otro lado: `stores/notifications.js`, `services/xp.js`, `supabase.js`, `shop.js`, `referral.js`, `push.js`, `premium.js`, `powerups.js`, `players.js`, `games.js`, `game-modes.js`, `game-art.js`, `cosmetics.js`, `auth.js`, `achievements.js` y `MonthlyPass.vue`. Ej.: `App.vue:60` hace `import('./services/game-art')` pero `game-art.js` (30 kB) ya viaja en el chunk inicial vía `GamePoster.vue:14`.
- Otros chunks grandes que no son de ruta: `index-DSJ6kOup.js` 47,6 kB (`@capgo/capacitor-social-login` oauth2/google/twitter), `esm-*.js` 23 kB (`@capacitor-community/admob`), `web-*.js` 16,6 kB (social-login web), `achievement-triggers-*.js` 22,2 kB (`game-modes.js` + reglas de logros; lo importa `Bienvenida` estático).

### Tabla completa de chunks JS (crudo / gzip, kB)

| Archivo | Crudo (kB) | Gzip (kB) |
|---|---:|---:|
| index-BCSatkTC.js | 637.52 | 195.40 |
| dataGAMES-Cme8iUlg.js | 541.58 | 63.03 |
| vendor-BPPl0i4H.js | 131.86 | 51.42 |
| supabase-C6ZWHlr3.js | 130.97 | 35.87 |
| AdminPanel-C8JAjF4X.js | 78.44 | 22.27 |
| index-DSJ6kOup.js | 47.60 | 12.47 |
| GameSummaryPopup-CSbaE_xg.js | 46.06 | 17.45 |
| TeamPage-D51Xqj6-.js | 44.26 | 10.85 |
| Tienda-Cqnak4tc.js | 38.55 | 13.36 |
| CompetitionPage-DmY2byO0.js | 37.39 | 10.04 |
| ProfileEdit-CIM8Bbxw.js | 30.09 | 9.15 |
| RewardCenter-BCCdQWi1.js | 29.40 | 11.17 |
| DirectChat-cCTIKu0L.js | 27.31 | 9.13 |
| Profile-XMnCf1Gm.js | 27.27 | 9.38 |
| esm-D8x23LsA.js | 22.95 | 6.90 |
| achievement-triggers-CeqHIxHK.js | 22.16 | 7.15 |
| AuthPage-5BfnoS3l.js | 21.50 | 8.07 |
| Pricing-B6itvNs5.js | 20.94 | 8.00 |
| Connections-CuX7j2Rx.js | 19.32 | 7.72 |
| FootballWordle-B7kg835O.js | 17.52 | 6.08 |
| Social-Cq1RKORc.js | 17.49 | 6.41 |
| web-C1u-hn0X.js | 16.62 | 5.03 |
| OnceIdeal-uYuj78nj.js | 16.45 | 6.25 |
| Liga-mK2eMoQx.js | 15.16 | 5.75 |
| HigherOrLower-CHr8-fzf.js | 14.97 | 5.45 |
| FootballGrid-BDenCfGa.js | 13.79 | 5.38 |
| Career-Cp3xgETW.js | 13.49 | 4.11 |
| Coleccion-DE9Z33g-.js | 12.85 | 5.15 |
| career-BJZGYqB9.js | 12.78 | 5.17 |
| GuessPlayer-CSEnwwta.js | 12.57 | 4.77 |
| StatChallenge-JT8uz0SZ.js | 12.43 | 4.68 |
| Colecciones-BYLbMP5I.js | 12.42 | 4.54 |
| ShirtNumber-qrqxv5P8.js | 12.16 | 4.69 |
| WhoIs-pQoTuYRA.js | 12.10 | 4.79 |
| countries-B3A7Q35o.js | 11.81 | 5.88 |
| Camino-9JF1o8ft.js | 11.74 | 4.55 |
| PlayerPosition-DINBcT6t.js | 11.55 | 4.45 |
| Logros-CM2JARNJ.js | 11.41 | 4.37 |
| NationalityGame-Sz1kUEnF.js | 11.29 | 4.34 |
| Teams-CqAfzBs4.js | 11.14 | 3.96 |
| CompetitionsHub-D8eR48hE.js | 10.90 | 4.14 |
| PowerupBar-Dl2grYsI.js | 10.82 | 4.48 |
| Leaderboards-C474Ndlf.js | 10.66 | 4.40 |
| TermsContent-DjRDCPcZ.js | 10.62 | 4.19 |
| PrivacyContent-LOHAUTwq.js | 10.47 | 3.89 |
| ValueOrder-BYVCtMU0.js | 10.31 | 4.07 |
| AgeOrder-ViAakou1.js | 10.31 | 4.07 |
| HeightOrder-CbySZDqA.js | 10.29 | 4.05 |
| Bienvenida-Cm9iim99.js | 10.26 | 4.38 |
| web-Dt088nQk.js | 10.19 | 2.11 |
| esm-CQGixeIL.js | 10.11 | 3.82 |
| collections-CwioxQ-U.js | 10.00 | 2.93 |
| FeaturedAchievementsModal-Bjao3sk7.js | 9.92 | 4.25 |
| Notifications-Bt33fPN7.js | 9.55 | 3.93 |
| OrderLadder-NQ6ZURUV.js | 9.24 | 3.76 |
| DivisionCrest-CGZ1J8i_.js | 8.85 | 3.57 |
| Evento-DXtaccLW.js | 8.81 | 3.59 |
| PlanCard-CI_187V-.js | 8.69 | 3.10 |
| Racha-N66ORE_X.js | 8.20 | 3.69 |
| LevelProgressionModal-CCQM23uo.js | 7.97 | 3.55 |
| AboutMe-Dv4Gwqx_.js | 7.67 | 2.45 |
| AccountDelete-D_M_2E9r.js | 7.23 | 3.27 |
| AboutFulvo-CHKfgdHR.js | 6.39 | 2.22 |
| DeleteAccountInfo-C8oV2S4U.js | 6.24 | 2.68 |
| PlayPoints-iwJ-AZuc.js | 6.06 | 2.43 |
| workbox-window.prod.es5-BBnX5xw4.js | 5.75 | 2.36 |
| BuyBalonesSheet-CobMUhEa.js | 5.70 | 2.68 |
| iap-CEhJvscQ.js | 5.31 | 2.16 |
| ScoreBug-DxXzfx5-.js | 5.16 | 2.19 |
| DirectMessages-D0ud7w8t.js | 5.01 | 2.31 |
| SearchSelect-LCkgBU9r.js | 4.49 | 1.80 |
| AboutObjective-DfNpL5Jp.js | 4.46 | 1.52 |
| PlayerSearch-CPs4v-xg.js | 4.07 | 2.12 |
| achievement-progress-BByj1xx8.js | 3.81 | 1.39 |
| game-common-zqmSk8mv.js | 3.41 | 1.52 |
| HomeCompeticion-Xx2hjina.js | 3.37 | 1.55 |
| LeaderboardTable-BQHiAEO3.js | 3.22 | 1.54 |
| BlockedUsers-CqFvZQov.js | 3.12 | 1.56 |
| ForgotPassword-Cl-BYtyA.js | 3.05 | 1.51 |
| VerifyEmail-Cpm6FgEI.js | 2.92 | 1.47 |
| PushPrimer-Cut5Yeg1.js | 2.92 | 1.53 |
| social-hub-DbmoBejT.js | 2.89 | 1.34 |
| guest-play-DAoqh9o5.js | 2.73 | 1.27 |
| web-DvBZ1c5T.js | 2.67 | 0.83 |
| PiecePreview-DjIvMAMj.js | 2.64 | 1.25 |
| ResetPassword-C_GQI6iB.js | 2.58 | 1.30 |
| weekly-event-BBP9QIdH.js | 2.05 | 1.09 |
| streak-calendar-Ho6h-jRw.js | 1.99 | 0.90 |
| KickoffOverlay-BjgAf9KR.js | 1.97 | 1.03 |
| fotmob-players-CGFkCFuw.js | 1.91 | 0.98 |
| chat-cards-3Sva4aAa.js | 1.78 | 0.96 |
| PassCosmetic-Btv2CfRE.js | 1.73 | 0.80 |
| NotFound-D-TDDcn6.js | 1.45 | 0.88 |
| checkout-CXxT0gx8.js | 1.31 | 0.59 |
| quick-play-p_h7BTUC.js | 1.11 | 0.71 |
| collections-BR3RqDX3.js | 1.03 | 0.65 |
| web-DqBJWzhn.js | 1.01 | 0.51 |
| apple-token-CQtMtWOk.js | 0.98 | 0.58 |
| account-CsLfpck3.js | 0.93 | 0.58 |
| web-CZy8_03_.js | 0.90 | 0.43 |
| social-achievements-fGPdR6Tv.js | 0.80 | 0.42 |
| virtual_pwa-register-BS8QUfw7.js | 0.76 | 0.46 |
| piece-style-Beu7rggN.js | 0.70 | 0.45 |
| AppLoader-Csv_08QE.js | 0.69 | 0.37 |
| esm-BSD0Az3z.js | 0.68 | 0.43 |
| fanbase-DP2IW0e1.js | 0.67 | 0.37 |
| TermsOfService-Dl0-q59N.js | 0.62 | 0.41 |
| PrivacyPolicy-DIDSCvv6.js | 0.62 | 0.41 |
| CosmeticTitle-BBq5zdKb.js | 0.54 | 0.38 |
| AppButton-BR4cGTjH.js | 0.53 | 0.38 |
| scoring-OAd_xSRf.js | 0.51 | 0.28 |
| esm-BVEopXJ0.js | 0.49 | 0.29 |
| esm-CnE-6J9d.js | 0.46 | 0.28 |
| season-QROuazZC.js | 0.42 | 0.29 |
| esm-BKh85nDO.js | 0.38 | 0.28 |
| AppH1-OiqbUaKz.js | 0.35 | 0.28 |
| web-b5JkoQFz.js | 0.18 | 0.16 |
| esm-Da8T3K62.js | 0.17 | 0.15 |

### Tabla completa de chunks CSS (crudo / gzip, kB)

| Archivo | Crudo (kB) | Gzip (kB) |
|---|---:|---:|
| index-MfMV9Z8m.css | 437.96 | 64.99 |
| GameSummaryPopup-DrX483Ba.css | 28.79 | 5.92 |
| RewardCenter-CmEvZ21n.css | 20.66 | 4.57 |
| Tienda-Cb220K7r.css | 17.49 | 3.85 |
| DirectChat-Dx68g7vl.css | 13.82 | 3.08 |
| Liga-_bakLoGB.css | 13.19 | 3.07 |
| Bienvenida-C84G0grT.css | 10.24 | 2.57 |
| OrderLadder-CNDjlbNc.css | 9.31 | 2.39 |
| LevelProgressionModal-hnRSS12q.css | 8.80 | 2.41 |
| Social-C23lV0_I.css | 7.34 | 1.87 |
| Evento-BqEjR0m7.css | 6.25 | 1.67 |
| AuthPage-DJI5Ziqb.css | 5.90 | 1.64 |
| PlayPoints-DvrUS-mu.css | 5.71 | 1.62 |
| Racha-Bn6WrgiI.css | 5.49 | 1.61 |
| CompetitionPage-CiwuEbdh.css | 5.23 | 1.52 |
| Camino-D15PYKnk.css | 4.99 | 1.54 |
| PowerupBar-rpwJqr4h.css | 4.58 | 1.43 |
| Coleccion-C0gacWzd.css | 4.53 | 1.39 |
| PushPrimer-BYDPElWv.css | 4.42 | 1.35 |
| FootballWordle-CX37D5mh.css | 4.26 | 1.32 |
| HigherOrLower-CVAO3Vsa.css | 4.22 | 1.35 |
| Leaderboards-BD6Mp3nT.css | 4.04 | 1.28 |
| BuyBalonesSheet-pnhmUe3k.css | 4.04 | 1.37 |
| ProfileEdit-BpTG9MiJ.css | 3.67 | 1.19 |
| StatChallenge-8Ap1ioba.css | 3.52 | 1.23 |
| WhoIs-DJWlGaJa.css | 3.46 | 1.22 |
| FootballGrid-DzQO98fT.css | 3.40 | 1.19 |
| Pricing-9DIo4t4y.css | 3.29 | 1.05 |
| Notifications-Wgoy3B1D.css | 3.25 | 1.05 |
| KickoffOverlay-BbC15lVk.css | 2.87 | 0.96 |
| OnceIdeal-DETP5UVH.css | 2.86 | 1.04 |
| Profile-NcQygbUE.css | 2.77 | 0.95 |
| AccountDelete-Bqw1O3OQ.css | 2.63 | 0.85 |
| LeaderboardTable-e2t7rmng.css | 2.56 | 0.91 |
| Colecciones-CjIkZvFb.css | 2.45 | 0.89 |
| CompetitionsHub-DCXeyzfH.css | 2.43 | 0.83 |
| HomeCompeticion-BtqdzAP_.css | 1.88 | 0.74 |
| BlockedUsers-B5mExEOO.css | 1.31 | 0.55 |
| Logros-CpcDLEOO.css | 1.18 | 0.46 |
| Connections-D9FO-BgJ.css | 1.17 | 0.40 |
| DirectMessages-BN-Wsrgx.css | 0.90 | 0.44 |
| PiecePreview-BsjU7xaI.css | 0.87 | 0.36 |
| ValueOrder-BfmOrYJZ.css | 0.73 | 0.31 |
| NationalityGame-BMjkYZmY.css | 0.73 | 0.25 |
| HeightOrder-B2i5LEV-.css | 0.73 | 0.31 |
| AgeOrder-DhNQDyB8.css | 0.73 | 0.31 |
| TermsContent-BVJNY7tZ.css | 0.58 | 0.35 |
| PrivacyContent-cE_vEqWp.css | 0.58 | 0.34 |
| FeaturedAchievementsModal-Cyt9Lk5h.css | 0.51 | 0.31 |
| PlayerSearch-gj5YAwZj.css | 0.34 | 0.20 |
| ShirtNumber-CMMnanKt.css | 0.26 | 0.15 |
| PlayerPosition-DSObGZi2.css | 0.26 | 0.15 |
| GuessPlayer-DJejDhaM.css | 0.26 | 0.15 |
| TeamPage-C_2e4NHG.css | 0.14 | 0.11 |
| DivisionCrest-B4Hn6W9E.css | 0.14 | 0.13 |
| CosmeticTitle-Buyp4LzD.css | 0.14 | 0.14 |
---

## b. Por qué dataGAMES entra en la carga de `/bienvenida`

`dataGAMES.json` está bien separado (no hay ningún import estático: chunk propio `dataGAMES-Cme8iUlg.js`, `isDynamicEntry: true` en el manifest, **no** figura en los `modulepreload` de `dist/index.html`, que sólo precarga `supabase-*.js` y `vendor-*.js`). El problema no es el bundling sino **quién dispara y quién espera** el `import()`:

Cadena exacta:
1. `src/main.js:36` importa estático `ensurePlayersLoaded` de `services/players.js` y en **`src/main.js:42` lo llama apenas arranca** (antes de `createApp`). Comentario del código: "precarga… en paralelo al primer render".
2. `src/services/players.js:119-131`: `ensurePlayersLoaded()` hace `import('../dataGAMES.json')` (en el build: `H(()=>import("./dataGAMES-Cme8iUlg.js"),[])` dentro de `index-BCSatkTC.js`). Así que el chunk de 541,6 kB / 63 kB gz empieza a bajar en el segundo 0 para **cualquier** ruta, invitado o no.
3. Primera visita de un invitado a `/`: `router.js:189-192` (`shouldShowWelcome` de `services/onboarding.js:20-28`) redirige a `/bienvenida`.
4. `router.js:199-203`: `router.beforeResolve` hace `await ensurePlayersLoaded()` para toda ruta que **no** matchee `ROUTES_WITHOUT_PLAYERS = /^\/($|about\/|privacidad|terminos|pricing|verify-email|forgot-password|reset-password|notifications|messages|competiciones|leagues)/`. **`/bienvenida` no está en la lista**, así que la navegación a la Bienvenida queda bloqueada hasta que dataGAMES termina de bajar **y** de parsearse/evaluarse (un módulo JS de ~1 MB de JSON).
5. `Bienvenida.vue` no usa jugadores: sus imports (`Bienvenida.vue:9-25`) son tiers, game-modes, games, game-art, cosmetics, GamePoster, CosmeticIcon, AvatarFrame, BannerScene. Ninguno lee `getAllPlayers()`.
6. Mientras tanto `App.vue` tiene `RouterView v-if="!authBooting"` y el splash tapa todo; cuando auth resuelve, el splash se va pero la ruta no se confirma hasta que `beforeResolve` termina → en red lenta el usuario ve el fondo vacío entre el splash y la Bienvenida.

Lo mismo pasa con la **primera visita a otras pestañas** que no están en la lista blanca: `/tienda`, `/social`, `/rewards`, `/coleccion`, `/colecciones`, `/camino`, `/logros`, `/racha`, `/liga`, `/evento`, `/profile` esperan a dataGAMES aunque la mayoría no lo use.

Extra: `App.vue:233` llama `initializePlayers()` → `fotmob-players.js:64`. Hoy es casi un no-op (`LEAGUES.filter(l => l.playersPool)` vacío → `Promise.allSettled([])`), pero como nunca guarda caché cuando no hay ligas, corre en cada arranque.

---

## c. Por qué todo el CSS inicial es un solo archivo de ~438 kB

Medido en este build: `index-MfMV9Z8m.css` = **437,96 kB** (64,99 kB gzip). `build.cssCodeSplit` **no** está seteado (default `true`) y el code-splitting de CSS **sí funciona**: hay 55 CSS de rutas/componentes lazy aparte (245,7 kB en total, p. ej. `GameSummaryPopup-*.css` 28,8 kB, `RewardCenter-*.css` 20,7 kB, `Tienda-*.css` 17,5 kB). Lo que queda en `index.css` es todo lo alcanzable estáticamente desde `main.js` (63 módulos CSS, suma minificada 436,6 kB ≈ el archivo):

| Origen | kB (minificado) | % de index.css |
|---|---:|---:|
| **`src/style.css` procesado por Tailwind** (`@import "tailwindcss"` en `style.css:4`) | **281,6** | **64 %** |
| ├ `@layer utilities` (utilidades Tailwind generadas, ~1.890 clases) | **221,0** | **50 %** |
| ├ reglas propias de `style.css` fuera de `@layer` (315 reglas: `.card`, `.aurora-root`, vestuario `.bs-*`, `.frm-*`, `.ttl-*`, skeletons, juegos…) | 38,6 | 9 % |
| ├ `@layer theme` (tokens) | 7,3 | 2 % |
| ├ `@property` (71) | 4,5 | 1 % |
| ├ `@keyframes` de style.css (44) | 4,2 | 1 % |
| ├ `@layer base` (preflight) | 3,6 | 1 % |
| ├ `@media` sueltos + `@layer properties` + `@layer components` | 4,5 | 1 % |
| **`<style>` de componentes importados estáticos** | **151,0** | **34 %** |
| ├ overlays de recompensa (LevelUpOverlay 24,6 · AchievementUnlockOverlay 9,6 · CosmeticUnlockGroup 8,1 · PrizeCard 7,0 · RarityReveal 5,5 · CosmeticUnlockOverlay 1,8 · ClaimNotificationStack 1,4 · ProWelcome 0,4) | 58,3 | 13 % |
| ├ pase mensual arrastrado por `ChallengesModal → MonthlyPass` (PassSeasonHeader 5,1 · PassStub 4,9 · MonthlyPass 4,7 · PassFinalWhistle 4,5 · PassTicket 4,0 · MissionRow 3,0 · PassPrize 1,8 · ChallengesModal 0,5) | 28,6 | 7 % |
| ├ shell (SettingsSheet 6,1 · AppSplash 4,4 · TabBar 3,8 · ReportSheet 2,9 · AppNavBar 2,5 · App.vue 2,4 · PushSettings 1,5 · BrandedBackground 0,9 · FriendsDock 0,9 · TopBar 0,8 · otros) | 27,4 | 6 % |
| ├ home (GamePoster **13,0** · Landing 5,3 · HomeDay 2,8 · HomeTiles 1,6 · QuickPlayHero 1,2 · MatchTicker 0,3 · MatchSummaryModal 0,2) | 24,4 | 6 % |
| ├ sólo escritorio (DesktopSidebar 11,0 · DesktopSearch 1,4) | 12,4 | 3 % |
| **`@fontsource` (22 `@font-face`, sólo declaraciones)** | 4,0 | 1 % |

Por qué las utilidades pesan 221 kB:
- Tailwind 4 genera **una sola hoja global**: escanea todo el proyecto y vuelca en `index.css` las utilidades de **todas** las páginas, incluidas las lazy (admin, TeamPage, juegos, About…). El code-splitting de CSS por ruta sólo separa los `<style>` de SFC, nunca las utilidades.
- La detección automática de fuentes no está acotada (no hay `@source`/`source(...)` en `style.css:4`) y **también escanea `docs/`**: 165 clases de utilidades sólo aparecen en `docs/` (planes `docs/superpowers/plans/*.md`, moodboards `docs/moodboards/*.html`), ~25-29 kB de CSS que no usa la app.
- Muchas variantes de opacidad/arbitrarias (`bg-emerald-500/[0.03]`, `drop-shadow-[...]`), y `backdrop-blur-*` genera reglas largas (~575 B c/u por todas las variables `--tw-backdrop-*`).

Por qué componentes "lazy" terminan en `index.css`: no hay ninguno realmente lazy ahí; los que parecen lazy los vuelve estáticos otro import:
- `MonthlyPass.vue` (`defineAsyncComponent` en `Landing.vue:35`) ← estático en `ChallengesModal.vue:8` ← `FriendsDock.vue:45` ← `App.vue:4`.
- `GamePoster.vue` (13 kB de CSS, el más pesado después de LevelUp) ← estático en `Landing.vue:24`.
- Todos los overlays ← estáticos en `App.vue:8-12`.
- `DesktopSidebar`/`SettingsSheet` ← estáticos en `App.vue:15-16`.

---

## d. Rutas (`src/router/router.js`)

Todas las páginas son `() => import()` salvo **Landing** (`router.js:15`, estático a propósito). Columna "espera dataGAMES" = no matchea `ROUTES_WITHOUT_PLAYERS` (`router.js:199`).

| Ruta | Componente | Carga | Espera dataGAMES |
|---|---|---|---|
| `/` | Landing | **estático** | no |
| `/competiciones` | CompetitionsHub | lazy | no |
| `/leagues` | → redirect `/competiciones` | — | — |
| `/leagues/:slug` | CompetitionPage | lazy | no |
| `/team/:teamId` | TeamPage | lazy | **sí** |
| `/bienvenida` | Bienvenida | lazy | **sí** |
| `/login`, `/register` | AuthPage | lazy | **sí** |
| `/verify-email` | VerifyEmail | lazy | no |
| `/forgot-password` | ForgotPassword | lazy | no |
| `/reset-password` | ResetPassword | lazy | no |
| `/profile`, `/u/:id` | Profile | lazy | **sí** |
| `/profile-edit` | ProfileEdit | lazy | **sí** |
| `/teams` | Teams | lazy | **sí** |
| `/games/guess-player` | GuessPlayer | lazy | **sí** |
| `/games/nationality` | NationalityGame | lazy | **sí** |
| `/games/player-position` | PlayerPosition | lazy | **sí** |
| `/games/who-is` | WhoIs | lazy | **sí** |
| `/games/value-order` | ValueOrder | lazy | **sí** |
| `/games/age-order` | AgeOrder | lazy | **sí** |
| `/games/height-order` | HeightOrder | lazy | **sí** |
| `/games/shirt-number` | ShirtNumber | lazy | **sí** |
| `/games/once-ideal` | OnceIdeal | lazy | **sí** |
| `/games/football-wordle` | FootballWordle | lazy | **sí** |
| `/games/higher-or-lower` | HigherOrLower | lazy | **sí** |
| `/games/connections` | Connections | lazy | **sí** |
| `/games/football-grid` | FootballGrid | lazy | **sí** |
| `/games/stat-challenge` | StatChallenge | lazy | **sí** |
| `/leaderboards` | Leaderboards | lazy | **sí** |
| `/liga` | Liga | lazy | **sí** |
| `/evento` | Evento | lazy | **sí** |
| `/notifications` | Notifications | lazy | no |
| `/messages` | DirectMessages | lazy | no |
| `/messages/:peerId` | DirectChat | lazy | no |
| `/admin` | AdminPanel | lazy | **sí** |
| `/about/me` | AboutMe | lazy | no |
| `/about/fulvo` | AboutFulvo | lazy | no |
| `/about/objetivo` | AboutObjective | lazy | no |
| `/privacidad` | PrivacyPolicy | lazy | no |
| `/terminos` | TermsOfService | lazy | no |
| `/borrar-cuenta` | DeleteAccountInfo | lazy | **sí** |
| `/cuenta/borrar` | AccountDelete | lazy | **sí** |
| `/cuenta/bloqueados` | BlockedUsers | lazy | **sí** |
| `/play/points` | PlayPoints | lazy | **sí** |
| `/play/free` | → redirect `/play/points` | — | — |
| `/racha` | Racha | lazy | **sí** |
| `/logros` | Logros | lazy | **sí** |
| `/rewards` | RewardCenter | lazy | **sí** |
| `/tienda` | Tienda | lazy | **sí** |
| `/pricing` | Pricing | lazy | no |
| `/carrera` | Career | lazy | **sí** |
| `/social` | Social | lazy | **sí** |
| `/coleccion` | Coleccion | lazy | **sí** |
| `/colecciones` | Colecciones | lazy | **sí** |
| `/camino` | Camino | lazy | **sí** |
| `/prode/*`, `/pronosticos/*` | → redirect `/competiciones` (si `PRODE_ENABLED` es false) | — | — |
| `/:pathMatch(.*)*` | NotFound | lazy | **sí** |

Las 4 pestañas de la tab bar que no son la home (`/tienda`, `/coleccion`, `/rewards`, `/social`) esperan dataGAMES en la primera navegación.

---

## e. Escenas: assets y si esperan a que carguen

**Hallazgo transversal:** en todo `src/` no hay **ningún** `img.decode()`, `document.fonts.ready`, `document.fonts.load()`, `new Image()`, `onload` ni `@load` (búsqueda exhaustiva). Ninguna escena espera imágenes ni fuentes: todas arrancan con `setTimeout`/`requestAnimationFrame`/CSS `animation-delay` fijos. Tampoco hay `<link rel="preload">` de fuentes en `index.html` (sólo los 2 `modulepreload`).

**Sonidos — hallazgo importante:** `src/services/sounds.js:1-49` declara 43 mp3 en `/sounds/*.mp3`, pero **`public/sounds/` no existe** (ni en el repo ni en el checkout local; 0 mp3 versionados). En producción, `vercel.json` reescribe `/(.*)` → `/` (SPA), así que cada `fetch('/sounds/x.mp3')` devuelve **`index.html` con 200**; `_loadFile` (`sounds.js:79-104`) hace `arrayBuffer()` + `decodeAudioData()`, falla, marca el nombre como `_missing` y recién ahí `play()` (`sounds.js:373-385`) cae al sintetizado `_oscillatorFallback`. Consecuencia: **la primera vez que suena cada sonido en la sesión llega tarde un round-trip de red + intento de decode** (y baja ~3-4 kB de HTML por sonido). Sólo `LevelUpOverlay.vue:138` precarga (`soundManager.preload(FORGE_SOUNDS)`), y sólo para los 5 de la forja. El SW no intercepta estas requests (no son navegación ni imagen). Nombres usados que ni siquiera están en `SOUND_FILES` (`blip`, `medalStamp`, `riser`, `riserLong`) van directo al sintetizado sin fetch.

Fuentes: `@fontsource` con `font-display: swap`; los `woff2` se piden recién cuando un texto visible los necesita. `--font-shout`/`--font-bug` = Barlow Condensed (800 itálica para gritos: latin 23,8 kB + latin-ext 15,2 kB), `--font-display` = Space Grotesk, splash = Montserrat 800. `--font-anton` (`style.css:14`) se usa en `.bs-hd` pero **Anton no se carga en ningún lado** → siempre cae a Impact/Arial Narrow.

| Escena | Archivos | Imágenes | Tipografías | Sonidos | ¿Espera carga? |
|---|---|---|---|---|---|
| **Splash** | `components/common/AppSplash.vue` (estático en `App.vue:6`, se muestra con `<Transition name="splash-fade">`, `App.vue:310-312`); tiempos en `App.vue:229-231` (0,9 s / 1,2 s mínimo, "Preparando la cancha" a los 2,6 s) | `/iconclaro.png` (15,5 kB) como `<img>` **y** como `mask: url(/iconclaro.png)` del barrido (`AppSplash.vue:84`) | Montserrat 800 (`AppSplash.vue:92`), Inter 600 en el texto lento | ninguno | **No.** Ni el PNG ni Montserrat se esperan: la animación de letras arranca por `animation-delay` a 1,3 s×t. En arranque en frío la fuente suele no estar → las letras pueden salir en Inter/sans y hacer swap en medio del `sp-letter`. El escudo puede aparecer vacío si el PNG llega después de `sp-crest-in` (0,85 s×t). Además 4 capas `.sp-light` a pantalla completa con `filter: blur(3px)` + `mix-blend-mode: screen` + animación infinita de `filter` (`sp-light-hum`). |
| **Entrada a juego (previa)** | `components/game/GamePreviewModal.vue` (estático en cada `pages/games/*.vue`) | arte SVG inline de `game-art.js`; `<video preload="metadata">` sólo si se abre "Cómo se juega" (`:361`) | `--font-bug`, `--font-shout` (`:378`, `:395`) | `click` (`:152`) | **No** para assets. Al abrir dispara 4 consultas (`getAvailablePowerups` con `await import('@/services/powerups')` `:191`, `getNextQuickPlay` con import dinámico `:206`, `fetchDailyWinStreak` `:215`, `captureLevelSnapshot` `:219`) y anima el XP con rAF sin esperarlas (los valores "saltan" cuando llegan). |
| **Transición de ruta al juego (cortina)** | `App.vue:173-200` (`pickTransition`) + CSS `App.vue:330-354` | arte SVG del póster vía `gameArtModule` (import dinámico `App.vue:60`; si no cargó, cortina lisa dorada) | — | ninguno | **No.** La cortina (`route-curtain`, 450 ms, anima `clip-path`) arranca en `beforeEach`; el componente del juego es lazy y además el `beforeResolve` espera dataGAMES → si el chunk o dataGAMES tardan más de 450 ms, la cortina termina y queda la pantalla anterior/fondo hasta que resuelve. |
| **Countdown (pitazo inicial)** | `components/game/KickoffOverlay.vue` (vía `mixins/timedChallenge.js` y OnceIdeal/ShirtNumber/StatChallenge…) | ninguna (SVG inline) | `--font-shout` 800 itálica (`:103`), `--font-bug` (`:123`) | `kickBeat` ×3, `whistle`, `swoosh` (`:21-40`) | **No.** Línea de tiempo fija con `setTimeout` (450/1050/1650/2250/2700/3150 ms). Los primeros `kickBeat`/`whistle` de la sesión salen tarde por el fetch fallido del mp3 (ver arriba). Anima `width` (`ko-grow`), `filter: blur` (`ko-slam`) y `letter-spacing` (`ko-go`). |
| **Resumen de partida** | `components/game/GameSummaryPopup.vue` (chunk propio 46 kB + CSS 28,8 kB, estático en cada juego) | `PrizePeek`/`PrizeCard` (`/games/*.svg` o `prize.image`), arte SVG | `--font-bug` (`:531`), `--font-shout` (`:556`) | `whistle`/`lose` (`playBig`), `stamp`, `starReveal` ×3, `hint` (`:226-282`) | **No.** `runSequence()` (`:215+`) arranca por timers; `loadStreak()` se dispara sin await. La barra de XP se anima **cambiando `width` por JS en cada frame** (`animateBar`, `xpBarWidth`, `:204-212`). Imports dinámicos de `premium` (`:131`) y `push` (`:306`), `await whenOverlaysIdle()` (`:363`) sólo para la cola de overlays. |
| **Subida de nivel** | `components/rewards/LevelUpOverlay.vue` (estático en `App.vue:9`) | `<img :src="newTier.image">` / `nextTier.image` = `/badges/*.svg` (~12 kB c/u) (`:369`, `:395`); `PrizeCard` con imágenes de cosméticos | `--font-bug`, `--font-shout`, `--font-sans` (`:487-555`) | `pum`/`pumSmall` (`playBig`), `goal`, chispas | **No.** `runLevel()` (`:196-234`) por timers; `loadDbCosmetics()` (`getCosmetics` RPC, `:70-72`, llamado en `:281`) corre en paralelo y puede cambiar las cartas después de empezar. Fondo `.lvo-bg` fijo a pantalla completa con `backdrop-filter: blur(10px) saturate(.6) brightness(.6)` sobre un gradiente casi opaco (.82→.97). |
| **Forja (ascenso de rango)** | `services/rank-forge.js` (estático vía LevelUpOverlay) + `data/rank-tiers.json` | SVG construido por JS (`sv.innerHTML`, `:245`) + `<canvas>` 2D para chispas (`:131-180`) | — | `forjaClang/Rumble/Clink/Fuse/Chime` (`playOrSynth`, precargados en `LevelUpOverlay.vue:138`), `pum` | **No** espera, pero es la única escena que precarga sonidos. Anima `feGaussianBlur stdDeviation` **por frame** (`fall()`, `:214-223`), y vía WAAPI `filter: blur()` sobre `#wrap` (`:228`, `:421`) y `filter: brightness/sepia/saturate/hue-rotate` sobre el SVG entero (`:315`, `:325`, `:367`, `:378`, `:391`, `:409`). |
| **Cofre** | `components/rewards/ChestOpenOverlay.vue` (lazy, desde `ChestShopCard.vue:18` en Tienda) + `ChestArt.vue` + `RarityReveal.vue` | `ChestArt` = SVG inline; la carta (`PrizeCard`) usa la imagen del cosmético ganado | `--font-shout`, `--font-bug`, `--font-display` (`:106-109`) | ninguno propio; `RarityReveal` toca `pumSmall`, `stamp`, sonido por rareza (`RarityReveal.vue:109-127`) | **Espera sólo el RPC** (`await props.request`, `:43-47`, `open_chest`). Tras la respuesta, `setTimeout` por rareza (600–1800 ms) y fase `card` a los 420 ms: la imagen del cosmético **no** se precarga/decodifica antes del reveal. |
| **Desbloqueos de cosméticos (agrupados)** | `components/rewards/CosmeticUnlockOverlay.vue` + `CosmeticUnlockGroup.vue` + `RarityReveal.vue` (todos estáticos en `App.vue:10`) | `PrizeCard` con `prize.image` (`PrizeCard.vue:124-128`) | `--font-bug`, `--font-shout` | `notify` al abrir (`:67`), `claim` al equipar (`:81`) + los de `RarityReveal` | **No.** `showBatch()` sólo espera a que terminen los chequeos pendientes (`pendingChecks`, hasta 6 s, `:48-52`); las imágenes no se esperan. Fondo `.cu-bg` `backdrop-filter: blur(8px)` (`:178`) a pantalla completa. |
| **Logros** | `components/rewards/AchievementUnlockOverlay.vue` (estático en `App.vue:8`) + `AchievementTile.vue` | SVG inline (116 nodos en AchievementTile); `icon_url` si viene | `--font-bug`, `--font-shout` (`:387`, `:428`) | `notify`, `blip`, `coin`, `pumSmall`/`riser`/`riserLong`/`medalStamp` (`playBig`), `swoosh`, `claim` (`:32-200`) | **No.** El % de desbloqueo (`getAchievementUnlockPercentages`, `:123`) llega después y la línea aparece cuando carga. `.ach-blur` = `backdrop-filter: blur(10px)` a pantalla completa con `transition: opacity .5s` (`:413`). Cada logro dispara además una query a `achievements` desde `achievements-realtime.js:26-30`. |
| **Cambio de pestaña / rutas** | `App.vue:280-293` (`<Transition :name="routeTransition" mode="out-in">`), CSS `App.vue:323-341`, `pickTransition` `App.vue:173-200` | — | — | ninguno | El router resuelve el chunk lazy **antes** de la transición (no hay skeleton de ruta); `out-in` agrega 120 ms de salida + 240 ms de entrada. En primera visita a `/tienda`, `/social`, `/rewards`, `/coleccion` además espera dataGAMES (sección b). `router.afterEach` fuerza `scrollTo` en rAF y otra vez a los 320 ms (`router.js:207-213`). |

---

## f. `@keyframes` que animan propiedades caras

En `src/` hay 291 `@keyframes`. **61 distintos** (66 definiciones; `eq-icon/eq-frame/eq-banner/eq-title` están duplicados en `CosmeticsCollection.vue` y `Coleccion.vue`) animan propiedades que no son `transform`/`opacity`: `box-shadow`, `filter`, `background-position`, `letter-spacing`, `clip-path`, `width`, `left`, `stroke-dashoffset`. **30 corren en bucle infinito.** 4 no se usan en ningún lado (`tracking-reveal`, `glow-pulse`, `level-morph`, `claim-pulse`, en `style.css`) y `avatar-receive` sólo se aplica desde JS. No aparecieron keyframes que animen `height`, `top`, `margin` ni `inset`.

Infinitos que corren en la **home del usuario logueado** (chunk inicial): `qp-pulse` (box-shadow, `QuickPlayHero.vue:119` en `.qp-btn`), `hd-near` (box-shadow, `HomeDay.vue:99`), `hv-pulse` (box-shadow, `Landing.vue:782` en `.hv-play`, home de invitado), `tk-glow` (`PassTicket.vue:132`), `hd-red` (`PassSeasonHeader.vue:125`), `mrow-pulse` (**filter**, `MissionRow.vue:113`), `gp-a-blur` (**filter: blur 0→7px**, `GamePoster.vue:159`, en `.gposter:is(:hover,.play)`), skeletons `sk`/`sk-shimmer`/`hub-shimmer` (background-position). En el splash: `sp-light-hum` (**filter blur+brightness** en 4 capas fijas de pantalla completa).

También hay animaciones caras hechas **por JS** (no aparecen como keyframes): `GameSummaryPopup.vue:204-212` cambia `width` de la barra de XP en cada rAF; `rank-forge.js:214-223` cambia `stdDeviation` de un `feGaussianBlur` en cada frame y anima `filter` vía WAAPI (`:228`, `:315`, `:325`, `:367`, `:378`, `:391`, `:409`, `:421`); `App.vue:343-352` anima `clip-path` a pantalla completa en la cortina de entrada a juego.

| Keyframe | Definido en | Propiedad(es) costosas | Dónde se usa (archivo:línea · selector) | ¿Infinita? |
|---|---|---|---|---|
| `medalShine` | `components/achievements/AchievementMedal.vue:58` | filter | `components/achievements/AchievementMedal.vue:62` `.medal-shine` | **sí** |
| `sp-light-hum` | `components/common/AppSplash.vue:69` | filter | `components/common/AppSplash.vue:58` `.sp-light` | **sí** |
| `gp-a-blur` | `components/game/GamePoster.vue:159` | filter | `components/game/GamePoster.vue:158` `.gposter:is(:hover,.play) .a-blur` | **sí** |
| `pv-pulse` | `components/game/GamePreviewModal.vue:454` | box-shadow | `components/game/GamePreviewModal.vue:450` `.go` | **sí** |
| `hd-near` | `components/home/HomeDay.vue:99` | box-shadow | `components/home/HomeDay.vue:98` `.node.is-next` | **sí** |
| `qp-pulse` | `components/home/QuickPlayHero.vue:119` | box-shadow | `components/home/QuickPlayHero.vue:108` `.qp-btn` | **sí** |
| `mrow-pulse` | `components/missions/MissionRow.vue:113` | filter | `components/missions/MissionRow.vue:108` `.mrow-claim` | **sí** |
| `hd-red` | `components/pass/PassSeasonHeader.vue:125` | box-shadow | `components/pass/PassSeasonHeader.vue:124` `.hd-days--red` | **sí** |
| `tk-glow` | `components/pass/PassTicket.vue:132` | box-shadow | `components/pass/PassTicket.vue:131` `.tk-glow` | **sí** |
| `csc-shine` | `components/rewards/ChestShopCard.vue:144` | left | `components/rewards/ChestShopCard.vue:127` `.csc-shine` | **sí** |
| `dsc-today` | `components/rewards/DailyStreakCalendar.vue:157` | box-shadow | `components/rewards/DailyStreakCalendar.vue:154` `.dsc-env.today` | **sí** |
| `lv4-pulse` | `components/rewards/LevelUpOverlay.vue:656` | box-shadow | `components/rewards/LevelUpOverlay.vue:654` `.lv4-go .go` | **sí** |
| `pc-sweep` | `components/rewards/PrizeCard.vue:201` | background-position | `components/rewards/PrizeCard.vue:199` `.r-epic .pc-shine, .r-legendary .pc-shine` | **sí** |
| `bp-shine` | `components/shop/BalonesPacks.vue:82` | background-position | `components/shop/BalonesPacks.vue:66` `.bp-card.is-best::after` | **sí** |
| `bv-leg` | `pages/Bienvenida.vue:280` | filter | `pages/Bienvenida.vue:279` `.bv-v-ic.is-leg` | **sí** |
| `bv-pulse` | `pages/Bienvenida.vue:299` | box-shadow | `pages/Bienvenida.vue:296` `.bv-play` | **sí** |
| `cmhere` | `pages/Camino.vue:298` | box-shadow | `pages/Camino.vue:295` `.cm-here` | **sí** |
| `clpulse` | `pages/Colecciones.vue:238` | box-shadow | `pages/Colecciones.vue:237` `.cls-pulse` | **sí** |
| `hv-pulse` | `pages/Landing.vue:782` | box-shadow | `pages/Landing.vue:780` `.hv-play` | **sí** |
| `sk` | `pages/PlayPoints.vue:219` | background-position | `style.css:523` `.tq-skel .sk-box, .tq-skel .sk-line, .tq-skel .sk-opt`<br>`pages/Landing.vue:783` `.hv-sk`<br>`pages/PlayPoints.vue:218` `.sk` | **sí** |
| `oiPulse` | `pages/games/OnceIdeal.vue:592` | box-shadow | `pages/games/OnceIdeal.vue:590` `.oi-slot.cand .oi-empty` | **sí** |
| `cp-shimmer` | `pages/leagues/CompetitionPage.vue:504` | background-position | `pages/leagues/CompetitionPage.vue:503` `.cp-skel` | **sí** |
| `hub-shimmer` | `pages/leagues/CompetitionsHub.vue:280` | background-position | `components/shell/HubState.vue:34` `.hub-skel::after`<br>`pages/leagues/CompetitionsHub.vue:279` `.hub-skel` | **sí** |
| `cosmetic-pan` | `style.css:389` | background-position | `style.css:395` `.anim-pan` | **sí** |
| `title-shimmer` | `style.css:398` | background-position | `style.css:409` `.title-premium-anim` | **sí** |
| `sk-shimmer` | `style.css:527` | background-position | `style.css:523` `.tq-skel .sk-box, .tq-skel .sk-line, .tq-skel .sk-opt` | **sí** |
| `vst-flick` | `style.css:689` | filter | `style.css:723` `.frm-fuego` | **sí** |
| `vst-shine` | `style.css:690` | background-position | `style.css:848` `.ttl-legendary` | **sí** |
| `vst-rain` | `style.css:692` | background-position | `style.css:820` `.bs-rain-fx` | **sí** |
| `vst-flow` | `style.css:696` | stroke-dashoffset | `style.css:827` `.bs-lk` | **sí** |
| `route-curtain` | `App.vue:352` | clip-path | `App.vue:347` `.route-curtain`<br>`App.vue:350` `.route-curtain-art` | no |
| `sp-sweep` | `components/common/AppSplash.vue:88` | background-position | `components/common/AppSplash.vue:86` `.sp-sweep` | no |
| `sp-letter` | `components/common/AppSplash.vue:96` | filter | `components/common/AppSplash.vue:95` `.sp-word span` | no |
| `ko-grow` | `components/game/KickoffOverlay.vue:93` | width | `components/game/KickoffOverlay.vue:92` `.ko-draw .ko-line` | no |
| `ko-circle` | `components/game/KickoffOverlay.vue:97` | stroke-dashoffset | `components/game/KickoffOverlay.vue:96` `.ko-draw .ko-ring` | no |
| `ko-slam` | `components/game/KickoffOverlay.vue:107` | filter | `components/game/KickoffOverlay.vue:106` `.ko-slam` | no |
| `ko-go` | `components/game/KickoffOverlay.vue:120` | letter-spacing | `components/game/KickoffOverlay.vue:119` `.ko-go-in` | no |
| `teo-reveal` | `components/game/TimedEndOverlay.vue:121` | clip-path | `components/game/TimedEndOverlay.vue:120` `.teo-title.on` | no |
| `stub-lights` | `components/pass/PassStub.vue:179` | filter | `components/pass/PassStub.vue:178` `.stub--lights` | no |
| `alb-stick` | `components/profile/CosmeticsCollection.vue:444` | box-shadow | `components/profile/CosmeticsCollection.vue:441` `.alb-stk[data-new]` | no |
| `alb-shine` | `components/profile/CosmeticsCollection.vue:445` | background-position | `components/profile/CosmeticsCollection.vue:443` `.alb-stk[data-new]::after` | no |
| `eq-icon` | `components/profile/CosmeticsCollection.vue:450` | filter | `components/profile/CosmeticsCollection.vue:449` `.eq-fx-icon`<br>`pages/Coleccion.vue:312` `.eq-fx-icon` | no |
| `eq-frame` | `components/profile/CosmeticsCollection.vue:452` | filter | `components/profile/CosmeticsCollection.vue:451` `.eq-fx-frame`<br>`pages/Coleccion.vue:314` `.eq-fx-frame` | no |
| `eq-banner` | `components/profile/CosmeticsCollection.vue:456` | clip-path, filter | `components/profile/CosmeticsCollection.vue:455` `.eq-fx-banner`<br>`pages/Coleccion.vue:318` `.eq-fx-banner` | no |
| `eq-title` | `components/profile/CosmeticsCollection.vue:460` | letter-spacing | `components/profile/CosmeticsCollection.vue:459` `.eq-fx-title`<br>`pages/Coleccion.vue:320` `.eq-fx-title` | no |
| `lvo-pum` | `components/rewards/LevelUpOverlay.vue:498` | filter | `components/rewards/LevelUpOverlay.vue:496` `.n.pum` | no |
| `lvo-gol` | `components/rewards/LevelUpOverlay.vue:542` | filter | `components/rewards/LevelUpOverlay.vue:540` `.lvo-gol` | no |
| `lvo-stretch` | `components/rewards/LevelUpOverlay.vue:543` | letter-spacing | `components/rewards/LevelUpOverlay.vue:541` `.lvo-gol .o` | no |
| `rr-shake` | `components/rewards/RarityReveal.vue:189` | filter | `components/rewards/RarityReveal.vue:188` `.rr-card.shake` | no |
| `rr-sweep` | `components/rewards/RarityReveal.vue:204` | background-position | `components/rewards/RarityReveal.vue:203` `.rr-sweep.on` | no |
| `bv-fill` | `pages/Bienvenida.vue:256` | width | `pages/Bienvenida.vue:255` `.bv-ladder-bar > span` | no |
| `cmdraw` | `pages/Camino.vue:260` | stroke-dashoffset | `pages/Camino.vue:259` `.cm-done` | no |
| `col-stick` | `pages/Coleccion.vue:309` | box-shadow | `pages/Coleccion.vue:306` `.col-stick` | no |
| `col-shine` | `pages/Coleccion.vue:310` | background-position | `pages/Coleccion.vue:308` `.col-stick::after` | no |
| `eq-icon` | `pages/Coleccion.vue:313` | filter | `components/profile/CosmeticsCollection.vue:449` `.eq-fx-icon`<br>`pages/Coleccion.vue:312` `.eq-fx-icon` | no |
| `eq-frame` | `pages/Coleccion.vue:315` | filter | `components/profile/CosmeticsCollection.vue:451` `.eq-fx-frame`<br>`pages/Coleccion.vue:314` `.eq-fx-frame` | no |
| `eq-banner` | `pages/Coleccion.vue:319` | clip-path, filter | `components/profile/CosmeticsCollection.vue:455` `.eq-fx-banner`<br>`pages/Coleccion.vue:318` `.eq-fx-banner` | no |
| `eq-title` | `pages/Coleccion.vue:321` | letter-spacing | `components/profile/CosmeticsCollection.vue:459` `.eq-fx-title`<br>`pages/Coleccion.vue:320` `.eq-fx-title` | no |
| `wi-slam` | `pages/games/WhoIs.vue:390` | filter | `pages/games/WhoIs.vue:388` `.wi-name.on` | no |
| `option-correct-pulse` | `style.css:247` | box-shadow | `style.css:252` `.option-correct` | no |
| `tracking-reveal` | `style.css:331` | letter-spacing | — (sin uso en CSS; código muerto) | no |
| `glow-pulse` | `style.css:337` | box-shadow | — (sin uso en CSS; código muerto) | no |
| `avatar-receive` | `style.css:343` | box-shadow | — (sin uso en CSS; lo aplica JS: `AchievementUnlockOverlay.vue:259` `anchor.style.animation`) | no |
| `level-morph` | `style.css:369` | filter | — (sin uso en CSS; código muerto) | no |
| `claim-pulse` | `style.css:382` | box-shadow | — (sin uso en CSS; código muerto) | no |
| `gfx-slash` | `style.css:654` | width | `style.css:653` `.gfx-slash` | no |
---

## g. `backdrop-filter` y `filter: blur()`

136 apariciones (CSS + clases Tailwind `backdrop-blur*`/`blur-*` + JS). Lo crítico:

- **Barras fijas siempre visibles en mobile con `backdrop-filter`**: `TabBar.vue:77` (`blur(12px)`, fondo .94→.98 opaco) y `TopBar.vue:95` (`blur(10px)`, fondo .96). El contenido scrollea por debajo, así que el navegador recalcula el blur **en cada frame de scroll**, y con fondos casi opacos el efecto es prácticamente invisible.
- **Overlays de escena a pantalla completa con `backdrop-filter` sobre fondos casi opacos**: `LevelUpOverlay.vue:480` (`.lvo-bg`, fixed inset-0, `blur(10px) saturate(.6) brightness(.6)` sobre gradiente .82→.97), `CosmeticUnlockOverlay.vue:178` (`.cu-bg`, `blur(8px)` sobre .92→.97), `AchievementUnlockOverlay.vue:413` (`.ach-blur`, inset-0, `blur(10px)` **con transición de opacidad .5s**), `LevelProgressionModal.vue:224` (`.rd-back`, fixed inset-0 `blur(8px)` **con animación `rd-fade`**), `PrizePeek.vue:61`, `BuyBalonesSheet.vue:58`. Todos corren mientras hay animaciones pesadas encima (chispas en canvas, forja SVG, cartas).
- **Fondos fijos con `filter: blur(70-80px)` + `mix-blend-mode: screen`**: `.aurora-root` en `style.css:117,125` **y** de nuevo en `BrandedBackground.vue:31,58` (scoped; ambas reglas aplican al mismo nodo). `BrandedBackground` se monta en toda ruta con `zone !== 'hub'` (`App.vue:262`), o sea **durante los juegos** y en las páginas de datos: 3 blobs de 50-65 vmax borroneados detrás de todo el juego.
- **Splash**: 4 capas `.sp-light` fixed inset-0 con `filter: blur(3px)` + `mix-blend-mode: screen` + animación infinita de `filter` (`AppSplash.vue:57,69`), más `filter: blur(8px)` animado por letra (`:93`).
- **Modales de Tailwind**: ~15 backdrops `fixed inset-0 bg-black/80 backdrop-blur-sm` (Tienda, Pricing, MatchSummaryModal, LegalModal, XpDonutChart, AchievementsCard, FeaturedAchievementsModal, admin…) y el panel de amigos en mobile `FriendsDock.vue:588` (`fixed inset-0 … backdrop-blur-xl`).
- Ojo: `style.css:148-152` redefine `.backdrop-blur` (sin sufijo) y lo **apaga en ≤640px** con `!important` ("algunos dispositivos lo pintan blanco"), pero el fix **no cubre** `backdrop-blur-sm/-md/-xl` ni los `backdrop-filter` escritos a mano, que siguen activos en celular.
- `TeamPage.vue` tiene 16 tarjetas con `backdrop-blur-sm` (no fijas, pero en una página larga que scrollea).

Lista completa:

| Ubicación | Qué | Contexto / riesgo |
|---|---|---|
| `yle.css:117` | blur(70px) |  |
| `yle.css:125` | blur(70px) |  |
| `yle.css:148` | backdrop-blur backdrop-filter: blur(12px) |  |
| `yle.css:151` | backdrop-blur backdrop-filter: none !important |  |
| `yle.css:293` | backdrop-filter: grayscale(1) blur(1px) |  |
| `yle.css:370` | blur(8px) |  |
| `yle.css:371` | blur(0) |  |
| `yle.css:689` | blur(.4px) blur(0) |  |
| `yle.css:803` | blur(1.5px) | FULL (fixed/inset-0, backdrop de modal) |
| `yle.css:824` | blur(5px) | hover/tooltip con transition |
| `mponents/AppToast.vue:39` | backdrop-blur-xl |  |
| `mponents/FriendsDock.vue:588` | backdrop-blur-xl | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/FriendsDock.vue:672` | backdrop-blur-xl |  |
| `mponents/FriendsDock.vue:695` | backdrop-blur-xl |  |
| `mponents/FriendsDock.vue:775` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/admin/AdminBugReports.vue:106` | backdrop-blur |  |
| `mponents/admin/AdminBugReports.vue:207` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/admin/AdminBugReports.vue:217` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/admin/AdminBattlePass.vue:345` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/admin/AdminBattlePass.vue:386` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/admin/AdminBattlePass.vue:426` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/admin/AdminUserManagement.vue:158` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/profile/ProfileIdentityCard.vue:75` | backdrop-blur |  |
| `mponents/legal/LegalModal.vue:34` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/legal/PrivacyContent.vue:164` | backdrop-blur-sm |  |
| `mponents/rewards/ClaimNotificationStack.vue:39` | backdrop-filter: blur(6px) |  |
| `mponents/rewards/CosmeticUnlockOverlay.vue:178` | backdrop-filter: blur(8px) | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/rewards/LevelUpOverlay.vue:480` | backdrop-filter: blur(10px) saturate(.6) brigh | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/rewards/LevelUpOverlay.vue:498` | blur(12px) |  |
| `mponents/rewards/LevelUpOverlay.vue:542` | blur(10px) |  |
| `mponents/rewards/PrizePeek.vue:61` | backdrop-filter: blur(4px) | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/rewards/AchievementUnlockOverlay.vue:385` | backdrop-filter: blur(6px) |  |
| `mponents/rewards/AchievementUnlockOverlay.vue:391` | backdrop-filter: blur(6px) |  |
| `mponents/rewards/AchievementUnlockOverlay.vue:413` | backdrop-filter: blur(10px) saturate(.6) brigh | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/common/AppSplash.vue:57` | blur(3px) |  |
| `mponents/common/AppSplash.vue:69` | blur(4px) |  |
| `mponents/common/AppSplash.vue:93` | blur(8px) |  |
| `mponents/shop/BuyBalonesSheet.vue:58` | backdrop-filter: blur(4px) | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/pricing/PlanCard.vue:112` | backdrop-blur | hover/tooltip con transition |
| `mponents/pricing/PlanCard.vue:126` | backdrop-blur | hover/tooltip con transition |
| `mponents/pricing/PlanCard.vue:138` | backdrop-blur | hover/tooltip con transition |
| `mponents/pricing/PlanCard.vue:149` | backdrop-blur | hover/tooltip con transition |
| `mponents/pricing/PlanCard.vue:152` | blur-[2px] |  |
| `mponents/pricing/PlanCard.vue:154` | blur-[1px] |  |
| `rvices/rank-forge.js:228` | blur(${(.8 + p * 1.8) blur(0px) |  |
| `rvices/rank-forge.js:421` | blur(0px) blur(3px) |  |
| `ges/Landing.vue:717` | blur(40px) |  |
| `ges/Social.vue:249` | backdrop-blur |  |
| `ges/TeamPage.vue:23` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:76` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:103` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:132` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:179` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:208` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:235` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:303` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:346` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:357` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:376` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:395` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:415` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:448` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:481` | backdrop-blur-sm |  |
| `ges/TeamPage.vue:519` | backdrop-blur-sm |  |
| `ges/admin/AdminPanel.vue:31` | backdrop-blur |  |
| `ges/leagues/CompetitionPage.vue:203` | backdrop-blur |  |
| `ges/leagues/CompetitionPage.vue:266` | backdrop-blur |  |
| `ges/leagues/CompetitionPage.vue:291` | backdrop-blur |  |
| `ges/profile/Profile.vue:492` | backdrop-filter: blur(4px) |  |
| `ges/games/WhoIs.vue:390` | blur(8px) |  |
| `ges/games/GuessPlayer.vue:308` | blur(${blurPx}px) |  |
| `ges/info/AboutFulvo.vue:26` | backdrop-blur-sm |  |
| `ges/info/AboutFulvo.vue:33` | backdrop-blur-sm |  |
| `ges/info/AboutFulvo.vue:63` | backdrop-blur-sm |  |
| `ges/info/AboutFulvo.vue:75` | backdrop-blur-sm |  |
| `ges/info/AboutFulvo.vue:98` | backdrop-blur-sm | hover/tooltip con transition |
| `ges/info/AboutFulvo.vue:107` | backdrop-blur-sm | hover/tooltip con transition |
| `ges/info/AboutFulvo.vue:119` | backdrop-blur-sm |  |
| `mponents/BrandedBackground.vue:31` | blur(80px) |  |
| `mponents/BrandedBackground.vue:58` | blur(80px) |  |
| `mponents/AppFooter.vue:12` | backdrop-blur |  |
| `mponents/AppNavBar.vue:576` | backdrop-blur |  |
| `mponents/AppNavBar.vue:622` | backdrop-blur |  |
| `mponents/AppNavBar.vue:680` | backdrop-blur |  |
| `mponents/AppNavBar.vue:726` | backdrop-blur |  |
| `mponents/AppNavBar.vue:741` | backdrop-blur |  |
| `mponents/AppNavBar.vue:910` | backdrop-filter: blur(8px) |  |
| `mponents/admin/AdminTeamsManagement.vue:65` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/profile/AchievementsCard.vue:102` | backdrop-blur |  |
| `mponents/profile/AchievementsCard.vue:138` | backdrop-blur |  |
| `mponents/profile/AchievementsCard.vue:158` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/profile/AchievementsCard.vue:161` | backdrop-blur |  |
| `mponents/profile/AchievementsCard.vue:187` | backdrop-blur |  |
| `mponents/profile/AchievementsCard.vue:189` | backdrop-blur | hover/tooltip con transition |
| `mponents/profile/AchievementsCard.vue:213` | backdrop-blur | hover/tooltip con transition |
| `mponents/profile/AchievementsCard.vue:236` | backdrop-blur |  |
| `mponents/profile/AchievementsCard.vue:242` | backdrop-blur | hover/tooltip con transition |
| `mponents/profile/AchievementsCard.vue:253` | backdrop-blur | hover/tooltip con transition |
| `mponents/profile/AchievementsCard.vue:274` | backdrop-blur | hover/tooltip con transition |
| `mponents/profile/FeaturedAchievementsModal.vue:70` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/profile/FeaturedAchievementsModal.vue:109` | backdrop-blur |  |
| `mponents/profile/FeaturedAchievementsModal.vue:123` | backdrop-blur | hover/tooltip con transition |
| `mponents/profile/LevelProgressionModal.vue:224` | backdrop-filter: blur(8px) | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/profile/XpDonutChart.vue:21` | backdrop-blur |  |
| `mponents/profile/XpDonutChart.vue:65` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/game/KickoffOverlay.vue:108` | blur(12px) |  |
| `mponents/game/KickoffOverlay.vue:109` | blur(0) |  |
| `mponents/game/AyudasPanel.vue:43` | blur-3xl |  |
| `mponents/game/AyudasPanel.vue:67` | backdrop-blur-md | hover/tooltip con transition |
| `mponents/game/GamePoster.vue:135` | blur(3px) |  |
| `mponents/game/GamePoster.vue:136` | blur(3px) |  |
| `mponents/game/GamePoster.vue:159` | blur(0) blur(7px) |  |
| `mponents/game/GamePoster.vue:160` | blur(5px) |  |
| `mponents/game/PlayerSearch.vue:176` | backdrop-blur |  |
| `mponents/legal/TermsContent.vue:155` | backdrop-blur-sm |  |
| `mponents/rewards/ProWelcomeOverlay.vue:68` | blur-3xl |  |
| `mponents/rewards/ChallengesModal.vue:106` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/common/SearchSelect.vue:107` | backdrop-blur |  |
| `mponents/shell/TabBar.vue:77` | backdrop-filter: blur(12px) |  |
| `mponents/shell/TopBar.vue:95` | backdrop-filter: blur(10px) |  |
| `mponents/home/MatchSummaryModal.vue:42` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `mponents/home/MatchTicker.vue:50` | backdrop-blur-sm |  |
| `ges/Camino.vue:268` | blur(8px) |  |
| `ges/RewardCenter.vue:337` | backdrop-filter: blur(10px) |  |
| `ges/Tienda.vue:311` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `ges/Pricing.vue:334` | backdrop-blur-sm | FULL (fixed/inset-0, backdrop de modal) |
| `ges/leagues/CompetitionsHub.vue:126` | blur-3xl |  |
| `ges/info/AboutMe.vue:25` | backdrop-blur-sm |  |
| `ges/info/AboutMe.vue:96` | backdrop-blur-sm |  |
| `ges/info/AboutMe.vue:141` | backdrop-blur-sm | hover/tooltip con transition |
| `ges/info/AboutMe.vue:150` | backdrop-blur-sm | hover/tooltip con transition |
| `ges/info/AboutMe.vue:159` | backdrop-blur-sm | hover/tooltip con transition |
| `ges/info/AboutObjective.vue:25` | backdrop-blur-sm |  |
| `ges/info/AboutObjective.vue:32` | backdrop-blur-sm |  |
| `ges/info/AboutObjective.vue:72` | backdrop-blur-sm |  |
| `ges/info/AboutObjective.vue:107` | backdrop-blur-sm |  |
---

## h. Tiempo real y consultas al abrir la app

### Canales de realtime

| Canal | Archivo | Tabla / tipo | Filtro de servidor | Cuándo |
|---|---|---|---|---|
| `user_achievements_inserts` | `services/achievements-realtime.js:17-50` | `postgres_changes` INSERT `user_achievements` | **ninguno** (filtra en el cliente `row.user_id !== currentUserId`, `:24`) | al arrancar (`main.js`, tras `router.isReady()`), si hay sesión |
| `xp_events_levelup` | `services/levelup-realtime.js:36-56` | `postgres_changes` INSERT `xp_events` | **ninguno** (comentario `:41-43`: con filtro "dejaban de llegar"); por cada evento propio hace `rpc('get_user_level')` | al arrancar (`main.js`), antes hace `get_user_level` |
| `presence:lobby` | `services/presence.js:42-51` | presence (sync/join/leave) global, `track({ user_id, game })` | — (todos ven a todos) | al arrancar (`App.vue:248` `installPresence()`); re-`track` en cada cambio de ruta que entra/sale de un juego (`App.vue:250-255`) |
| `notifications:{uid}` | `components/AppNavBar.vue:204-213` | INSERT/UPDATE `notifications` | `to_user=eq.{uid}` | al arrancar (AppNavBar montada aunque no se vea) |
| `connections:{uid}` | `components/AppNavBar.vue:217-227` | INSERT/UPDATE `connections` | `user_b=eq.{uid}` | al arrancar |
| `friends-dm:{uid}` | `components/FriendsDock.vue:479-492` | INSERT/UPDATE `direct_messages` | `recipient_id=eq.{uid}` | al arrancar; **se destruye y recrea en cada notificación de auth** (`FriendsDock.vue:521-525` llama `setupDmRealtime()` en cada callback de `subscribeToAuthStateChanges`) |
| `dm:{peerId}` | `services/direct-messages.js:91-102` | INSERT/UPDATE `direct_messages` | **ninguno** (filtra en cliente) | sólo al entrar a `/messages/:peerId` (`DirectChat.vue`) |

`user_achievements` y `xp_events` sin filtro: Supabase Realtime evalúa cada INSERT contra la RLS de **cada** suscriptor conectado; el costo crece usuarios × eventos (y `xp_events` se inserta en cada partida de cada usuario).

Además hay **polling** aunque el realtime funcione:
- `AppNavBar.vue:231`: `setInterval(loadNotifCount, 20000)` → `fetchUnreadCount` + `listIncomingRequests` = **2 requests cada 20 s**.
- `FriendsDock.vue:492`: `setInterval(loadThreads, 30000)` → `fetchRecentConversations(50)` = **1 request cada 30 s** (el intervalo se reinicia cada vez que se recrea el canal).
- `Landing.vue:320-324`: ticker de partidos cada 60 s (sólo invitado o desktop; va a `/fotmob`, no a Supabase).
→ Un usuario logueado con la app abierta y quieto hace **~8 requests/min** a Supabase sólo de polling.

### Qué se pide al abrir la app (usuario logueado, mobile, ruta `/`)

Conteo por lectura de código (no medido en red; puede variar ±10 según orden de eventos de auth y caché):

| # | Origen | Requests | Detalle |
|---|---|---:|---|
| 1 | `services/auth.js:81,88` (al importar el módulo) | 1 | `auth.getUser()` (GET `/auth/v1/user`, siempre a red) |
| 2 | `auth.js:104` → `loadExtendedProfile` | 2 | otro `auth.getUser()` (`:140`) + `user_profiles` (`getUserProfileById`) |
| 3 | `auth.js:444-452` `onAuthStateChange` (INITIAL_SESSION) → `loadExtendedProfile` de nuevo | 2 | mismo par duplicado |
| 4 | `AppNavBar.vue:366` `loadEquipped()` **por cada notificación de auth** (~4: estado inicial de sesión, resultado de getUser, 2× perfil) → `getEquippedCosmetics` = `cosmetics` (catálogo, cache 1ª vez, sin deduplicar en vuelo) + 2× `user_profiles` + `rpc get_users_cosmetic_stats` | ~12-14 | `cosmetics.js` `getEquippedCosmetics` |
| 5 | `AppNavBar.vue:422-428` al tener `user.id` | 4 | `notifications` (count) + `connections` (pendientes) + `isAdmin` (= `auth.getUser()` + `user_profiles`) |
| 6 | `FriendsDock.vue:521-525` por cada notificación de auth: `_doRefresh` (frenado por `loading`, ~1-2 veces efectivas: `connections` + `user_profiles` + cosméticos batch 2 + `fetchRecentConversations`) y **`loadSelf` cada vez** (`getEquippedCosmetics` 3 + `get_user_level` + `isAdmin` 2 [+ `level_thresholds` si no está en caché]) | ~30-35 | `FriendsDock.vue:288-316` |
| 7 | `TopBar.vue:37` `loadShellStats(true)` | 3-4 | `level_thresholds` (si no cacheado) + `get_user_level` + wallet + `user_profiles` (`shell-state.js:42-60`) |
| 8 | `main.js:77-80` realtime | 1 | `rpc get_user_level` (levelup) + 2 canales |
| 9 | `App.vue:232-248` tras `authReady` | ~4 | `rpc get_user_plan` (`maybeShowProWelcome`), `rpc get_cosmetics` + `auth.getUser()` (`checkCosmeticUnlocks`, `cosmetics.js:550+`), presence; `claimPending*` sólo si hay pendientes en localStorage |
| 10 | `Landing.vue:314-319` | ~18-20 | `load()`: `games`, `fetchPlans`, `get_user_plan`; `loadUserHome()` (`:266-274`): `user_profiles`, `get_user_level`, desafíos diarios, `getEquippedCosmetics` (3), rango, logros del usuario, catálogo de logros, `level_thresholds`; `loadEnvelope` (`getDailyReward`); `j.load()` (`useJornada.js:51-57`: disponibilidad, racha, nivel, `games`); `loadXpToday` (`xp_events` `:222`); `loadProgressive` |
| 11 | `main.js:42` | 1 | chunk `dataGAMES` (estático, no Supabase) |
| | **Total estimado** | **~80-95 HTTP a Supabase** + **6 canales realtime** (uno de ellos recreado hasta ~4 veces) | `auth.getUser()` ~9 veces (3 de auth + 1 por cada `isAdmin` + `checkCosmeticUnlocks`); `getEquippedCosmetics(uid)` del mismo usuario ~9 veces; `get_user_level` ~8 veces; `isAdmin` ~5 veces |

En desktop se suman `DesktopSidebar` (`loadShellStats`, comparte el `inflight`), el podio `loadSpotlight` (top 3 + `getEquippedCosmetics` por cada uno = ~10) y el ticker de partidos (`/fotmob`).

Causas de la duplicación: (1) `subscribeToAuthStateChanges` notifica a todos los observers en cada `setAuthUserState` y la carga inicial lo llama ~4 veces; (2) AppNavBar y FriendsDock piden lo mismo (`getEquippedCosmetics`, `getUserLevel`, `isAdmin`) sin compartir resultado; (3) las cachés (`fetchLevelThresholds`, `catalogByCode`, `getUserPlan`) guardan el resultado pero no la promesa en vuelo, así que llamadas concurrentes al arrancar salen todas a red.

---

## 10 datos más relevantes (ordenados por impacto)

1. **Arranque ≈ 1,9 MB crudos / ~411 kB gzip antes de la primera pantalla útil**: `index.js` 637,5 kB (195,4 gz) + vendor 131,9 + supabase 131,0 + `index.css` 438,0 (65,0 gz, bloquea render) + `dataGAMES` 541,6 (63,0 gz). En web, el SW además precachea 3,75 MB (213 archivos, todos los chunks) en la primera visita.
2. **dataGAMES bloquea la Bienvenida y 4 de las 5 pestañas**: `main.js:42` lo pide al arrancar y `router.js:199-203` lo **espera** en toda ruta fuera de `ROUTES_WITHOUT_PLAYERS`, que no incluye `/bienvenida`, `/tienda`, `/social`, `/rewards`, `/coleccion` (ninguna lee jugadores). En la primera visita de un invitado, la Bienvenida no aparece hasta que bajan y se evalúan 541 kB.
3. **~80-95 requests a Supabase al abrir la app logueado** (estimado leyendo el código), con duplicación fuerte: `auth.getUser()` ~×9, `getEquippedCosmetics` del propio usuario ~×9, `get_user_level` ~×8, `isAdmin` ~×5. Causa: ~4 notificaciones de auth al iniciar × observers de AppNavBar y FriendsDock (`FriendsDock.vue:521-525`, `AppNavBar.vue:366`) + cachés sin deduplicar promesas en vuelo.
4. **Sonidos: `public/sounds/` no existe** y Vercel reescribe `/sounds/*.mp3` a `index.html` (200). Cada uno de los 43 sonidos suena **tarde la primera vez** (fetch + decode fallido antes del sintetizado). Afecta al 3·2·1, pitazo, ¡PUM!, cartas, logros. Sólo la forja precarga (`LevelUpOverlay.vue:138`).
5. **Ninguna escena espera assets**: 0 usos de `img.decode`, `document.fonts.ready/load`, `onload`. Splash (Montserrat + `/iconclaro.png`), countdown y escenas de recompensa (Barlow 800 itálica, `/badges/*.svg`, imágenes de cosméticos) arrancan por timers fijos → riesgo de FOUT/swap y de imágenes que aparecen a mitad de animación. Tampoco hay `<link rel=preload>` de fuentes.
6. **El CSS inicial es 64 % Tailwind**: `style.css` compila a 281,6 kB, de los cuales **221 kB son utilidades** de toda la app (incluidas rutas lazy y admin) en una sola hoja; ~25-29 kB vienen de clases que sólo aparecen en `docs/` (sin `@source`/`source()` en `style.css:4`). El otro 34 % (151 kB) son `<style>` de componentes estáticos: overlays de recompensa 58 kB, pase mensual 28,6 kB, shell 27,4 kB, home 24,4 kB, sidebar de escritorio 12,4 kB.
7. **Todo el "arte de escena" viaja en el chunk inicial**: `App.vue:8-16` importa estáticos LevelUpOverlay + rank-forge + rank-tiers.json + AchievementUnlockOverlay + CosmeticUnlock* + RarityReveal + PrizeCard (~160 kB renderizados JS + 58 kB CSS), y `ChallengesModal.vue:8` anula el `defineAsyncComponent` de `MonthlyPass` (`Landing.vue:35`), arrastrando todo `components/pass/*`. Vite reporta 15 `import()` inefectivos por esta razón.
8. **`AppNavBar.vue` (93,8 kB, el módulo más pesado) se monta sin verse** sólo para alimentar `shellState`, y mantiene 2 canales realtime + polling de 2 requests cada 20 s; FriendsDock suma 1 request cada 30 s → **~8 requests/min por usuario quieto**.
9. **Realtime sin filtro de servidor** en `user_achievements` (`achievements-realtime.js:20-21`) y `xp_events` (`levelup-realtime.js:39-44`): cada INSERT de cualquier usuario se evalúa contra la RLS de cada cliente conectado; con presence global (`presence:lobby`) el tráfico escala con usuarios². El canal `friends-dm` se destruye y recrea en cada notificación de auth.
10. **Blur caro en superficies grandes o permanentes**: TabBar y TopBar con `backdrop-filter` sobre fondos 94-98 % opacos (se recalcula en cada frame de scroll en celular); overlays de nivel/cosméticos/logros con `backdrop-filter: blur(8-10px)` a pantalla completa sobre fondos .9+ opacos; `BrandedBackground` con 3 blobs `blur(80px)` + `mix-blend-mode` detrás de **todos los juegos**; splash con 4 capas fullscreen con blur animado infinito. Además 30 `@keyframes` infinitos animan `box-shadow`/`filter`/`background-position` (7 en la home logueada) y la barra de XP del resumen anima `width` por JS en cada frame.

## No pude revisar

- **Conteo real de requests en red**: no tengo credenciales de un usuario de prueba (`TEST_USER_*`) ni corrí la app en un navegador; el número de la sección h sale de leer el código (orden de eventos de auth y cachés pueden moverlo ±10).
- **Métricas de runtime** (LCP/INP, FPS de las escenas, tiempo de evaluación de dataGAMES, costo real del `backdrop-filter` en un Android de gama baja): requieren dispositivo/trace de Chrome; no se midieron.
- **App nativa (Capacitor)**: no verifiqué qué devuelve el servidor local de Capacitor para `/sounds/*.mp3` inexistentes (en web es `index.html` con 200 por el rewrite de `vercel.json`).
- **RLS y publicación de Realtime** en Supabase (si `user_achievements`/`xp_events` están en la publicación y con qué políticas): no consulté la base, por la regla de no tocar producción.
- Los tamaños por módulo son pre-minificación (Rollup `renderedLength`); no hay desglose exacto post-minify por módulo.
