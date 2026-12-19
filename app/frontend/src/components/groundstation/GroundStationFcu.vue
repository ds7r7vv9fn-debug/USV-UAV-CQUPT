<script setup lang="ts">
import { computed, inject, onBeforeUnmount, ref, watch } from 'vue'
import { fetchFcu, readFcu, type FcuSnapshot } from '@/api/flightController'
import { groundStationVehicleKey } from '@/composables/useGroundStationVehicle'
import { useAuthStore } from '@/stores/auth'
import GroundStationAutoFlight from './GroundStationAutoFlight.vue'
const vehicle = inject(groundStationVehicleKey)!
const auth = useAuthStore()
const data = ref<FcuSnapshot | null>(null)
const error = ref('')
const busy = ref(false)
const search = ref('')
const page = ref(0)
let generation = 0
let abort: AbortController | undefined
let timer: ReturnType<typeof setInterval> | undefined
const code = computed(() => vehicle.selectedDeviceCode.value)
const stageNames: Record<string,string> = {QUEUED:'等待设备响应',FIRMWARE:'读取固件',READ_MISSION:'读取航线',READ_FENCE:'读取围栏',READ_RALLY:'读取集结点',PARAMETERS:'读取完整参数',COMPLETE:'操作完成',STOPPED:'操作停止',BACKUP:'备份原任务',UPLOAD:'下发任务',VERIFY:'回读校验',VERIFIED:'已校验',ARM:'等待解锁回执',MISSION_BEGIN:'确认航线起点',AUTO_START:'等待 AUTO 启动确认',FLIGHT_ACTION:'等待飞行控制确认'}
const filtered = computed(() => data.value?.parameters.filter(p=>p.name.toLowerCase().includes(search.value.trim().toLowerCase())) ?? [])
const visible = computed(()=>filtered.value.slice(page.value*50,page.value*50+50))
watch(search,()=>{page.value=0})
async function refresh() {
  if (!code.value || auth.user?.role !== 'ADMIN') return
  const version=generation; const target=code.value
  try {
    const next=await fetchFcu(target,abort?.signal)
    if(version!==generation || target!==code.value)return
    data.value=next;error.value=''
  } catch(e) {if(version===generation)error.value=e instanceof Error?e.message:'飞控信息读取失败'}
}
async function read() {
  if(busy.value || !vehicle.adapterDevice.value)return
  busy.value=true;const version=generation
  try { const job=await readFcu(code.value);if(version===generation && data.value)data.value.operation=job; await refresh() }
  catch(e){if(version===generation)error.value=e instanceof Error?e.message:'启动读取失败'}
  finally {if(version===generation)busy.value=false}
}
watch(code,()=>{
  ++generation;abort?.abort();abort=new AbortController();clearInterval(timer)
  data.value=null;error.value='';search.value='';page.value=0;busy.value=false
  void refresh();timer=setInterval(()=>{void refresh()},2000)
},{immediate:true})
onBeforeUnmount(()=>{++generation;abort?.abort();clearInterval(timer)})
function missionCount(type:string) {
  const r=data.value?.lastRead?.missions[type]
  return r && 'items' in r ? String(r.items.length) : r && 'error' in r ? '未读到：'+r.error : '未读取'
}
</script>
<template>
<section class="fcu-read">
  <header><h2>真实飞控读取</h2><button type="button" :disabled="busy || data?.operation?.status==='RUNNING' || !vehicle.adapterDevice.value || auth.user?.role!=='ADMIN'" @click="read">{{data?.operation?.status==='RUNNING'?'正在读取/操作…':'完整读取飞控'}}</button></header>
  <p v-if="!code">选择设备后读取真实固件、参数与任务。</p>
  <p v-if="error" role="alert">{{error}}</p>
  <template v-if="data">
    <p v-if="data.operation" role="status">{{stageNames[data.operation.stage] || data.operation.stage}} · {{data.operation.detail}}</p>
    <GroundStationAutoFlight :snapshot="data" />
    <dl><div><dt>固件版本</dt><dd>{{data.firmware?.version ?? '尚未返回'}}</dd></div>
    <div><dt>参数完整度</dt><dd>{{data.parametersReceived}} / {{data.parameterCount ?? '未知'}} {{data.parametersComplete?'已收齐':'未收齐'}}</dd></div>
    <div><dt>飞控 HOME</dt><dd>{{data.home ? data.home.latitude.toFixed(7)+', '+data.home.longitude.toFixed(7) : '尚未返回'}}</dd></div>
    <div><dt>航线 / 围栏 / 集结项</dt><dd>{{missionCount('MISSION')}} / {{missionCount('FENCE')}} / {{missionCount('RALLY')}}</dd></div></dl>
    <p v-if="data.lastRead">上次读取：{{new Date(data.lastRead.readAtMs).toLocaleString('zh-CN')}}</p>
    <details v-if="data.parameters.length"><summary>查看全部参数（只读）</summary>
      <input v-model="search" aria-label="搜索飞控参数" placeholder="按参数名称搜索">
      <table><thead><tr><th>参数</th><th>数值</th><th>类型</th></tr></thead><tbody><tr v-for="p in visible" :key="p.index"><td>{{p.name}}</td><td>{{p.value ?? '无效/未知'}}</td><td>{{p.type}}</td></tr></tbody></table>
      <nav><button type="button" :disabled="page===0" @click="page--">上一页</button><span>第 {{page+1}} 页 · {{filtered.length}} 项</span><button type="button" :disabled="(page+1)*50>=filtered.length" @click="page++">下一页</button></nav>
    </details>
    <details v-if="Object.keys(data.system).length"><summary>传感器与系统健康原始字段</summary><dl><div v-for="(v,k) in data.system" :key="k"><dt>{{k}}</dt><dd>{{v}}</dd></div></dl></details>
    <details v-if="data.messages.length"><summary>飞控状态提示</summary><p v-for="(m,i) in data.messages.slice(-10)" :key="i">{{m.severity}} · {{m.text}}</p></details>
  </template>
</section>
</template>
<style scoped>
.fcu-read{padding:14px;border-bottom:1px solid #3d454b;font-size:12px;overflow-wrap:anywhere}.fcu-read header{display:flex;align-items:center;justify-content:space-between;gap:8px}.fcu-read h2{font-size:14px;margin:0}.fcu-read button,.fcu-read input{background:#1b2024;color:#e9edf0;border:1px solid #525a62;border-radius:4px;padding:6px 8px;font:inherit}.fcu-read button:disabled{opacity:.45}.fcu-read dl{margin:10px 0;display:grid;gap:6px}.fcu-read dl>div{display:flex;justify-content:space-between;gap:10px}.fcu-read dt{color:#b6bec5}.fcu-read dd{margin:0;text-align:right}.fcu-read details{margin-top:10px}.fcu-read summary{cursor:pointer;color:#f1c16e}.fcu-read input{width:100%;box-sizing:border-box;margin:8px 0}.fcu-read table{width:100%;border-collapse:collapse;font-variant-numeric:tabular-nums}.fcu-read td,.fcu-read th{padding:4px;border-bottom:1px solid #3d454b;text-align:left}.fcu-read nav{display:flex;justify-content:space-between;align-items:center;gap:5px;margin-top:8px}.fcu-read [role=alert]{color:#ffb99a}
</style>

