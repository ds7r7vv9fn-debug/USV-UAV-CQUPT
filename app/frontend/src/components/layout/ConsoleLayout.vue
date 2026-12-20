<script setup lang="ts">
import {
  Activity,
  Boxes,
  Camera,
  Crosshair,
  LogOut,
  Plane,
  Radio,
  RefreshCw,
  Route,
  Satellite,
  UserRound,
} from '@lucide/vue'
import { useRouter } from 'vue-router'
import { localEdition } from '@/portable/edition'
import PlatformLink from '@/portable/PlatformLink.vue'

import { useAuthStore } from '@/stores/auth'
import { useMonitoringStore } from '@/stores/monitoring'

withDefaults(defineProps<{
  title: string
  eyebrow: string
  showRefresh?: boolean
  immersive?: boolean
  hideSidebar?: boolean
  workspaceNavigation?: boolean
}>(), {
  showRefresh: true,
  immersive: false,
  hideSidebar: false,
  workspaceNavigation: false,
})

const router = useRouter()
const authStore = useAuthStore()
const monitoringStore = useMonitoringStore()

async function logout() {
  monitoringStore.disconnectEvents()
  await authStore.logout()
  await router.replace({ name: 'login' })
}
</script>

<template>
  <div class="app-shell console-shell sidebar-collapsed" :class="{ 'sidebar-hidden': hideSidebar, 'workspace-navigation': workspaceNavigation }">
    <aside v-if="!hideSidebar" class="sidebar console-sidebar" aria-label="侧边导航">
      <div class="brand console-brand" title="UAV-USV 协同仿真平台">
        <div class="brand-mark console-brand-mark"><Plane :size="22" /></div>
      </div>

      <nav class="navigation console-navigation" aria-label="主导航">
        <RouterLink class="nav-item" active-class="active" exact-active-class="active" to="/" title="系统总览">
          <Activity :size="18" />
          <span class="console-nav-label">系统总览</span>
        </RouterLink>
        <RouterLink class="nav-item" active-class="active" to="/situation" title="协同态势">
          <Route :size="18" />
          <span class="console-nav-label">协同态势</span>
        </RouterLink>
        <RouterLink class="nav-item" active-class="active" to="/vision" title="光电视觉">
          <Camera :size="18" />
          <span class="console-nav-label">光电视觉</span>
        </RouterLink>
        <RouterLink class="nav-item" active-class="active" to="/situational-awareness" title="态势感知">
          <Radio :size="18" />
          <span class="console-nav-label">态势感知</span>
        </RouterLink>
        <RouterLink class="nav-item" active-class="active" to="/radar" title="雷达态势">
          <Crosshair :size="18" />
          <span class="console-nav-label">雷达态势</span>
        </RouterLink>
        <RouterLink class="nav-item" active-class="active" to="/ground-station" title="地面站" aria-label="地面站">
          <Satellite :size="18" />
          <span class="console-nav-label">地面站</span>
        </RouterLink>
        <RouterLink class="nav-item" active-class="active" to="/devices" title="设备管理">
          <Boxes :size="18" />
          <span class="console-nav-label">设备管理</span>
        </RouterLink>
      </nav>

      <PlatformLink v-if="localEdition" />
      <div v-else class="sidebar-footer console-sidebar-footer">
        <div class="console-sidebar-user" role="img" :aria-label="`当前用户：${authStore.user?.username || 'admin'}`"
          :title="`${authStore.user?.username || 'admin'} · ${authStore.user?.role || 'ADMIN'}`">
          <UserRound :size="21" />
        </div>
        <button type="button" title="退出登录" aria-label="退出登录" :disabled="authStore.loading" @click="logout">
          <LogOut :size="17" />
        </button>
      </div>
    </aside>

    <main class="workspace console-workspace">
      <header v-if="!immersive" class="topbar console-topbar">
        <div class="console-title">
          <h1 :title="eyebrow">{{ title }}</h1>
        </div>
        <div class="topbar-actions console-topbar-actions">
          <slot name="actions" />
          <button v-if="showRefresh && !localEdition" class="console-icon-button" type="button" @click="monitoringStore.refresh({}, true)">
            <RefreshCw :size="16" />
            刷新
          </button>
          <div v-if="!localEdition" class="current-user console-current-user">
            <UserRound :size="17" />
            <span>
              <strong>{{ authStore.user?.username || 'admin' }}</strong>
              <small>{{ authStore.user?.role || 'ADMIN' }}</small>
            </span>
          </div>
          <button v-if="!localEdition" class="console-icon-button" type="button" :disabled="authStore.loading" @click="logout">
            <LogOut :size="16" />
            退出
          </button>
        </div>
      </header>

      <slot />
    </main>
  </div>
</template>

