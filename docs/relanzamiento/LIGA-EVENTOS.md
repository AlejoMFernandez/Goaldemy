# FULVO · Liga semanal, evento semanal y cofre (tanda 5)

Rama `feat/liga-eventos` (sale de `feat/v4-tanda-b`). Objetivo: un motivo para volver **todos los días** (liga y evento) y premios que **no se compran** (exclusivos del 1.° de cada división y del último hito de cada evento). Referencias: ligas de Duolingo, eventos de Clash Royale / Overgeared Hero.

Todo lo que da algo (Fichas, cosméticos, sorteos) pasa **sólo en el servidor**. El cliente lee y muestra.

---

## 1. Qué se hizo

### Liga semanal por divisiones (`/liga`)
- **6 divisiones** con escudo SVG propio (`DivisionCrest.vue`), en el lenguaje del kit de rangos V4 (fondo oscuro, aro metálico doble, emblema al centro) pero con silueta de **escudo** para no confundirse con el rango:
  1. **Potrero** (cobre · pelota cosida entre dos piedras-arco) · 2. **Barrio** (plata · farol de esquina) · 3. **Ascenso** (esmeralda · doble flecha) · 4. **Primera** (celeste · camiseta con estrella) · 5. **Copa** (magenta · copa con asas) · 6. **Gloria** (oro con aro holo · laurel y estrella). Arriba, tantas estrellitas como el número de división.
  - Se descartó "Leyenda" como nombre de división: ya es un rango (nivel 90–99).
- **Grupos de hasta 30** de la misma división. Se arman solos con la **primera XP de la semana** (trigger sobre `xp_events`), semana = lunes 00:00 → lunes 00:00 **hora Argentina**.
- **Puntos = XP de la semana** (en vivo, sumado desde `xp_events`).
- **Cierre** (`close_league_week()`, para `pg_cron`): top 5 suben, últimos 5 bajan (Potrero no baja, Gloria no sube; en grupos chicos nadie está en las dos zonas). Fichas por puesto (tabla por división, 1.° → 10.° + "resto") y **título exclusivo** al 1.°:
  `Campeón del Potrero` (rara) · `Campeón del Barrio` (rara) · `Campeón del Ascenso` (épica) · `Campeón de Primera` (épica) · `Rey de Copas` (legendaria) · `Gloria Eterna` (legendaria).
- Pantalla `/liga` (mobile-first): cabecera con escudo y cuenta regresiva, escalera de divisiones, **podio** del top 3, tabla con **zona de ascenso (verde) y de descenso (roja)** y líneas divisorias, Fichas que gana cada puesto, cosméticos de cada jugador (borde, ícono, título), **tu fila fija** abajo con "te faltan N XP para…", hoja "¿Cómo funciona?" con la tabla de premios.
- **Resultado de la semana anterior** (`LeagueResultOverlay.vue`): al entrar después del cierre, una vez — "Semana cerrada" → puesto → el escudo viejo sale y entra el nuevo (sube / cae / late) → Fichas contando → si saliste 1.°, la carta del título con `RarityReveal`. Al cerrar se marca como visto (`mark_league_result_seen`).
- Accesos: tarjeta en el **inicio** (mobile y desktop) y en **Ranking** (arriba de la lista).

### Evento semanal (`/evento`)
- Catálogo en SQL (`weekly_events`): nombre, bajada, color, fechas, juegos con bonus, multiplicadores (`bonus_weight` en esos juegos, `base_weight` en el resto), hitos (`[{points, fichas, cosmetic?}]`) y exclusivo.
- **Puntos de evento** = Σ XP de partidas × multiplicador del juego, dentro de la ventana del evento. No cambian la XP ni la liga: sólo destraban hitos y ordenan el ranking del evento.
- Cargadas 5 semanas: *Semana de arqueros* (30/11), *Semana de los números* (7/12), *Clásicos* (14/12), *Semana de la Grilla* (21/12), *Fin de temporada* (28/12, todo ×1,5). Exclusivos: títulos `El Muro`, `Calculadora`, `Hombre de Clásicos`, `Arquitecto` (épicos) y `Fin de Temporada` (legendario).
- **Banner en el inicio** con cuenta regresiva, tus puntos y el próximo premio. **Sin evento activo, no se muestra nada.**
- Página `/evento`: portada con el color del evento, "Dónde rinde más" (chips que llevan al juego), camino de hitos con barra y botón **COBRAR** (valida y entrega el servidor; se puede cobrar hasta 48 h después del cierre), ranking top 50 con cosméticos.

