<script setup>
// Contenido puro de los Términos, sin chrome de página (logo/fondo aurora) —
// se reusa tanto en /terminos (página completa, necesaria como URL propia
// para Google OAuth consent screen y las tiendas) como en el popup de login/register.
// OJO: texto redactado sin abogado. Ver docs/relanzamiento/CUENTA-MODERACION.md
// ("Revisión legal pendiente") antes de publicar en las tiendas.
const MAIL = 'fernandezmalejo@gmail.com'
</script>

<template>
  <div class="mb-6 flex flex-col items-center text-center">
    <h1 class="text-2xl md:text-3xl font-bold text-white mb-2">Condiciones del Servicio</h1>
    <p class="text-slate-400 text-sm">Última actualización: 28 de noviembre de 2026</p>
  </div>

  <div class="space-y-6 text-slate-300 leading-relaxed">
    <div class="lg-card">
      <p>
        Estas Condiciones rigen el uso de <strong class="text-white">FULVO</strong>, una app de juegos de
        conocimiento futbolero para celular, escritorio y web, desarrollada y operada por Alejo Martín Fernández
        desde Argentina. Al crear una cuenta o usar la app, aceptás estas Condiciones y la
        <RouterLink to="/privacidad" class="lg-link">Política de Privacidad</RouterLink>.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">1. Tu cuenta</h2>
      <ul class="lg-ul">
        <li>Tenés que tener <span class="lg-b">13 años o más</span>. Si sos menor de 18, necesitás permiso de tu madre, padre o tutor, que además es responsable de las compras que hagas.</li>
        <li>Podés entrar con email o con tu cuenta de Google. Cuidá tu contraseña: sos responsable de lo que pase en tu cuenta.</li>
        <li>Una cuenta por persona. Los datos que nos des tienen que ser reales.</li>
      </ul>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">2. Reglas de convivencia</h2>
      <p class="mb-3">FULVO es para disfrutar del fútbol con buena onda. En el chat, el perfil y cualquier parte de la app <span class="lg-b">no se permite</span>:</p>
      <ul class="lg-ul">
        <li>Insultar, acosar, amenazar o humillar a otras personas.</li>
        <li>Discriminar por nacionalidad, origen, color de piel, religión, género, orientación sexual, discapacidad o cualquier otro motivo. Tampoco cánticos ni frases discriminatorias.</li>
        <li>Mandar contenido sexual, violento o que incite a lastimarse.</li>
        <li>Hacer spam, estafas, vender cuentas o pedir datos personales o de pago.</li>
        <li>Hacerte pasar por otra persona, jugador, club o por el equipo de FULVO.</li>
        <li>Usar bots, scripts, trucos o errores del sistema para ganar XP, monedas, rankings o premios; o crear varias cuentas para eso.</li>
        <li>Intentar entrar a cuentas ajenas o a la infraestructura del servicio.</li>
      </ul>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">3. Moderación</h2>
      <ul class="lg-ul">
        <li>Un filtro automático tapa insultos y frena mensajes con odio o amenazas.</li>
        <li>Podés <span class="lg-b">reportar</span> un mensaje o a un usuario y <span class="lg-b">bloquear</span> a quien quieras: no te va a poder escribir y no vas a ver sus mensajes. Los bloqueados se manejan desde Ajustes.</li>
        <li>Revisamos los reportes lo antes posible (apuntamos a menos de 24 horas). Si algo rompe estas reglas, podemos ocultar el contenido, sacar premios mal obtenidos, suspender o borrar la cuenta, según la gravedad.</li>
        <li>Si creés que te sancionamos por error, escribinos a <a :href="`mailto:${MAIL}`" class="lg-link">{{ MAIL }}</a>.</li>
      </ul>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">4. Lo que publicás</h2>
      <p>
        Lo que escribís o subís (mensajes, nombre, biografía, avatar) es tuyo y sos responsable. Nos das permiso para
        guardarlo y mostrarlo dentro de FULVO sólo para que la app funcione. Podemos sacar contenido que rompa estas
        Condiciones.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">5. Monedas y compras dentro de la app</h2>
      <ul class="lg-ul">
        <li>Hay dos monedas virtuales: <span class="lg-b">Fichas</span> (se ganan jugando) y <span class="lg-b">Balones</span> (se pueden comprar con plata real o ganar en la app).</li>
        <li>Las monedas, cosméticos y demás contenido virtual son una <span class="lg-b">licencia de uso</span> dentro de FULVO: no son plata, no tienen valor fuera de la app, no se pueden cambiar por dinero ni transferir a otra cuenta.</li>
        <li>Las compras son definitivas y no se reembolsan, salvo cuando la ley o la política de la tienda donde compraste digan otra cosa. Si borrás la cuenta, perdés lo que tenías, incluidos los Balones comprados.</li>
        <li>Los cofres muestran antes de abrirlos las probabilidades de cada rareza.</li>
        <li>En el App Store y Google Play, el cobro y los reembolsos los maneja la tienda, con sus propias reglas. En la web, el pago lo procesan Mercado Pago o Stripe.</li>
        <li>Si sos consumidor en Argentina, tenés los derechos de la Ley 24.240 de Defensa del Consumidor, incluido el de arrepentirte de una compra hecha a distancia dentro de los 10 días, escribiéndonos a <a :href="`mailto:${MAIL}`" class="lg-link">{{ MAIL }}</a>.</li>
        <li>Podemos cambiar precios y contenido de la tienda. Lo que ya compraste no cambia.</li>
      </ul>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">6. Suscripciones PRO y Legend</h2>
      <ul class="lg-ul">
        <li>Son opcionales, mensuales o anuales, y dan beneficios dentro de la app (más XP, intentos extra, protectores de racha, sin anuncios, etc.). El precio y la duración se muestran antes de pagar.</li>
        <li><span class="lg-b">Se renuevan solas</span> al final de cada período y se cobran a la cuenta de la tienda (o al medio de pago, en la web), salvo que las canceles <span class="lg-b">al menos 24 horas antes</span> de que termine el período.</li>
        <li><span class="lg-b">Cómo cancelar:</span> en iPhone, Ajustes → tu nombre → Suscripciones; en Android, Google Play → Pagos y suscripciones → Suscripciones; en la web, desde la app o escribiéndonos. Borrar la app o la cuenta no cancela una suscripción de tienda.</li>
        <li>Si cancelás, seguís teniendo los beneficios hasta el final del período que ya pagaste. No se devuelve la parte no usada, salvo lo que diga la ley o la tienda.</li>
        <li>Si hay una prueba gratis, al terminar se cobra el plan salvo que la canceles antes.</li>
        <li>Si cambia el precio de tu suscripción, te avisamos antes, y la tienda te puede pedir que lo aceptes.</li>
      </ul>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">7. Anuncios con premio</h2>
      <p>
        Si están activados, podés ver un anuncio a cambio de un premio. Son siempre opcionales, nunca se fuerzan, y
        PRO y Legend no ven anuncios. El premio se da sólo si el anuncio se vio completo. Podemos apagar los
        anuncios o cambiar sus premios en cualquier momento.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">8. Notificaciones</h2>
      <p>
        Si las aceptás, te podemos mandar notificaciones push (rachas, desafíos, mensajes, novedades). Las apagás
        cuando quieras desde los ajustes del celular. Los mails de seguridad de la cuenta no se pueden desactivar.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">9. Borrar la cuenta</h2>
      <p>
        Podés borrar tu cuenta cuando quieras desde <span class="lg-b">Ajustes → Borrar mi cuenta</span>, o siguiendo
        los pasos de <RouterLink to="/borrar-cuenta" class="lg-link">fulvo.com.ar/borrar-cuenta</RouterLink>. Es
        definitivo: perdés progreso, logros, monedas y cosméticos. También podemos cerrar cuentas que rompan estas
        Condiciones.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">10. Contenido de fútbol y propiedad intelectual</h2>
      <p>
        La marca FULVO, el diseño, el código y los contenidos propios son de su desarrollador. Los nombres de
        jugadores, equipos y competiciones se usan sólo para identificar datos públicos dentro de la trivia.
        FULVO no está afiliada, patrocinada ni aprobada por ningún club, liga, federación ni jugador.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">11. Disponibilidad y responsabilidad</h2>
      <p>
        Hacemos lo posible para que FULVO funcione bien, pero se ofrece "tal cual" y puede tener cortes o errores.
        Podemos agregar, cambiar o sacar funciones. En la medida que la ley lo permita, no respondemos por daños
        indirectos, como pérdida de progreso por fallas técnicas. Nada de esto limita los derechos que te da la ley
        como consumidor.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">12. Cambios a estas Condiciones</h2>
      <p>
        Si cambiamos algo importante, te avisamos en la app antes de que rija. Si seguís usando FULVO después,
        aceptás las nuevas Condiciones; si no estás de acuerdo, podés borrar tu cuenta.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">13. Ley aplicable</h2>
      <p>
        Estas Condiciones se rigen por las leyes de la República Argentina. Si sos consumidor, podés reclamar ante
        los tribunales de tu domicilio.
      </p>
    </div>

    <div class="rounded-2xl border border-cyan-400/30 bg-gradient-to-br from-cyan-500/10 to-blue-500/10 backdrop-blur-sm p-6 md:p-8 text-center">
      <p class="text-slate-300">¿Dudas sobre estas condiciones?</p>
      <a :href="`mailto:${MAIL}`" class="inline-flex mt-2 min-h-[44px] items-center gap-2 rounded-xl bg-gradient-to-r from-emerald-500 to-cyan-500 px-6 py-2.5 font-semibold text-white transition hover:shadow-lg hover:shadow-emerald-500/50">
        {{ MAIL }}
      </a>
    </div>
  </div>
</template>

<style scoped>
.lg-card { border-radius: 1rem; border: 1px solid rgba(255,255,255,0.1); background: linear-gradient(to bottom right, rgba(15,23,42,0.8), rgba(30,41,59,0.6)); padding: 1.5rem; }
@media (min-width: 768px) { .lg-card { padding: 2rem; } }
.lg-h2 { font-size: 1.25rem; font-weight: 700; color: #fff; margin-bottom: .75rem; }
.lg-ul { list-style: disc inside; display: flex; flex-direction: column; gap: .6rem; }
.lg-b { color: #fff; font-weight: 600; }
.lg-link { color: #22d3ee; text-decoration: underline; text-underline-offset: 2px; overflow-wrap: anywhere; }
</style>
