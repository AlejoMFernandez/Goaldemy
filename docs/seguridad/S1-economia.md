# S1 · Economía: nadie cobra sin jugar

Rama `seguridad/s1-economia` (sale de `seguridad/s0-perfiles`). Cierra los hallazgos 2, 3, 7 y 9 de la sección d de `docs/auditoria-seguridad-2026-12.md`, además de las carreras de `claim_daily_challenge` y `claim_progressive`.

## Orden para aplicar

Ninguno está aplicado. Hay que aplicarlos en este orden, después del backup y con el OK de Alejo. Todos son idempotentes y traen un rollback comentado.

1. `supabase/pendientes/2026-12-01-s1-01-xp-por-partida.sql`: XP por partida, `game_xp_rules`, `xp_events.verified` y el trigger de `game_sessions`.
2. `supabase/pendientes/2026-12-01-s1-02-eventos-liga-xp-validada.sql`: eventos y liga cuentan solo XP verificada. Depende de 01.
3. `supabase/pendientes/2026-12-01-s1-03-logros-validados.sql`: `unlock_achievement` verifica la condición. Depende de 01.
4. `supabase/pendientes/2026-12-01-s1-04-reclamos-granjas-carreras.sql`: referidos, invitado y carreras. Depende de 01.

El 01 guarda en `backup_20261201.s1_functions` la definición vigente de todas las funciones que reemplazan los cuatro archivos.

El cliente de esta rama anda antes y después del SQL:
- Sin el SQL: `claim_session_xp` no existe y el cliente cae a `award_xp` / `award_game_xp`, como hoy.
- Con el SQL, los clientes viejos (PWA en caché, app nativa sin actualizar) siguen cobrando por la ruta de compatibilidad, siempre que jueguen partidas reales.

## 1. XP de juego (antes: el cliente declaraba el monto)

### Qué valida ahora el servidor

Todo pasa por `_award_session_xp` (interna). La XP de juego solo se acredita si se cumple todo esto:

| Regla | Valor | Por qué |
|---|---|---|
| Partida **propia** en `game_sessions`, de modo desafío | — | Sin partida no hay XP: `award_game_xp('guess-player', 5000)` sin jugar da 0. |
| **Un cobro por partida** | PK de `game_session_xp_claims.session_id` | Antes se podía llamar N veces. |
| La partida empezó hace **menos de 3 h** | `CLAIM_WINDOW` | Impide cobrar partidas viejas que nunca cobraron (todo el historial previo a S1). |
| **Duración mínima** del juego | `game_xp_rules.min_seconds` (2 a 10 s) | Frena el "crear y cobrar" automático. Los valores son bajos a propósito, para no frenar a un jugador rápido. |
| Ruta nueva: la partida tiene que estar **terminada** | `claim_session_xp` exige `ended_at` | El cliente nuevo cobra después de cerrar. |
| **Tope por partida** según el juego | `game_xp_rules.max_base_xp` × multiplicador del plan | El servidor sabe cuánto puede dar como máximo cada juego. |
| **Tope diario** | 8.000 XP base × multiplicador (día de Argentina) | Es un respaldo: el límite real es la cantidad de partidas. |
| Multiplicador del plan | Se lee de `subscriptions` / `plans`, acotado entre 1 y 3 | Nunca viene del cliente. |

### Tabla `game_xp_rules`

Los valores salen del cliente: `src/services/games.js` (configs por dificultad), `time-bonus.js` (¡Basta!: hasta 10 aciertos extra × XP por acierto), el multiplicador de foto borrosa de `GuessPlayer.vue` (×2) y la suma de XP de cada `src/pages/games/*`. Los topes tienen alrededor de un 15 % de margen sobre el máximo teórico en Difícil:

| Juego | Máximo teórico (Difícil) | `max_base_xp` | `min_seconds` |
|---|---|---|---|
| guess-player | 10 × 30 × 2 + ¡Basta! 300 = 900 | 1000 | 8 |
| nationality, player-position, shirt-number, stat-challenge | 10 × 30 + ¡Basta! 300 = 600 | 700 | 8 |
| who-is | 1 × 300 | 350 | 2 |
| value-order, age-order, height-order | 7/7 → 300 | 350 | 2 |
| football-wordle | 300 | 350 | 3 |
| higher-or-lower | 16 × 30 + 250 = 730 | 850 | 6 |
| connections | 4 × 75 + 250 = 550 | 650 | 6 |
| football-grid | 9 × 50 + 300 = 750 | 850 | 10 |
| once-ideal | 300 | 350 | 10 |