### Cofre con probabilidades visibles (Tienda)
- `ChestShopCard.vue`, montado con **una línea** en `Tienda.vue` (pestaña Destacado, debajo de "Ofertas de hoy").
- Precio: **100 Balones o 2.500 Fichas**. Rareza **Común 60 % · Rara 28 % · Épica 10 % · Legendaria 2 %**. **Garantía**: el cofre n.° 30 sin legendaria es legendaria. **Duplicado → Fichas** (común 150 · rara 400 · épica 1.000 · legendaria 2.500).
- Todo en `open_chest(currency)` (servidor): valida saldo con bloqueo, descuenta (ledger `chest_open`), sortea con `random()` de Postgres, elige pieza uniforme dentro de la rareza, entrega (`grant_cosmetic`) o acredita Fichas (`chest_duplicate`), y registra en `chest_openings` (con la tirada).
- Pool (`chest_pool`): piezas de la tienda que **no** son PRO ni exclusivas. Se edita a mano.
- Pantalla de apertura (`ChestOpenOverlay.vue`): cofre propio (`ChestArt.vue`) que **tiembla** mientras el servidor sortea; el brillo de la ranura toma el color de la rareza (`services/rarity.js`) y tiembla más cuanto más rara; salta la tapa y sale la carta con `RarityReveal`. "Abrir otro" y contador de garantía. `prefers-reduced-motion`: sin temblor, carta directa.
- **"Ver probabilidades"** (`ChestOddsSheet.vue`): tabla por rareza (chance, cuántas piezas hay, Fichas si es repetida), garantía y cuánto te falta. Se puede ver aunque el cofre todavía no esté activo.
- Confirmación antes de gastar.

### Cosméticos visibles
- `getEquippedCosmeticsBatch` ahora trae también el **título equipado** (en la misma query, sin pedidos extra). Nuevo `CosmeticTitle.vue` (chip chico con el tratamiento por rareza de siempre).
- Se ven **borde + ícono + título** en: filas del **Ranking** (`LeaderboardTable`), **Liga** (podio y tabla), **Evento** (ranking), **Mensajes** (lista de chats y cabecera del chat).
- `unlockReason()` explica los exclusivos nuevos ("Salir 1.° de tu grupo en la liga semanal", "Premio final de un evento semanal") — antes caían en "Completar el Pase mensual".
- `markCosmeticsSeen(codes)`: las piezas que ya se mostraron con su escena (cofre, resultado de liga) no se vuelven a anunciar con la carta global, y quedan con NUEVO en la Colección.
- **No hecho**: no existe un chat global en la app actual (sólo la tabla vieja `global_chat_messages`, sin pantalla), así que no hubo dónde mostrarlo. El resumen de partida (`GameSummaryPopup`) lo tocan varios agentes: quedó afuera para no pisarse (ver §6).

---

## 2. Archivos

| Qué | Dónde |
|---|---|
| SQL liga | `supabase/pendientes/2026-11-28-liga-semanal.sql` |
| SQL eventos | `supabase/pendientes/2026-11-28-eventos-semanales.sql` |
| SQL cofre | `supabase/pendientes/2026-11-28-cofre.sql` |
| Servicios | `src/services/league-week.js`, `src/services/weekly-event.js`, `src/services/chest.js` |
| Páginas | `src/pages/Liga.vue` (`/liga`), `src/pages/Evento.vue` (`/evento`) |
| Componentes nuevos | `src/components/rewards/DivisionCrest.vue`, `LeagueResultOverlay.vue`, `HomeCompeticion.vue`, `CosmeticTitle.vue`, `ChestArt.vue`, `ChestShopCard.vue`, `ChestOddsSheet.vue`, `ChestOpenOverlay.vue` |
| Variables | `.env.example` |

