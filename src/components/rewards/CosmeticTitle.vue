<script setup>
/**
 * Título equipado, chiquito, para filas (ranking, liga, evento, mensajes).
 * Usa el mismo tratamiento por rareza que el resto de la app (titleClass / .ttl-*).
 * Si no hay título, no dibuja nada.
 */
import { computed } from 'vue'
import { titleClass } from '../../services/cosmetics'

const props = defineProps({
  text: { type: String, default: '' },
  rarity: { type: String, default: 'common' },
  premium: { type: Boolean, default: false },
  size: { type: Number, default: 10 },
})
const cls = computed(() => titleClass(props.rarity, props.premium))
</script>

<template>
  <span v-if="text" :class="[cls, 'ttl-sm cos-title']" :style="{ fontSize: size + 'px' }">{{ text }}</span>
</template>

<style scoped>
.cos-title { display: inline-flex; max-width: 100%; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; vertical-align: middle; }
</style>
