<script setup lang="ts">
import { computed, defineAsyncComponent } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import ConsoleLayout from '@/components/layout/ConsoleLayout.vue'
const route = useRoute(), router = useRouter()
const SpatialView = defineAsyncComponent(() => import('./SituationalAwarenessView.vue'))
const HeatmapView = defineAsyncComponent(() => import('./SignalHeatmapView.vue'))
const selected = computed(() => route.query.view === 'heatmap' ? 'heatmap' : '3d')
function select(view: string) { void router.replace({ query: { ...route.query, view } }) }
</script>
<template>
  <ConsoleLayout title="态势感知" eyebrow="ELECTROMAGNETIC SITUATIONAL AWARENESS" :show-refresh="false">
    <nav class="situation-tabs" aria-label="态势感知视图">
      <button :class="{ selected: selected === '3d' }" :aria-pressed="selected === '3d'" @click="select('3d')">三维态势感知</button>
      <button :class="{ selected: selected === 'heatmap' }" :aria-pressed="selected === 'heatmap'" @click="select('heatmap')">卫星信号热力图</button>
    </nav>
    <KeepAlive><component :is="selected === 'heatmap' ? HeatmapView : SpatialView" :key="selected" embedded /></KeepAlive>
  </ConsoleLayout>
</template>
<style scoped>
.situation-tabs {
  display: flex;
  gap: 22px;
  border-bottom: 1px solid #25444b;
  margin-bottom: 14px;
}
.situation-tabs button {
  cursor: pointer;
  padding: 6px 3px 12px;
  color: #96b2b9;
  background: transparent;
  border: 0;
  border-bottom: 2px solid transparent;
  font: 500 14px 'Microsoft YaHei', sans-serif;
}
.situation-tabs button:hover { color: #e6fffa; }
.situation-tabs button.selected { color: #73e3cd; border-color: currentColor; }
.situation-tabs button:focus-visible { outline: 2px solid #8debd3; outline-offset: 2px; }
</style>
