<script setup>
// Contenido puro de la Política de Privacidad, sin chrome de página —
// se reusa tanto en /privacidad (página completa, necesaria como URL propia
// para Google OAuth consent screen y las fichas de App Store / Google Play)
// como en el popup de login/register.
// OJO: texto redactado sin abogado. Ver docs/relanzamiento/CUENTA-MODERACION.md
// ("Revisión legal pendiente") antes de publicar en las tiendas.
const MAIL = 'fernandezmalejo@gmail.com'
</script>

<template>
  <div class="mb-6 flex flex-col items-center text-center">
    <h1 class="text-2xl md:text-3xl font-bold text-white mb-2">Política de Privacidad</h1>
    <p class="text-slate-400 text-sm">Última actualización: 28 de noviembre de 2026</p>
  </div>

  <div class="space-y-6 text-slate-300 leading-relaxed">
    <div class="lg-card">
      <p>
        Esta Política explica qué datos recolecta <strong class="text-white">FULVO</strong> (la app para celular, la
        app de escritorio y la web fulvo.com.ar), para qué los usamos, con quién los compartimos y cómo podés
        ejercer tus derechos. FULVO la desarrolla y opera Alejo Martín Fernández, de forma independiente, desde
        Argentina. Para cualquier consulta escribinos a
        <a :href="`mailto:${MAIL}`" class="lg-link">{{ MAIL }}</a>.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">1. Qué datos recolectamos</h2>
      <ul class="lg-ul">
        <li><span class="lg-b">Cuenta:</span> email y contraseña (la contraseña la guarda cifrada nuestro proveedor de autenticación; nunca la vemos).</li>
        <li><span class="lg-b">Si entrás con Google:</span> email, nombre y foto de perfil de tu cuenta de Google, según lo que autorices.</li>
        <li><span class="lg-b">Perfil (opcional):</span> nombre para mostrar, biografía, nacionalidad, equipo y jugador favorito, avatar y redes que quieras mostrar.</li>
        <li><span class="lg-b">Juego:</span> XP, nivel, rachas, logros, resultados, monedas (Fichas y Balones), cosméticos, pase y estadísticas de uso.</li>
        <li><span class="lg-b">Social:</span> amigos, mensajes directos, desafíos, a quién bloqueaste y los reportes que hacés o que otros hacen sobre tus mensajes.</li>
        <li><span class="lg-b">Compras:</span> qué compraste, cuándo y el estado de tu suscripción. Los datos de la tarjeta los maneja la tienda o el procesador de pagos; nosotros nunca los vemos.</li>
        <li><span class="lg-b">Notificaciones push (si las aceptás):</span> un identificador del dispositivo para poder mandarte avisos.</li>
        <li><span class="lg-b">Anuncios con premio (si están activos):</span> ver la sección 5.</li>
        <li><span class="lg-b">Técnicos:</span> dirección IP, tipo de dispositivo y navegador, y registros de errores, que procesa nuestra infraestructura para funcionar y protegerse.</li>
      </ul>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">2. Para qué los usamos</h2>
      <ul class="lg-ul">
        <li>Crear tu cuenta, que inicies sesión y guardar tu progreso.</li>
        <li>Mostrar tu nombre, avatar y perfil en rankings, amigos y funciones sociales.</li>
        <li>Procesar compras y suscripciones y darte lo que compraste.</li>
        <li>Mandarte avisos que pediste (por ejemplo, que tu racha está por cortarse) y mails importantes de la cuenta.</li>
        <li>Cuidar la convivencia: filtrar insultos, revisar reportes y sancionar a quien rompa las reglas.</li>
        <li>Prevenir trampas y fraude, arreglar errores y mejorar la app.</li>
      </ul>
      <p class="mt-3">No vendemos tus datos. No los usamos para publicidad personalizada fuera de lo explicado en la sección 5.</p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">3. Mensajes y moderación</h2>
      <ul class="lg-ul">
        <li>Los mensajes directos los ven sólo vos y la otra persona, y se borran solos a las <span class="lg-b">48 horas</span>.</li>
        <li>Un filtro automático tapa insultos con "****" y frena mensajes con odio, amenazas o que inciten a lastimarse.</li>
        <li>Si reportás un mensaje, guardamos una copia del texto para poder revisarlo aunque el mensaje original se borre. La persona reportada no se entera de quién la reportó.</li>
        <li>Los reportes cerrados se borran al año.</li>
      </ul>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">4. Notificaciones push</h2>
      <p>
        Te pedimos permiso antes de mandarte notificaciones. Podés desactivarlas cuando quieras desde los ajustes
        de tu celular. Para enviarlas usamos los servicios de Apple (APNs) y de Google (Firebase Cloud Messaging).
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">5. Anuncios con premio</h2>
      <p>
        Si están activados, FULVO puede ofrecerte ver un anuncio a cambio de un premio (por ejemplo, un intento
        extra). Son <span class="lg-b">siempre opcionales</span>: sólo se muestran si tocás "Ver anuncio", nunca se
        fuerzan, y quienes tienen PRO o Legend no ven anuncios. El proveedor de anuncios (Google AdMob) puede usar
        identificadores del dispositivo para mostrar el anuncio y medirlo. En iPhone, si hiciera falta seguimiento
        entre apps, te lo preguntamos antes y podés decir que no. En Android podés reiniciar o borrar tu ID de
        publicidad desde los ajustes del celular.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">6. Con quién compartimos datos</h2>
      <p class="mb-3">Sólo con los proveedores que necesitamos para que FULVO funcione, y sólo lo necesario:</p>
      <ul class="lg-ul">
        <li><span class="lg-b">Supabase</span>: base de datos, autenticación y archivos.</li>
        <li><span class="lg-b">Vercel</span>: hosting de la web.</li>
        <li><span class="lg-b">Google</span>: inicio de sesión con Google, Google Play, notificaciones (Firebase) y anuncios (AdMob), si los usás.</li>
        <li><span class="lg-b">Apple</span>: App Store y notificaciones en iPhone.</li>
        <li><span class="lg-b">Procesadores de pago</span> (Mercado Pago, Stripe) y, si se usa, un servicio para validar compras de las tiendas (RevenueCat).</li>
      </ul>
      <p class="mt-3">Algunos de estos proveedores guardan datos fuera de Argentina (por ejemplo, en Estados Unidos), con medidas de seguridad propias.</p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">7. Almacenamiento en tu dispositivo</h2>
      <p>
        Guardamos en tu dispositivo (almacenamiento local) la sesión iniciada y algunas preferencias, como el
        sonido o el progreso de juegos sin cuenta. No usamos cookies de publicidad de terceros en la web.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">8. Cuánto tiempo guardamos los datos</h2>
      <ul class="lg-ul">
        <li>Mientras tengas la cuenta, guardamos tu perfil y tu progreso.</li>
        <li>Mensajes directos: 48 horas. Reportes cerrados: 1 año.</li>
        <li>Registros de pagos: el plazo que exija la ley (facturación e impuestos).</li>
        <li>Copias de seguridad: se pisan solas en hasta 30 días.</li>
      </ul>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">9. Borrar tu cuenta</h2>
      <p>
        Podés borrar tu cuenta cuando quieras desde la app: <span class="lg-b">Ajustes → Borrar mi cuenta</span>.
        Se borran tu perfil, progreso, monedas, cosméticos, amigos y mensajes, y se cierra tu sesión. Si no podés
        entrar a la app, seguí los pasos de
        <RouterLink to="/borrar-cuenta" class="lg-link">fulvo.com.ar/borrar-cuenta</RouterLink>.
        Si te suscribiste desde el App Store o Google Play, cancelá la suscripción en la tienda: borrar la cuenta no
        frena esos cobros.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">10. Tus derechos</h2>
      <p>
        Podés pedirnos acceder a tus datos, corregirlos, borrarlos o recibir una copia, escribiendo a
        <a :href="`mailto:${MAIL}`" class="lg-link">{{ MAIL }}</a>. Te respondemos dentro de los plazos de la Ley
        25.326 de Protección de Datos Personales. Si no quedás conforme, podés reclamar ante la Agencia de Acceso a
        la Información Pública (AAIP), la autoridad de control en Argentina.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">11. Edad mínima</h2>
      <p>
        Para usar FULVO tenés que tener <span class="lg-b">13 años o más</span>. Si tenés entre 13 y 18, necesitás
        permiso de tu madre, padre o tutor, sobre todo para hacer compras. Si sabés que un menor de 13 nos dio
        datos, escribinos y los borramos.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">12. Seguridad</h2>
      <p>
        Usamos conexiones cifradas, control de acceso por usuario en la base de datos y proveedores con buenas
        prácticas de seguridad. Ningún sistema es 100% seguro: si detectamos un problema que te afecte, te avisamos.
      </p>
    </div>

    <div class="lg-card">
      <h2 class="lg-h2">13. Cambios a esta política</h2>
      <p>
        Si cambiamos algo importante, te avisamos dentro de la app antes de que entre en vigencia. La fecha de la
        última actualización está arriba de todo.
      </p>
    </div>

    <div class="rounded-2xl border border-cyan-400/30 bg-gradient-to-br from-cyan-500/10 to-blue-500/10 backdrop-blur-sm p-6 md:p-8 text-center">
      <p class="text-slate-300">¿Preguntas sobre tus datos?</p>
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
