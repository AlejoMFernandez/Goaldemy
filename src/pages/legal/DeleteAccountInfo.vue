<script setup>
/**
 * /borrar-cuenta — página PÚBLICA para pedir el borrado de la cuenta.
 * Google Play la exige (Data safety → "URL para solicitar la eliminación de la
 * cuenta"): tiene que nombrar la app y al desarrollador, explicar los pasos,
 * qué se borra, qué se guarda y por cuánto. Con ?listo=1 es la pantalla final
 * después de borrar la cuenta desde la app.
 */
import { computed } from 'vue'
import { useRoute } from 'vue-router'
import FulvoLogo from '../../components/FulvoLogo.vue'
import { SUPPORT_EMAIL, STORE_SUBSCRIPTION_LINKS } from '../../services/account'

const route = useRoute()
const done = computed(() => route.query.listo === '1')
const mailto = `mailto:${SUPPORT_EMAIL}?subject=${encodeURIComponent('Borrar mi cuenta de FULVO')}&body=${encodeURIComponent('Hola, quiero borrar mi cuenta de FULVO. Mi email de la cuenta es: ')}`
</script>

<template>
  <section class="relative min-h-screen overflow-hidden">
    <div aria-hidden="true" class="aurora-root"><div class="accent"></div></div>

    <div class="relative z-10 max-w-2xl mx-auto px-5 pb-16" style="padding-bottom: calc(4rem + env(safe-area-inset-bottom, 0px))">
      <div class="mb-6 flex flex-col items-center text-center">
        <FulvoLogo variant="icon" size="lg" class="mb-4" />
      </div>

      <!-- Pantalla final después de borrar -->
      <div v-if="done" class="rounded-2xl border border-emerald-400/30 bg-emerald-500/10 p-6 text-center" role="status">
        <div class="mx-auto mb-3 grid h-14 w-14 place-items-center rounded-full bg-emerald-500/15 text-emerald-300" aria-hidden="true">
          <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12l5 5 9-10"/></svg>
        </div>
        <h1 class="text-2xl font-bold text-white mb-2">Tu cuenta se borró</h1>
        <p class="text-slate-300 leading-relaxed">Borramos tu perfil, tu progreso, tus monedas y tus mensajes. Gracias por haber jugado a FULVO.</p>
        <p class="text-slate-400 text-sm mt-3 leading-relaxed">Si tenías un plan desde el App Store o Google Play, acordate de cancelarlo en la tienda.</p>
        <RouterLink to="/" class="mt-5 inline-flex min-h-[48px] items-center justify-center rounded-xl bg-gradient-to-r from-emerald-500 to-cyan-500 px-6 font-semibold text-white">Volver al inicio</RouterLink>
      </div>

      <template v-else>
        <div class="mb-6 text-center">
          <h1 class="text-2xl md:text-3xl font-bold text-white mb-2">Borrar tu cuenta de FULVO</h1>
          <p class="text-slate-400 text-sm">FULVO · app de juegos de fútbol desarrollada por Alejo Martín Fernández (Argentina)</p>
        </div>

        <div class="space-y-5 text-slate-300 leading-relaxed">
          <div class="rounded-2xl border border-white/10 bg-slate-900/70 p-5 md:p-7">
            <h2 class="text-lg font-bold text-white mb-3">Desde la app (lo más rápido)</h2>
            <ol class="space-y-2 list-decimal list-inside">
              <li>Abrí FULVO e iniciá sesión.</li>
              <li>Tocá tu avatar arriba a la derecha para abrir <strong class="text-white">Ajustes</strong>.</li>
              <li>Bajá hasta el final y tocá <strong class="text-white">Borrar mi cuenta</strong>.</li>
              <li>Leé qué se borra, escribí <strong class="text-red-300">BORRAR</strong> y confirmá.</li>
            </ol>
            <p class="mt-3">La cuenta se borra en el momento y se cierra tu sesión.</p>
          </div>

          <div class="rounded-2xl border border-white/10 bg-slate-900/70 p-5 md:p-7">
            <h2 class="text-lg font-bold text-white mb-3">Sin la app</h2>
            <p>Mandanos un mail <strong class="text-white">desde el email de tu cuenta</strong> a
              <a :href="mailto" class="text-cyan-400 underline underline-offset-2">{{ SUPPORT_EMAIL }}</a>
              con el asunto "Borrar mi cuenta de FULVO". Verificamos que la cuenta sea tuya y la borramos dentro de los 30 días (normalmente mucho antes). Te avisamos por mail cuando esté hecho.</p>
          </div>

          <div class="rounded-2xl border border-white/10 bg-slate-900/70 p-5 md:p-7">
            <h2 class="text-lg font-bold text-white mb-3">Qué se borra</h2>
            <ul class="space-y-2 list-disc list-inside">
              <li>Tu cuenta de acceso (email, inicio de sesión con Google) y tu perfil público.</li>
              <li>Tu progreso: XP, nivel, rangos, rachas, logros, partidas, pase y misiones.</li>
              <li>Tu vestuario y colecciones, y tus Fichas y Balones (los Balones comprados no se reembolsan).</li>
              <li>Tus amigos, mensajes directos, bloqueos, reportes que hiciste y tus avisos de notificaciones.</li>
              <li>Las imágenes que hayas subido (por ejemplo, capturas de un reporte de error).</li>
            </ul>
          </div>

          <div class="rounded-2xl border border-white/10 bg-slate-900/70 p-5 md:p-7">
            <h2 class="text-lg font-bold text-white mb-3">Qué se guarda y por cuánto</h2>
            <ul class="space-y-2 list-disc list-inside">
              <li><span class="text-white font-semibold">Registros de pagos:</span> los que exija la ley (facturación e impuestos), sin tus datos de juego, por el plazo legal.</li>
              <li><span class="text-white font-semibold">Reportes que otros hicieron sobre tus mensajes:</span> quedan sin tu nombre, con la copia del mensaje reportado, hasta 1 año, para poder cumplir las reglas de convivencia.</li>
              <li><span class="text-white font-semibold">Copias de seguridad:</span> se pisan solas en hasta 30 días.</li>
            </ul>
          </div>

          <div class="rounded-2xl border border-amber-400/30 bg-amber-500/10 p-5 md:p-7">
            <h2 class="text-lg font-bold text-white mb-2">Suscripciones</h2>
            <p>Si pagaste PRO o Legend desde la web, la cancelamos cuando borrás la cuenta. Si te suscribiste desde una tienda, <strong class="text-white">cancelala vos en la tienda</strong>: borrar la cuenta no frena esos cobros.</p>
            <div class="mt-3 grid grid-cols-1 sm:grid-cols-2 gap-2">
              <a :href="STORE_SUBSCRIPTION_LINKS.apple" target="_blank" rel="noopener" class="min-h-[44px] rounded-xl border border-white/15 flex items-center justify-center text-sm font-semibold text-white">App Store</a>
              <a :href="STORE_SUBSCRIPTION_LINKS.google" target="_blank" rel="noopener" class="min-h-[44px] rounded-xl border border-white/15 flex items-center justify-center text-sm font-semibold text-white">Google Play</a>
            </div>
          </div>

          <p class="text-center text-sm text-slate-500">Más info en la <RouterLink to="/privacidad" class="underline underline-offset-2 text-slate-300">Política de privacidad</RouterLink>.</p>
        </div>
      </template>
    </div>
  </section>
</template>
