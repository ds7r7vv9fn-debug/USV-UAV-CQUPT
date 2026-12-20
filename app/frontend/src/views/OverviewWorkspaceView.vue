<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useRoute } from 'vue-router'
import { PanelRightClose, PanelRightOpen } from '@lucide/vue'
import '@/styles/overview.css'
import '@/styles/overview-fleet.css'
import '@/styles/overview-details.css'
import '@/styles/simulation-blue.css'

import ConsoleLayout from '@/components/layout/ConsoleLayout.vue'
import WorkspaceHeader from '@/components/layout/WorkspaceHeader.vue'
import type { WorkspaceHeaderState } from '@/components/layout/workspaceHeader'
import UnifiedWorkspaceShell from '@/components/workspace/UnifiedWorkspaceShell.vue'
import DashboardView from '@/views/DashboardView.vue'
import VirtualFleetConfigView from '@/views/VirtualFleetConfigView.vue'

const route = useRoute()
const simulationActive = computed(() => route.query.workspace === 'simulation')
const simulationMounted = ref(simulationActive.value)
const overviewHeader = ref<WorkspaceHeaderState>({ deviceCode: '', deviceContext: '全局态势', statuses: [] })
const simulationHeader = ref<WorkspaceHeaderState>({ deviceCode: '', deviceContext: '', statuses: [] })
const activeHeader = computed(() => simulationActive.value ? simulationHeader.value : overviewHeader.value)

// Keep the overview drawer independent from the simulation's configuration panel.
const compactScreen = window.matchMedia('(max-width: 1279px)')
const compact = ref(compactScreen.matches)
const dockOpen = ref(true)
const drawerOpen = ref(false)
const consoleOpen = computed(() => compact.value ? drawerOpen.value : dockOpen.value)
const consoleToggle = ref<HTMLButtonElement>()

function changeLayout() {
  compact.value = compactScreen.matches
  drawerOpen.value = false
}
function setConsoleOpen(open: boolean) {
  if (compact.value) drawerOpen.value = open
  else dockOpen.value = open
  if (!open) consoleToggle.value?.focus({ preventScroll: true })
}
function dismissConsole(event: KeyboardEvent) {
  if (event.key === 'Escape' && drawerOpen.value && !simulationActive.value) setConsoleOpen(false)
}

let prewarmTimer: number | null = null
let settleTimer: number | null = null
let switchGeneration = 0

function finishViewportSwitch(generation: number) {
  window.requestAnimationFrame(() => {
    window.requestAnimationFrame(() => {
      if (generation !== switchGeneration) return
      window.dispatchEvent(new Event('resize'))
      window.dispatchEvent(new CustomEvent('unity-runtime-track', {
        detail: { duration: 220 },
      }))
      if (settleTimer !== null) window.clearTimeout(settleTimer)
      settleTimer = window.setTimeout(() => {
        if (generation !== switchGeneration) return
        settleTimer = null
        window.dispatchEvent(new Event('resize'))
        window.dispatchEvent(new CustomEvent('unity-runtime-track', {
          detail: { duration: 120 },
        }))
      }, 140)
    })
  })
}

watch(simulationActive, async (active) => {
  drawerOpen.value = false
  const generation = ++switchGeneration
  if (active) simulationMounted.value = true
  await nextTick()
  finishViewportSwitch(generation)
}, { flush: 'pre' })

onMounted(() => {
  compactScreen.addEventListener('change', changeLayout)
  window.addEventListener('keydown', dismissConsole)
  // Warm the isolated virtual-fleet iframe after the overview has settled.
  // It stays mounted afterwards, so switching workspaces never rebuilds Unity.
  if (!simulationMounted.value) {
    prewarmTimer = window.setTimeout(() => {
      prewarmTimer = null
      simulationMounted.value = true
    }, 1200)
  }
  finishViewportSwitch(++switchGeneration)
})

onBeforeUnmount(() => {
  compactScreen.removeEventListener('change', changeLayout)
  window.removeEventListener('keydown', dismissConsole)
  if (prewarmTimer !== null) window.clearTimeout(prewarmTimer)
  if (settleTimer !== null) window.clearTimeout(settleTimer)
})
</script>

<template>
  <ConsoleLayout title="系统总览" eyebrow="UAV-USV" :show-refresh="false" workspace-navigation immersive :class="{ 'overview-page': !simulationActive }">
  <WorkspaceHeader :active-workspace="simulationActive ? 'simulation' : 'overview'" :state="activeHeader" show-workspace-switch>
    <template v-if="!simulationActive" #identity>
      <div class="overview-brand"><strong>UAV<span>–</span>USV</strong><span>海空协同平台</span></div>
    </template>
    <button v-if="!simulationActive" ref="consoleToggle" class="overview-console-toggle"
      type="button" :aria-expanded="consoleOpen" aria-controls="overview-console-dock"
      :title="consoleOpen ? '收起任务控制台' : '展开任务控制台'" @click="setConsoleOpen(!consoleOpen)">
      <component :is="consoleOpen ? PanelRightClose : PanelRightOpen" :size="16" />控制台
    </button>
  </WorkspaceHeader>
  <UnifiedWorkspaceShell
    :active-workspace="simulationActive ? 'simulation' : 'overview'"
    :simulation-mounted="simulationMounted"
    :overview-console-open="consoleOpen"
    @close-overview-console="setConsoleOpen(false)"
  >
    <template #overview>
      <DashboardView embedded shared-shell :active="!simulationActive" @workspace-status="overviewHeader = $event" />
    </template>

    <template #simulation>
      <VirtualFleetConfigView embedded shared-shell :active="simulationActive" @workspace-status="simulationHeader = $event" />
    </template>
  </UnifiedWorkspaceShell>
  </ConsoleLayout>
</template>
