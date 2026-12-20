<script setup lang="ts">
import ContextHelp from '@/components/common/ContextHelp.vue'
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { fetchCsrfToken } from '@/api/auth'
import { http } from '@/api/http'
import { useAuthStore } from '@/stores/auth'
import { localEdition } from '@/portable/edition'
import type { ApiResponse } from '@/types/api'
import type { GreenBoatOverlay } from '@/components/vision/greenBoatOverlay'

interface RecognitionResult {
  state: string
  detail: string
  eventId: string
}
interface RecognitionStatus extends GreenBoatOverlay {
  enabled: boolean
  executeEnabled: boolean
  state: string
  detail: string
  model: string
  frameTimestamp: number
  inferenceMs: number
  detections: Array<{ confidence: number; bbox: number[] }>
  consecutive: number
  eventId: string | null
  consumed: boolean
  lastResult: RecognitionResult | null
}
const auth = useAuthStore()
const emit = defineEmits<{ frame: [url: string]; overlay: [result: GreenBoatOverlay | null] }>()
const status = ref<RecognitionStatus | null>(null)
const armed = ref(false)
const message = ref(localEdition ? '连接平台后查看识别状态与授权条件' : '正在连接绿船识别服务')
const result = ref<RecognitionResult | null>(null)
const imageUrl = computed(() => status.value?.frameTimestamp && status.value.state !== 'WAITING_FRAME'
  && status.value.state !== 'UNAVAILABLE' && status.value.state !== 'STALE'
  ? `/api/gimbal-camera/green-boat/image?t=${status.value.frameTimestamp}` : '')
const canArm = computed(() => auth.user?.role === 'ADMIN' && status.value?.enabled)
let active = true
let refreshing = false
let timer: number | undefined
let armedUntil = 0
let armedBy = ''

function toggleArmed() {
  armed.value = !armed.value
  armedUntil = Date.now() + 30_000
  armedBy = auth.user?.username ?? ''
  result.value = null
  message.value = armed.value ? '等待连续三帧确认绿船，单次授权有效期30秒' : '已取消本次识别联动'
}

async function refresh() {
  if (!active || refreshing) return
  refreshing = true
  try {
    if (Date.now() > armedUntil || auth.user?.username !== armedBy) armed.value = false
    const response = await http.get<ApiResponse<RecognitionStatus>>('/gimbal-camera/green-boat/status')
    if (!active) return
    status.value = response.data.data
    // The thumbnail keeps the exact annotated JPEG; the main viewer independently
    // plays video and overlays only fresh timestamped detection coordinates.
    emit('frame', imageUrl.value)
    emit('overlay', imageUrl.value ? status.value : null)
    if (!armed.value) message.value = result.value?.detail ?? status.value.detail
    if (armed.value && status.value.state === 'CONFIRMED' && status.value.eventId && !status.value.consumed) {
      // Consume local authorization before any await so polling cannot duplicate the action.
      armed.value = false
      message.value = '已确认绿船，正在提交单次映射'
      const eventId = status.value.eventId
      const csrf = await fetchCsrfToken()
      if (!active || auth.user?.role !== 'ADMIN' || auth.user?.username !== armedBy
          || Date.now() > armedUntil) return
      const trigger = await http.post<ApiResponse<RecognitionResult>>('/gimbal-camera/green-boat/trigger',
        { eventId }, { headers: { [csrf.headerName]: csrf.token } })
      if (!active) return
      result.value = trigger.data.data
      message.value = result.value.detail
    }
  } catch (error) {
    armed.value = false
    status.value = null
    emit('frame', '')
    emit('overlay', null)
    message.value = error instanceof Error ? error.message : '识别服务连接失败'
  } finally {
    refreshing = false
  }
}
onMounted(() => {
  if (localEdition) return
  void refresh()
  timer = window.setInterval(() => void refresh(), 250)
})
onBeforeUnmount(() => {
  active = false
  emit('frame', '')
  emit('overlay', null)
  armed.value = false
  window.clearInterval(timer)
})
</script>

<template>
  <section class="green-boat-panel" aria-label="绿船识别与控制映射">
    <header>
      <strong>绿船识别</strong>
      <ContextHelp title="绿船识别说明">
        <p><strong>判定条件</strong>置信度至少为 65%，连续 3 帧确认绿船后才满足识别条件。</p>
        <p><strong>一次授权</strong>授权有效期为 30 秒，最多触发一次，期间可取消。预览模式仅生成指令预览。实机联动启用时请先核对现场安全条件。</p>
      </ContextHelp>
      <span>{{ localEdition ? '未连接平台' : !status ? '等待服务' : status.executeEnabled ? '实机联动已启用' : '仅预览' }}</span>
    </header>
    <img v-if="imageUrl" :src="imageUrl" alt="绿船实时识别框" />
    <div v-else class="recognition-empty">{{ localEdition ? '本地版无识别画面' : '等待语义链路云台画面' }}</div>
    <p v-if="status">{{ status.model || '识别模型' }} · {{ status.detections.length }} 艘 · {{ status.inferenceMs?.toFixed(0) || '—' }} ms</p>
    <p>绿船确认 → 一号无人机起飞 → 5 秒电机测试</p>
    <small>≥ 65% · 连续 3 帧 · 单次授权</small>
    <button type="button" :disabled="!canArm" @click="toggleArmed">
      {{ armed ? '取消本次授权' : status?.executeEnabled ? '授权下一次识别联动（30秒）' : '授权下一次识别预览（30秒）' }}
    </button>
    <p role="status" aria-live="polite">{{ message }}</p>
  </section>
</template>

<style scoped>
.green-boat-panel { display:grid; gap:8px; padding:10px; border:1px solid var(--ui-line); border-radius:7px; background:var(--ui-tile); }
header { display:flex; align-items:center; gap:6px; flex-wrap:wrap; }
header span { margin-left:auto; }
strong { color:var(--ui-ink); font-size:13px; }
header span,small { color:var(--ui-muted); font-size:10px; }
img { width:100%; max-height:220px; object-fit:contain; background:#050c09; border-radius:4px; }
p { margin:0; color:var(--ui-text); font-size:11px; line-height:1.5; }
.recognition-empty { padding:20px 8px; color:var(--ui-muted); text-align:center; font-size:11px; }
button { padding:8px; border:1px solid var(--ui-line); border-radius:4px; background:var(--ui-selected); color:var(--ui-blue); cursor:pointer; font-size:11px; }
button:disabled { opacity:.45; cursor:default; }
button:hover:enabled { color:white; background:var(--ui-blue); }
</style>