**Archivos compartidos tocados (agregados chicos y aislados):**
- `src/router/router.js`: 2 imports lazy + 2 rutas (`/liga`, `/evento`).
- `src/pages/Tienda.vue`: 1 import + `<ChestShopCard />`.
- `src/pages/Landing.vue`: 1 `defineAsyncComponent` + `<HomeCompeticion />` en mobile y en desktop.
- `src/pages/Leaderboards.vue`: `<HomeCompeticion only="liga" />` arriba de la lista.
- `src/services/cosmetics.js`: título en `getEquippedCosmeticsBatch`, 2 líneas en `unlockReason`, `markCosmeticsSeen()`.
- `src/components/leaderboard/LeaderboardTable.vue`, `src/pages/social/DirectMessages.vue`, `src/pages/social/DirectChat.vue`: el chip del título.
- `.env.example`: **ojo al mergear**, otras ramas (`feat/v5-lanzamiento`, `feat/tiendas-nativo`, `feat/escritorio-prode`) también lo crean → conflicto add/add trivial: juntar los bloques.

---

## 3. SQL pendiente — orden de aplicación

**Nada se aplicó en ninguna base.** Los tres son independientes entre sí (se pueden aplicar en cualquier orden o de a uno). Cada uno corre en una transacción, es idempotente (se puede correr dos veces) y trae su bloque de ROLLBACK comentado al final.

1. **Staging primero.** Backup de prod antes de tocarla.
2. `2026-11-28-cofre.sql` → probar (checklist §5). Después `VITE_CHEST_ENABLED=1`.
3. `2026-11-28-eventos-semanales.sql` → `VITE_EVENTS_ENABLED=1`. El primer evento arranca el **lunes 30/11 00:00 ART**: si se aplica después de esa fecha, el que esté en curso se ve en el acto.
4. `2026-11-28-liga-semanal.sql` → `VITE_LEAGUE_ENABLED=1`. Desde ese momento, cada jugador entra a su grupo con su primera XP (y quien ya jugó esa semana entra al abrir `/liga`).
5. **Programar el cierre** (una vez, en el SQL Editor; necesita la extensión `pg_cron`):
   ```sql
   SELECT cron.schedule('fulvo-cierre-liga-semanal', '5 3 * * 1', $$ SELECT public.close_league_week(); $$);
   ```
   (pg_cron usa UTC: lunes 03:05 UTC = lunes 00:05 ART.) Sin `pg_cron`, se puede correr a mano cada lunes: `SELECT public.close_league_week();`

Recomendado aplicar antes los parches de seguridad `2026-11-24-02` (revocar `award_fichas`/`add_balones`/`grant_cosmetic` a `authenticated`): las funciones nuevas los usan desde adentro (SECURITY DEFINER), así que siguen andando con el parche aplicado, y sin el parche cualquiera podría regalarse Fichas igual que hoy.

**Cómo se probaron:** en un Postgres 16 local y descartable, con un esquema stub de las tablas de prod que usan (no se tocó Supabase). Pasó: aplicar dos veces; armado de grupos por trigger; `get_my_league` con XP en vivo; cierre con ascensos/premios/título y segundo cierre sin efecto; `mark_league_result_seen`; `close_league_week` **denegado** a `authenticated`; puntos de evento con ×2 (80 × 2 + 30 × 1 = 190); cobro de hito, repetido (`already_claimed`), sin puntos (`not_enough`), índice inválido; 2.500 cofres simulados → común 59,6 % · rara 26,9 % · épica 8,8 % · legendaria 2,2 % + garantía, ledger cuadrado, duplicados a Fichas, `insufficient` y `bad_currency`.

---

## 4. Variables y cuentas

| Variable | Para qué | Valor |
|---|---|---|
| `VITE_LEAGUE_ENABLED` | Liga (`/liga`, tarjeta del inicio y del Ranking) | `1` sólo con el SQL de liga aplicado |
| `VITE_EVENTS_ENABLED` | Banner del inicio y `/evento` | `1` sólo con el SQL de eventos aplicado |
| `VITE_CHEST_ENABLED` | Cofre de la tienda | `1` sólo con el SQL del cofre aplicado |