- Un juego nuevo sin fila en la tabla usa 400 base y 5 s. **Al agregar un juego, sumá su fila.**
- La columna `clock` marca los contrarreloj y `active` define qué es "todos los juegos" para los logros.

### Cuántas partidas se pueden crear

El trigger `tg_game_sessions_guard` reemplaza al de 2026-11-24-07.

**INSERT del cliente:**
- El modo queda siempre en `challenge`.
- No se permiten más partidas que `challenge_attempts_allowed` (1 + intentos extra comprados o regalados hoy), con un techo de 10.
- Se serializa por (usuario, juego) con un advisory lock: dos INSERT en paralelo no pasan los dos.
- Como `challenge_attempts_allowed` no es ejecutable por `authenticated`, el chequeo vive en `_session_insert_check`, que es SECURITY DEFINER y solo mira `auth.uid()`.

**UPDATE del cliente:**
- `id`, `user_id`, `game_id`, `started_at`, `metadata.mode` y `metadata.difficulty` no se pueden cambiar.
- `ended_at` lo pone el servidor (`now()`).
- Una partida terminada queda congelada. Lo único que se acepta es `metadata.xpView`, igual que antes.
- **Nuevo:** si la partida se cierra más de 6 h después de empezada, queda como derrota (`result = 'loss'`, `lateClose = true`). Así no se puede "ganar" mañana una partida abandonada hoy.

El servidor y el SQL Editor no tienen estas restricciones (`current_user` ≠ anon/authenticated).

### RPCs

| RPC | Quién la usa | Qué hace |
|---|---|---|
| `claim_session_xp(session_id, base, meta)` | Cliente nuevo, **después** de cerrar la partida | Exige partida terminada y aplica todas las reglas. Devuelve `{ok, xp, base, mult, capped}` o `{ok:false, error}`, con `error` en `not_ended`, `too_fast`, `already_claimed`, `expired` o `no_session`. |
| `award_game_xp(slug, base, meta)` | Cliente viejo con `VITE_SERVER_ECONOMY=1` | Misma respuesta que antes. Usa `meta.session_id` si viene; si no, toma la última partida sin cobrar de ese juego (puede estar abierta). |
| `award_xp('correct_answer', monto, game_id, session_id)` | Cliente viejo sin el flag | Igual que la anterior. El monto viene ya multiplicado: el servidor lo divide por el multiplicador y aplica el tope base. |
| `award_xp` (otros motivos) | — | Sin cambios: desde el cliente solo se aceptan `correct_answer` y `level_up_bonus`. |

### Cambios en el cliente (zona juegos)

- `src/services/game-xp.js`: `awardXpBatch({ …, sessionId })` deja la XP **pendiente** y no cobra en el momento. `flushSessionXp(sessionId)` la cobra con `claim_session_xp`. Si la RPC no existe (todavía no se aplicó el SQL) o la partida no quedó cerrada, cae a la ruta vieja. Si el juego nunca cierra la partida, un timer de 20 s cobra igual.
- `src/services/game-modes.js`: `completeChallengeSession` llama a `flushSessionXp` justo después del UPDATE que cierra la partida. Los juegos ya esperan a que termine antes de leer el nivel nuevo, así que la animación de XP no cambia.
- Los 14 juegos de `src/pages/games/*` pasan `sessionId: this.sessionId` a `awardXpBatch`.
- `src/services/guest-play.js`: la vista previa de Fichas del invitado sigue la fórmula nueva del servidor.

### `xp_events.verified`

- Columna nueva con default `true`: lo histórico y todo lo que acredita el servidor queda verificado.
- Un trigger marca `false` las bienvenidas cuyos aciertos o grado declara el cliente (`guest_welcome`, `reto_welcome`, `career_mode`). Se acreditan igual, pero no cuentan en tableros competitivos.
- Sirve también para moderar: `UPDATE xp_events SET verified = false WHERE …` saca XP tramposa de eventos y liga sin borrarla del nivel.

## 2. Eventos semanales y 6. Liga semanal

