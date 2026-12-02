<script setup>
/**
 * Cómo se va a ver un cosmético en TU perfil (escenas de desbloqueo):
 *  · banner → el banner a lo ancho, con tu avatar y tu nombre encima
 *  · borde  → tu ícono actual dentro del borde nuevo
 *  · ícono  → el ícono nuevo dentro de tu borde actual
 *  · título → tu nombre con el título debajo
 * Para lo que no es cosmético (rango, juego…) cae en PrizeCard.
 */
import { computed } from 'vue'
import BannerScene from '../common/BannerScene.vue'
import UserAvatar from '../common/UserAvatar.vue'
import CosmeticTitle from './CosmeticTitle.vue'
import PrizeCard from './PrizeCard.vue'
import { shellState } from '@/components/shell/shell-state'

const props = defineProps({
  prize: { type: Object, required: true },
  // Lado del avatar (borde/ícono) en px; el banner ocupa todo el ancho disponible
  avatar: { type: Number, default: 96 },
})

const kind = computed(() => props.prize?.kind || 'icon')
const key = computed(() => props.prize?.styleKey || props.prize?.iconKey || '')
const eq = computed(() => shellState.equipped || {})
const name = computed(() => shellState.user?.display_name || 'Vos')
const initial = computed(() => (name.value || '?').trim().charAt(0).toUpperCase() || '?')
const level = computed(() => Number(shellState.stats?.level) || null)
const streak = computed(() => Number(shellState.stats?.streak) || 0)
</script>

<template>
  <div class="cpv" :class="'k-' + kind">
    <!-- BANNER: a lo ancho, como encabezado del perfil -->
    <div v-if="kind === 'banner'" class="cpv-banner">
      <BannerScene class="cpv-bs" :style-key="key" :animate="true" />
      <div class="cpv-bn-who">
        <UserAvatar :size="Math.round(avatar * 0.62)" :frame-key="eq.frameKey || 'none'" :frame-premium="!!eq.framePremium"
          :icon-glyph="eq.iconGlyph || ''" :icon-bg="eq.iconBg || 'emerald'" :avatar-url="shellState.user?.avatar_url || ''"
          :initial="initial" :level="level" :streak="streak" />
        <span class="cpv-bn-name">{{ name }}</span>
      </div>
    </div>

    <!-- BORDE: tu ícono adentro del borde nuevo -->
    <UserAvatar v-else-if="kind === 'frame'" :size="avatar" :frame-key="key"
      :icon-glyph="eq.iconGlyph || ''" :icon-bg="eq.iconBg || 'emerald'" :avatar-url="shellState.user?.avatar_url || ''"
      :initial="initial" :level="level" :streak="streak" />

    <!-- ÍCONO: el ícono nuevo adentro de tu borde -->
    <UserAvatar v-else-if="kind === 'icon'" :size="avatar" :frame-key="eq.frameKey || 'none'" :frame-premium="!!eq.framePremium"
      :icon-glyph="key" :level="level" :streak="streak" />

    <!-- TÍTULO: tu nombre + el título -->
    <div v-else-if="kind === 'title'" class="cpv-title">
      <span class="cpv-tt-name">{{ name }}</span>
      <CosmeticTitle :text="prize.name" :rarity="prize.rarity || 'common'" :size="Math.max(11, Math.round(avatar / 7))" />
    </div>

    <PrizeCard v-else :prize="prize" :size="avatar" />
  </div>
</template>

<style scoped>
.cpv { display: grid; place-items: center; width: 100%; }
.cpv-banner { position: relative; width: 100%; aspect-ratio: 300 / 120; border-radius: 14px; overflow: hidden; box-shadow: inset 0 0 0 1px rgba(255, 255, 255, .12); }
.cpv-bs { position: absolute; inset: 0; }
.cpv-bn-who { position: absolute; left: 7%; bottom: 10%; display: flex; align-items: center; gap: 10px; min-width: 0; max-width: 86%; }
.cpv-bn-name { font-family: var(--font-bug); font-weight: 800; font-size: 17px; color: #fff; text-shadow: 0 1px 3px rgba(0, 0, 0, .9); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.cpv-title { display: flex; flex-direction: column; align-items: center; gap: 6px; padding: 12px 10px; }
.cpv-tt-name { font-family: var(--font-bug); font-weight: 800; font-size: 20px; color: #fff; }
</style>