Apagadas (default): **no se llama a ninguna RPC nueva** (sin 404 en consola). La liga muestra "Próximamente" con las divisiones y los premios, el banner del evento no aparece y el cofre queda en "PRONTO" (la tabla de probabilidades se puede ver). Si una variable está prendida pero el SQL no está, la RPC devuelve "no existe" y la UI se oculta igual.

Cuentas externas: ninguna. Sólo `pg_cron` en Supabase (gratis, Database → Extensions).

---

## 5. Cómo probarlo (staging)

1. Aplicar los 3 SQL y prender las 3 variables en `.env.local` → `npm run dev`.
2. **Cofre**: Tienda → Destacado → "Ver probabilidades" (tabla 60/28/10/2, garantía). Darse saldo con el panel admin → abrir con Balones y con Fichas → confirmar que baja el saldo, que la pieza aparece en la Colección y que una repetida da Fichas. En SQL: `SELECT * FROM chest_openings ORDER BY created_at DESC;`.
3. **Evento**: para probar sin esperar al lunes, cargar uno que ya esté en curso:
   ```sql
   INSERT INTO weekly_events (code, name, tagline, theme, starts_at, ends_at, game_slugs, milestones, exclusive_cosmetic)
   VALUES ('test', 'Evento de prueba', 'Probando', 'rose', now() - interval '1 hour', now() + interval '2 days',
           ARRAY['guess-player'], '[{"points":50,"fichas":10},{"points":200,"fichas":20,"cosmetic":"title_evt_clasicos"}]', 'title_evt_clasicos');
   ```
   Jugar Adiviná el jugador → el banner del inicio y `/evento` suman ×2 → COBRAR los hitos → el título aparece con la carta de siempre. Después: `DELETE FROM weekly_events WHERE code = 'test';`.
4. **Liga**: jugar cualquier partida → `/liga` muestra tu grupo. Con dos o más cuentas se ven zonas y podio. Para ver el cierre y la animación sin esperar al lunes (**sólo staging**): `SELECT close_league_week(CURRENT_DATE + 7);` → al volver a `/liga` sale "Semana cerrada" con tu puesto y premios.
5. `prefers-reduced-motion` (DevTools → Rendering): el resultado de la liga y el cofre aparecen sin animación.
6. Con las variables apagadas: `/liga` en "Próximamente", sin banner de evento, cofre en "PRONTO", consola sin errores nuevos.

---

## 6. Pendiente / para otros agentes

- **Resumen de partida** (`GameSummaryPopup.vue`, zona Juegos): sumar ahí "+N pts de evento" y "subiste al #N de tu liga" sería el próximo paso. No se tocó para no chocar con los otros agentes; los datos ya están en `getActiveEvent()` / `getMyLeague()`.
- **Chat global**: no hay pantalla en la app actual. Cuando vuelva, usar `getEquippedCosmeticsBatch` + `UserAvatar` + `CosmeticTitle` como en Mensajes.
- **Notificación push** del cierre de liga ("subiste a Primera"): se puede colgar de `league_members` (`final_rank` no nulo) cuando esté el sistema de push nativo.
- El ranking "Semanal" de `/leaderboards` corta en lunes **UTC** (`periodEndsAt`), la liga en lunes **ART**: hay 3 h de diferencia en la cuenta regresiva. Conviene unificar en ART (zona Progresión, `social-hub.js` + `get_leaderboard`).
- Escala: los puntos se calculan en vivo desde `xp_events` (índices nuevos `xp_events(user_id, created_at)` y `xp_events(created_at)`). Con miles de usuarios activos por semana, materializar en una tabla `league_points` actualizada por trigger.
- Con la garantía, la chance real de legendaria a la larga queda en ~4,4 % por cofre (1 cada ~23; 2 % base + garantía a los 30). En la simulación de 2.500 cofres dio 4,7 %. La tabla muestra 2 % + la regla de la garantía, como hacen los juegos de referencia.
