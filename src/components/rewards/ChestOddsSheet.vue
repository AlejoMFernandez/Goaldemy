<script setup>
/**
 * "VER PROBABILIDADES" del cofre: tabla por rareza, garantía y qué pasa con los
 * duplicados. Los números vienen de get_chest_info() (o de los valores por
 * defecto, que son los mismos que chest_config).
 */
import { computed } from 'vue'
import { RARITY, RARITY_KEYS } from '../../services/rarity'
import CurrencyIcon from '../shop/CurrencyIcon.vue'

const props = defineProps({ info: { type: Object, required: true } })
defineEmits(['close'])

const LABEL = { common: 'Común', rare: 'Rara', epic: 'Épica', legendary: 'Legendaria' }
const nf = (n) => new Intl.NumberFormat('es-AR').format(n || 0)
const pct = (n) => String(Number(n) || 0).replace('.', ',') + ' %'
const rows = computed(() => RARITY_KEYS.map(k => ({
  key: k, label: LABEL[k], color: RARITY[k].c,
  odds: props.info.odds?.[k] ?? 0,
  dup: props.info.duplicate_fichas?.[k] ?? 0,
  pool: props.info.pool?.[k] ?? null,
})))
const left = computed(() => Math.max(1, (props.info.pity_at || 30) - (props.info.since_legendary || 0)))
</script>

<template>
  <Teleport to="body">
    <div class="cos-bg" @click.self="$emit('close')">
      <div class="cos" role="dialog" aria-modal="true" aria-labelledby="cos-h">
        <span class="cos-grab" aria-hidden="true"></span>
        <h2 id="cos-h" class="m-0 font-display font-bold text-xl text-white">Probabilidades del cofre</h2>
        <p class="m-0 mt-1 text-[13px] text-slate-400">Cada cofre trae 1 pieza del vestuario. El sorteo lo hace el servidor.</p>

        <table class="cos-t">
          <thead><tr><th scope="col">Rareza</th><th scope="col">Chance</th><th scope="col">Si es repetida</th></tr></thead>
          <tbody>
            <tr v-for="r in rows" :key="r.key">
              <th scope="row"><span class="cos-rh"><span class="cos-dot" :style="{ background: r.color, boxShadow: `0 0 8px ${r.color}` }"></span><span :style="{ color: r.color }">{{ r.label }}</span><span v-if="r.pool != null" class="cos-pool">{{ r.pool }} piezas</span></span></th>
              <td class="tabular-nums font-bold text-white">{{ pct(r.odds) }}</td>
              <td><span class="inline-flex items-center gap-1 text-emerald-200 font-bold tabular-nums"><CurrencyIcon type="fichas" :size="13" />{{ nf(r.dup) }}</span></td>
            </tr>
          </tbody>
        </table>

        <div class="cos-pity">
          <strong class="text-amber-200">Garantía legendaria</strong>
          <span>Si abrís {{ info.pity_at || 30 }} cofres seguidos sin legendaria, el n.° {{ info.pity_at || 30 }} es legendaria sí o sí.</span>
          <span v-if="info.available" class="text-white">Te faltan <b class="tabular-nums">{{ left }}</b> {{ left === 1 ? 'cofre' : 'cofres' }} como máximo.</span>
        </div>
        <ul class="cos-notes">
          <li>Dentro de cada rareza, todas las piezas tienen la misma chance.</li>
          <li>Si te toca una pieza que ya tenés, se convierte en Fichas.</li>
          <li>El cofre no trae piezas PRO ni exclusivas de logros, liga o eventos.</li>
        </ul>
        <button type="button" class="cos-ok" @click="$emit('close')">ENTENDIDO</button>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.cos-bg { position: fixed; inset: 0; z-index: 63; background: rgba(2,6,23,0.72); display: flex; align-items: flex-end; justify-content: center; }
.cos {
  width: 100%; max-width: 480px; max-height: 90vh; overflow-y: auto; border-radius: 24px 24px 0 0;
  padding: 10px 18px calc(env(safe-area-inset-bottom, 0px) + 18px); background: #0b1220; border: 1px solid rgba(255,255,255,0.1);
  animation: cos-in .28s cubic-bezier(.2,.9,.3,1) both;
}
@media (min-width: 640px) { .cos-bg { align-items: center; } .cos { border-radius: 24px; } }
.cos-grab { display: block; width: 40px; height: 4px; border-radius: 99px; background: rgba(255,255,255,0.2); margin: 0 auto 12px; }
.cos-t { width: 100%; margin-top: 14px; border-collapse: separate; border-spacing: 0 6px; font-size: 13px; }
.cos-t thead th { text-align: left; font-size: 10.5px; font-weight: 800; letter-spacing: .8px; text-transform: uppercase; color: #64748b; padding: 0 8px; }
.cos-t tbody th, .cos-t td { background: rgba(255,255,255,0.04); padding: 10px 8px; text-align: left; vertical-align: middle; }
.cos-t tbody th { border-radius: 12px 0 0 12px; font-weight: 800; }
.cos-rh { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.cos-t td:last-child { border-radius: 0 12px 12px 0; }
.cos-dot { width: 10px; height: 10px; border-radius: 3px; transform: rotate(45deg); flex-shrink: 0; }
.cos-pool { font-size: 10.5px; font-weight: 600; color: #64748b; }
.cos-pity { margin-top: 10px; padding: 12px; border-radius: 14px; display: flex; flex-direction: column; gap: 3px; font-size: 13px; color: #cbd5e1; background: rgba(251,191,36,0.08); border: 1px solid rgba(251,191,36,0.3); }
.cos-notes { margin: 10px 0 0; padding-left: 18px; list-style: disc; display: flex; flex-direction: column; gap: 4px; font-size: 12.5px; color: #94a3b8; }
.cos-ok { margin-top: 16px; width: 100%; min-height: 48px; border-radius: 14px; background: linear-gradient(180deg, #fcd34d, #f59e0b); box-shadow: 0 3px 0 #b45309; color: #1c1206; font-family: var(--font-shout); font-weight: 800; font-size: 20px; }
@keyframes cos-in { from { transform: translateY(40px); opacity: 0; } to { transform: none; opacity: 1; } }
@media (prefers-reduced-motion: reduce) { .cos { animation: none; } }
</style>