- `_event_points`, `get_active_event`, `_league_week_xp` (la usan `join_week_league` y `close_league_week`) y `get_my_league` cuentan solo `xp_events.verified`.
- Las firmas y las respuestas no cambian.
- Como todo lo anterior a S1 queda `verified = true`, **nadie pierde los puntos de esta semana**.
- La XP de juego que entra después de S1 ya sale de partidas validadas (1).

## 3. Logros

`unlock_achievement(code, meta)` mantiene la firma y sigue devolviendo boolean. Ahora llama a `_achievement_check(uid, code)`, que devuelve `ok`, `no` o `unverifiable`:
- `no`: no se otorga.
- `ok`: se otorga como antes, con la XP una sola vez en la vida (+25 Fichas por el trigger). El tope pasa a 15 por día (antes 10 para todo).
- `unverifiable`: es un código que no tiene regla en SQL, por ejemplo uno nuevo que se agregue a `achievements` sin portar su regla. Se otorga **sin XP ni Fichas**, con un máximo de 2 por día y `metadata.verified = false`.

Reglas portadas a SQL. Leen `game_sessions` terminadas de modo desafío, normalizadas igual que `normalizeSessionRow`, y el día es el de Argentina:

| Logro | Condición en el servidor |
|---|---|
| first_win | Al menos 1 victoria |
| streak_5 / 10 / 15 | Una victoria con `maxStreak` ≥ N |
| hat_trick, daily_wins_5, daily_wins_10 | Un día con victorias en 3 / 5 / 10 juegos distintos |
| daily_wins_all | Un día con victorias en todos los juegos activos |
| grand_slam | Todos los juegos activos ganados dentro de 7 días |
| centurion | 100 victorias |
| guess_master | 20 victorias en guess-player |
| nationality_expert, position_guru | 50 aciertos sumados en ese juego |
| lucky_first | 10 partidas con `firstTryCorrect` o `attempts = 1` |
| perfectionist | Una victoria con `errors = 0` y algo respondido |
| comeback_king | Ganar un juego cuyo último resultado del día anterior fue derrota |
| daily_super_5x3 | 3 juegos con racha diaria actual ≥ 5 (misma regla que `fetchDailyWinStreak`) |
| daily_streak_N | `best_daily_streak` / `daily_streak` ≥ N (como en 05) |
| streak_dual_100 | 100 victorias en 2 juegos distintos (según su descripción; el chequeo viejo del cliente miraba otra cosa) |
| xp_multi_5k_3 | ≥ 5000 XP **verificada** en 3 juegos |
| social_butterfly | ≥ 10 conexiones aceptadas |
| chat_master | `direct_messages_sent_count` ≥ 100 |
| coleccionista | ≥ 7 sobres del día (`user_daily_claims`, kind `daily`) |
| Los 22 de achievements-new-1 | Mismas reglas que `evaluateNewAchievements`: nunca con 1 sola partida; los "de una partida" cuentan cualquier partida que no sea la primera |

Las 1320 combinaciones (usuario × logro) de una prueba al azar de 60 usuarios con 8.274 partidas dieron **0 diferencias** entre `achievement-rules.js` y el SQL.

**Límite (honesto).** Las reglas leen la metadata que escribe el cliente al cerrar la partida: resultado, aciertos, dificultad y racha.
- Lo que ya no se puede es inventar partidas: cada una es una fila real, limitada por día y juego, que se congela al terminar.
- Un cliente modificado todavía puede declarar "gané en Difícil sin errores" en una partida que sí jugó. Para cerrar eso del todo, cada juego tendría que validar sus respuestas en el servidor, lo que implica reescribir los 14 juegos (fuera de S1).
- Los logros de varios días (rachas, invicto, especialista, semana_primera…) siguen exigiendo esos días de verdad.

## 4. Granjas con cuentas nuevas

### `claim_referral`

| Regla | Valor |
|---|---|
| El referido tiene que ser una cuenta nueva | ≤ 7 días desde el alta (`account_too_old`). Corta los referidos cruzados entre cuentas viejas. |
| Sin referirse en cruz | A→B y B→A no vale (`mutual`). |
| Bienvenida del referido | 80 Fichas en el acto (como hoy). |
| Premio del referente (150 Fichas) | Queda **pendiente** (`referral_claims.status = 'pending'`) hasta que el referido juega de verdad: cuenta con ≥ 24 h y ≥ 3 desafíos terminados en ≥ 2 días distintos. |
| Tope por referente | 5 pagos por semana y 50 en total. Lo que pasa el tope sigue pendiente y se paga cuando hay cupo. |

