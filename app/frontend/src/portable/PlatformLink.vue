<script setup lang="ts">
import { ref } from 'vue'
import { ArrowUpRight, Monitor, X } from '@lucide/vue'
import { platformLogin } from './platformLink'

defineProps<{ compact?: boolean }>()
const key = 'uav-usv:platform-address'
const dialog = ref<HTMLDialogElement>()
const address = ref('')
const invalid = ref(false)

function open() {
  try { address.value = localStorage.getItem(key) || '' } catch { /* Private browsing */ }
  invalid.value = false
  dialog.value?.showModal()
}

function connect() {
  const target = platformLogin(address.value, location.origin)
  if (!target) {
    invalid.value = true
    return
  }
  try { localStorage.setItem(key, new URL(target).origin) } catch { /* Optional preference */ }
  window.open(target, '_blank', 'noopener,noreferrer')
  dialog.value?.close()
}
</script>

<template>
  <div class="local-entry" :class="{ compact }">
    <span><Monitor :size="13" />本地版</span>
    <button type="button" title="连接已有平台" aria-label="连接平台" @click="open">
      <span>连接平台</span><ArrowUpRight :size="15" />
    </button>
    <Teleport to="body">
      <dialog ref="dialog" class="platform-dialog" aria-label="连接已有平台">
        <form @submit.prevent="connect">
          <header>
            <strong>连接已有平台</strong>
            <button type="button" aria-label="关闭" @click="dialog?.close()"><X :size="18" /></button>
          </header>
          <p>在新标签页登录。当前页面可继续本地规划，草稿可通过导出、导入转移。</p>
          <label>
            平台网页地址
            <input v-model="address" type="text" autofocus inputmode="url" spellcheck="false"
              :aria-invalid="invalid" placeholder="http://127.0.0.1:5174" @input="invalid = false" />
          </label>
          <small v-if="invalid" role="alert">请填写以 https:// 或 http:// 开头的平台首页地址。</small>
          <small v-else>请使用管理员提供的可信地址。127.0.0.1 仅适用于本机已启动平台的情况。</small>
          <footer><button type="submit">打开登录页 <ArrowUpRight :size="16" /></button></footer>
        </form>
      </dialog>
    </Teleport>
  </div>
</template>

<style scoped>
.local-entry { display: grid; width: 100%; min-width: 0; container-type: inline-size; gap: 6px; margin-top: auto; padding-top: 8px; border-top: 1px solid var(--ui-line); }
.local-entry > span, .local-entry button, .platform-dialog button {
  display: flex; align-items: center; justify-content: center; gap: 4px;
  font-size: 12px; white-space: nowrap; line-height: 18px;
}
.local-entry > span { color: var(--ui-muted); }
.local-entry button, .platform-dialog button { border: 0; cursor: pointer; border-radius: 7px; }
.local-entry button { background: #eaf2ff; color: #1553ce; padding: 6px 0; }
.local-entry button:hover { background: #d8e8ff; }
.compact button span, .compact > span svg { display: none; }
@container (max-width: 76px) {
  .local-entry:not(.compact) button svg { display: none; }
}
@container (max-width: 53px) {
  .local-entry > span svg { display: none; }
  .local-entry:not(.compact) button { font-size: 11px; }
}
.platform-dialog { box-sizing: border-box; width: min(394px, 94vw); padding: 0; border: none; border-radius: 16px; color: #132b4b; box-shadow: 0 24px 84px #0e244142; }
.platform-dialog::backdrop { background: #0b234767; }
.platform-dialog form { display: grid; gap: 12px; padding: 22px; font-size: 14px; }
.platform-dialog header { display: flex; align-items: center; justify-content: space-between; font-size: 18px; }
.platform-dialog header button { padding: 6px; color: #526685; background: #eff4fc; }
.platform-dialog p, .platform-dialog small { margin: 0; color: #536a86; line-height: 1.6; }
.platform-dialog label { display: grid; gap: 6px; }
.platform-dialog input { min-width: 0; width: 100%; box-sizing: border-box; padding: 10px 12px; font: inherit; border: 1px solid #bdcfe5; border-radius: 8px; }
.platform-dialog input:focus { outline: 2px solid #3879f1; outline-offset: 1px; }
.platform-dialog small[role="alert"] { color: #ae2332; }
.platform-dialog footer { display: flex; justify-content: flex-end; }
.platform-dialog footer button { padding: 10px 16px; color: white; background: #2259d6; font-size: 14px; }
@media (max-height: 600px) { .local-entry { gap: 2px; padding-top: 3px; } }
</style>