<style scoped>
.console-shell {
  --rail-width: 76px;
  grid-template-columns: var(--rail-width) minmax(0, 1fr);
  background: var(--ui-bg);
  color: var(--ui-ink);
}
.console-shell.sidebar-hidden { grid-template-columns: minmax(0, 1fr); }
.console-sidebar {
  position: sticky;
  top: 0;
  z-index: 90;
  align-self: start;
  width: var(--rail-width);
  height: 100dvh;
  padding: 13px 9px 10px;
  color: var(--ui-ink);
  background: var(--ui-nav);
  border-right: 1px solid var(--ui-line);
}
.console-brand {
  justify-content: center;
  min-width: 0;
  min-height: 49px;
  padding: 0 0 10px;
  border: 0;
}
.console-brand-mark {
  flex: 0 0 auto;
  color: var(--ui-blue);
  background: var(--ui-selected);
  border-radius: 11px;
}
.console-brand-mark svg { width: 25px; height: 25px; }
.console-nav-label { overflow: hidden; white-space: nowrap; }
.console-sidebar-footer > button {
  display: grid;
  flex: none;
  width: 30px;
  height: 30px;
  padding: 0;
  color: var(--ui-muted);
  cursor: pointer;
  place-items: center;
  background: transparent;
  border: 0;
  border-radius: 6px;
}
.console-navigation {
  grid-template-columns: minmax(0, 1fr);
  min-height: 0;
  margin-top: 9px;
  padding: 10px 0;
  border-top: 1px solid var(--ui-line);
  overflow-x: hidden;
  overflow-y: auto;
  scrollbar-width: thin;
  scrollbar-color: #adbdd4 transparent;
}
.console-navigation :deep(.nav-item) {
  flex-direction: column;
  justify-content: center;
  gap: 5px;
  min-height: 54px;
  padding: 6px 0;
  color: var(--ui-nav-text);
  font-size: 11px;
  font-weight: 500;
  white-space: nowrap;
  border-radius: 8px;
  transition: background-color 160ms ease;
}
.console-navigation :deep(.nav-item svg) { width: 19px; height: 19px; flex: none; }
.console-navigation :deep(.nav-item:hover) {
  color: var(--ui-blue);
  background: var(--ui-selected);
}
.console-navigation :deep(.nav-item.active) {
  color: white;
  background: var(--ui-blue);
  box-shadow: inset 3px 0 #abc6ff;
  font-weight: 650;
}
.console-sidebar :is(button,a):focus-visible { outline: 2px solid #7297ff; outline-offset: -2px; }
.console-sidebar-footer {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 10px 0 0;
  color: var(--ui-muted);
  border-top-color: var(--ui-line);
}
.console-sidebar-user { display: flex; justify-content: center; }
.console-sidebar-footer > button:hover:not(:disabled) { color: var(--ui-danger); background: #fff0f1; }

.console-workspace { color: var(--ui-ink); padding: 14px clamp(12px, 1.35vw, 32px) 16px; }
.console-topbar {
  align-items: center;
  min-height: 56px;
  padding: 8px 16px;
  margin-bottom: 12px;
  background: var(--ui-panel);
  border: 1px solid var(--ui-line);
  border-radius: 10px;
}
.console-title h1 {
  display: flex;
  align-items: center;
  gap: 10px;
  color: var(--ui-ink);
  font-size: 20px;
  white-space: nowrap;
}
.console-title h1::before { content: ''; width: 4px; height: 1em; background: var(--ui-blue); border-radius: 2px; }
.console-topbar-actions { flex-wrap: wrap; }
.console-icon-button {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  height: 34px;
  padding: 0 13px;
  color: var(--ui-text);
  background: var(--ui-tile);
  border: 1px solid var(--ui-line);
  border-radius: 6px;
  cursor: pointer;
}
.console-icon-button:hover:not(:disabled) { color: var(--ui-blue); background: var(--ui-selected); border-color: var(--ui-blue); }
.console-icon-button:disabled { opacity: .55; cursor: not-allowed; }
.console-current-user { color: var(--ui-text); border-color: var(--ui-line); }
.console-current-user small { color: var(--ui-muted); }

@media (max-width: 860px) {
  .console-topbar { gap: 10px; align-items: flex-start; }
}
@media (max-width: 760px) {
  .console-shell { --rail-width: 64px; }
  .console-sidebar { padding: 10px 5px; }
  .console-brand { padding-bottom: 4px; min-height: 40px; }
  .console-brand-mark { width: 33px; height: 33px; border-radius: 9px; }
  .console-brand-mark svg { width: 21px; height: 21px; }
  .console-navigation :deep(.nav-item) { min-height: 49px; gap: 4px; }
  .console-topbar { padding: 10px 12px; }
  .console-title h1 { font-size: 18px; }
}
@media (max-width: 510px) {
  .console-shell { --rail-width: 44px; }
  .console-nav-label { max-width: 0; max-height: 0; opacity: 0; }
  .console-navigation :deep(.nav-item) { min-height: 40px; gap: 0; }
  .console-topbar-actions { gap: 6px; }
  .console-current-user { width: auto; padding: 0; border: 0; }
  .console-workspace { padding: 8px; }
}
@media (min-width: 761px) and (max-height: 660px) {
  .console-shell.sidebar-collapsed .console-navigation { padding: 5px 0; margin-top: 5px; gap: 3px; }
  .console-shell.sidebar-collapsed .console-navigation :deep(.nav-item) { min-height: 46px; gap: 3px; padding: 4px 0; }
  .console-shell.sidebar-collapsed .console-sidebar-footer { gap: 4px; padding-top: 6px; }
}
@media (max-height: 480px) {
  .console-sidebar { overflow-y: auto; }
  .console-navigation { flex-shrink: 0; }
}
</style>