- La liquidación la hace `_referral_try_settle`. Se dispara desde un trigger sobre `game_result_reports` (`report_game_result` inserta una fila por juego y día al terminar cada desafío) y desde el propio `claim_referral`.
- La respuesta suma `referrer_pending`. `get_referral_stats` suma `pending_count`.
- Lo que cambia para el usuario: el referente ve sus Fichas cuando su amigo juega dos días, no cuando se registra.

### `claim_guest_game_reward`

- Ventana de **72 h** desde el alta (antes 7 días).
- **Una vez por juego** en la vida de la cuenta (antes una por juego y por día).
- La XP es `min(aciertos × 10 + 50 si fue perfecto, 150, tope del juego)`. Las Fichas bajan a la mitad: `min(aciertos × 2 + 10 si fue perfecto, 30)`.
- Esa XP queda con `verified = false`: no suma en liga ni en eventos.
- Máximo por cuenta nueva: 14 × (150 XP + 30 F) ≈ 2.100 XP y 420 F. Antes eran ≈ 14.700 XP y 5.880 F.

## 5. Carreras

- `claim_daily_challenge`: la fila se lee con `FOR UPDATE` y el UPDATE filtra `claimed = false`. Si no actualizó nada devuelve `already_claimed` y no paga.
- `claim_progressive`: la fila de progreso se lee con `FOR UPDATE`. La segunda llamada en paralelo espera y ve el progreso ya descontado (`incomplete`).
- Ninguna de las dos necesita índices únicos nuevos: las PK ya existen.
- Además se les quitó `anon` (antes se podían ejecutar sin login).

## Decisiones de producto (valores conservadores, para revisar)

| Valor | Elegido | Dónde se cambia |
|---|---|---|
| Tope de XP por partida | Tabla de arriba (+15 % sobre el máximo) | `UPDATE game_xp_rules SET max_base_xp = … WHERE slug = …` |
| Duración mínima por partida | 2–10 s | `game_xp_rules.min_seconds` |
| Tope diario de XP de partidas | 8.000 base × plan | Constante `DAILY_BASE_CAP` en `_award_session_xp` |
| Ventana para cobrar una partida | 3 h | `CLAIM_WINDOW` |
| Cierre tardío = derrota | 6 h | `LATE_CLOSE` en `tg_game_sessions_guard` |
| Logros verificados por día | 15 | `unlock_achievement` |
| Logros sin regla por día | 2, sin XP | `unlock_achievement` |
| Referido: antigüedad máxima / actividad mínima | 7 días / 24 h + 3 desafíos en 2 días | `claim_referral`, `_referral_try_settle` |
| Referente: pagos | 5 por semana, 50 en total | `_referral_try_settle` |
| Invitado: ventana / Fichas | 72 h, una vez por juego, máx. 30 F | `claim_guest_game_reward` |

Un jugador real que juega los 14 juegos en Difícil y sin errores saca unos 8.250 XP base en el día: queda apenas por encima del tope diario (8.000), y solo si gana todo de forma perfecta.

## Cómo probar

### Local (lo que se hizo)

Se usó un Postgres 16 descartable en `/tmp/pg-s1` (puerto 5499), con un esquema mínimo que imita prod: `auth.uid()` leído de `request.jwt.claim.sub`, roles `anon`/`authenticated` y RLS de `game_sessions`. Encima se aplicaron 04, 05, 06, 07, eventos y liga, y después S1 01–04 **dos veces** (idempotencia). Los resultados:

- **XP:**
  - Sin partida da 0.
  - La segunda partida del día falla con 54000; con un intento extra comprado entra una más, y la siguiente vuelve a fallar.
  - `claim_session_xp` con la partida abierta da `not_ended`; con la partida recién cerrada da `too_fast`; si la partida se cerró a los 60 s y pide 99.999, acredita 1.000 (tope de guess-player). La segunda vez da `already_claimed`.
  - La ruta vieja con la partida abierta acredita 500 y la segunda vez nada.
  - PRO ×1,5 en who-is da 525.
  - Una sesión ajena da `no_session`.
  - Con 12 partidas en el día, la XP de partidas se queda en 8.000.
  - El motivo `daily_challenge` desde el cliente sigue rechazado.
- **game_sessions:**
  - `difficulty` y `mode` no cambian al cerrar.
  - Una partida terminada queda congelada salvo `xpView`.
  - El cierre a las 7 h queda como `loss`.
  - Dos INSERT en paralelo dejan una sola fila.
- **Eventos y liga:** 1.000 XP en un juego con bonus suman 2.000 puntos; con `verified = false` suman 0. `guest_welcome` queda `verified = false`.
- **Logros:**
  - first_win, hat_trick, perfectionist y comeback_king se otorgan.
  - centurion, daily_wins_5, invicto y social_butterfly no.
  - Los códigos sin regla: 2 sí, el tercero no, y ninguno paga XP.
  - La XP pagada por los otorgados es exactamente la suma de sus `points`.
- **Comparación con el cliente:** un script genera partidas al azar, las evalúa con `achievement-rules.js` y compara contra `_achievement_check`. Dio 0 diferencias en 1.320 casos.
- **Referidos:**
  - Una cuenta nueva da `ok` con `referrer_pending`; una cuenta de 30 días da `account_too_old`.
  - Después de 3 desafíos en 2 días y un `game_result_reports`, el referente cobra 150 y el reclamo pasa a `paid`.
- **Invitado:** el primero da `ok` (60 XP / 12 F); el mismo juego otra vez da `already_claimed`; 10/10 da 150 XP / 30 F; una cuenta vieja da `window_expired`.
- **Carreras:** dos `claim_daily_challenge` en paralelo dan una `ok` y otra `already_claimed`; dos `claim_progressive` dan una `ok` y otra `incomplete`. Se paga una sola vez.
- **Permisos:** las internas (`_award_session_xp`, `_achievement_check`, `_referral_try_settle`, `_ach_sessions`) no son ejecutables por anon ni authenticated. Las RPC nuevas sí lo son para authenticated y no para anon.

### En staging o en prod, después de aplicar (logueado con un usuario de prueba)

```js
await supabase.rpc('award_game_xp', { p_game_slug: 'guess-player', p_base_amount: 5000 })   // { ok: true, xp: 0 }
// Jugar una partida normal → en xp_events aparece 1 fila con session_id y meta.path = 'session'
await supabase.rpc('claim_session_xp', { p_session_id: '<esa sesión>', p_base_amount: 100 })  // already_claimed
await supabase.from('game_sessions').insert({ user_id: yo, game_id: G })                     // 2.ª del día → 54000
await supabase.rpc('unlock_achievement', { p_code: 'centurion' })                            // false si no tenés 100 victorias
```

Consultas útiles (en el SQL Editor):

```sql
-- Qué opina el servidor de cada logro para un usuario
SELECT a.code, public._achievement_check('<uid>', a.code) FROM public.achievements a WHERE a.active ORDER BY 1;
-- Logros ya otorgados que hoy no pasarían la regla (para revisar, no se tocan solos)
SELECT ua.user_id, a.code FROM public.user_achievements ua JOIN public.achievements a ON a.id = ua.achievement_id
 WHERE public._achievement_check(ua.user_id, a.code) = 'no';
-- XP de juego sospechosa previa a S1 (más que el tope de su juego en una sola fila)
SELECT e.user_id, g.slug, e.amount, e.created_at FROM public.xp_events e JOIN public.games g ON g.id = e.game_id
  JOIN public.game_xp_rules x ON x.slug = g.slug WHERE e.reason = 'correct_answer' AND e.amount > x.max_base_xp * 3;
-- Cobros por partida de hoy
SELECT path, count(*), sum(amount) FROM public.game_session_xp_claims WHERE created_at > now() - interval '1 day' GROUP BY 1;
```

## Pendiente o fuera de alcance

- `claim_reto_reward` y `claim_career_reward` siguen confiando en aciertos y grado (máximo 150 + 200 XP por día). Su XP ya no cuenta para liga ni eventos (`verified = false`).
- `report_game_result` sigue confiando en el `result` de la partida, pero ahora hay una sola partida por juego y día (más los extras pagos).
- `get_leaderboard` (ranking global, S0) suma toda la XP. Si se quiere, puede filtrar `verified` igual que la liga.
- `get_users_cosmetic_stats` sigue exponiendo `last_activity_date` (auditoría, sección c). Queda para S2/S3.
- Validar las respuestas de cada juego en el servidor implica reescribir los juegos. No entra en S1.
