<script setup lang="ts">
import { computed, inject, onBeforeUnmount, ref, watch } from 'vue'
import { uploadFcu, fetchFcuOperation, type FcuOperation } from '@/api/flightController'
import { prepareFcuMission } from '@/utils/groundStationMission'
import type { GroundPlan } from '@/utils/groundStationPlan'
import { groundStationVehicleKey } from '@/composables/useGroundStationVehicle'
import { useAuthStore } from '@/stores/auth'
const props=defineProps<{plan:GroundPlan;targetDeviceCode?:string}>()
const vehicle=inject(groundStationVehicleKey)!
const auth=useAuthStore()
const action=ref<'upload'|'arm'|'auto'>('upload')
const autoMission=computed(()=>action.value==='auto')
const autoArm=computed(()=>action.value==='arm' || autoMission.value)
const needsSafety=computed(()=>autoArm.value)
const actionLabel=computed(()=>autoMission.value?'下发并启动真实 AUTO 航线':autoArm.value?'下发任务并解锁':'仅下发任务')
const safety=ref(false)
const dialog=ref<HTMLDialogElement|null>(null)
const feedback=ref('')
const job=ref<FcuOperation|null>(null)
const submitting=ref(false)
let timer:ReturnType<typeof setInterval>|undefined
let stopped=false
const prepared=computed(()=>{try{
  if(autoMission.value && !props.plan.returnToLaunch)throw new Error('真实 AUTO 航线须勾选完成后返航。')
  if(autoMission.value && props.plan.items.some(p=>p.kind!=='roi' && p.altitudeM<=0))throw new Error('真实 AUTO 起飞点和航点高度必须大于零。')
  return {items:prepareFcuMission(props.plan),error:''}
}catch(e){return {items:[],error:e instanceof Error?e.message:'任务无效'}}})
const available=computed(()=>auth.user?.role==='ADMIN' && vehicle.adapterDevice.value?.type==='UAV' && vehicle.adapterDevice.value.missionUploadEnabled && !vehicle.adapterDevice.value.armed && (!autoMission.value || vehicle.adapterDevice.value.missionExecutionEnabled===true) && (!props.targetDeviceCode || props.targetDeviceCode===vehicle.selectedDeviceCode.value))
const running=computed(()=>submitting.value || job.value?.status==='RUNNING')
function open() {
  if(!available.value || prepared.value.error || running.value)return
  safety.value=false;feedback.value='';dialog.value?.showModal?.()
}
watch(()=>[vehicle.selectedDeviceCode.value,props.targetDeviceCode,JSON.stringify(props.plan),action.value],()=>{dialog.value?.close?.();safety.value=false})
async function poll() {
  const id=job.value?.operationId
  if(!id)return
  try { const next=await fetchFcuOperation(id);if(stopped || id!==job.value?.operationId)return;job.value=next;if(next.status!=='RUNNING')clearInterval(timer) }
  catch {if(!stopped)feedback.value='操作状态暂不可达；请核对飞控状态，不要重复下发。'}
}
async function submit() {
  if(!available.value || prepared.value.error || running.value || (needsSafety.value && !safety.value))return
  const body={clientRequestId:crypto.randomUUID(),deviceCode:vehicle.selectedDeviceCode.value,
    items:prepared.value.items.map(r=>({...r})),confirmReplace:true as const,armAfterUpload:autoArm.value,safetyConfirmed:safety.value,
    autoMissionAfterUpload:autoMission.value,flightConfirmed:autoMission.value && safety.value}
  dialog.value?.close?.();submitting.value=true
  try {const next=await uploadFcu(body);if(stopped)return;job.value=next;timer=setInterval(()=>{void poll()},1000)}
  catch(e){if(!stopped)feedback.value=(e instanceof Error?e.message:'未收到操作响应')+'；请先核对飞控任务和解锁状态，不要重复点击。'}
  finally{submitting.value=false}
}
onBeforeUnmount(()=>{stopped=true;clearInterval(timer)})
</script>
<template>
<section class="mission-transfer">
  <h2>真实航点任务下发与执行</h2>
  <p>先备份原任务，下发后回读校验。选择“真实 AUTO”并单独确认后，会正常解锁并实际启动航线；默认仅下发任务。</p>
  <p v-if="!available">需要选择在线、未解锁且支持任务下发的无人机。</p>
  <p v-if="prepared.error" class="hint">{{prepared.error}}</p>
  <label>下发后动作
    <select v-model="action" aria-label="任务下发后动作" :disabled="running">
      <option value="upload">仅下发任务</option>
      <option value="arm">正常解锁（需通过飞控检查）</option>
      <option value="auto" :disabled="vehicle.adapterDevice.value?.missionExecutionEnabled!==true">真实 AUTO 航线（解锁并起飞执行）</option>
    </select>
  </label>
  <p v-if="autoMission" class="hint">真实飞行：校验通过后请求正常解锁，再进入 AUTO 并启动航线。须确认整机、场地、返航设置及接管条件；飞行进度与悬停/返航/降落控制见“飞行数据”。</p>
  <button type="button" :disabled="!available || !!prepared.error || running" @click="open">{{actionLabel}}</button>
  <p v-if="feedback" role="alert">{{feedback}}</p>
  <p v-if="job" role="status">{{job.deviceCode}} · {{job.stage}} · {{job.detail}}<br>状态：{{job.status}}<br>{{job.missionStarted?'AUTO 启动回执已确认；航线执行与着陆请查看飞行数据':job.armed?'本次操作曾确认解锁；当前状态以实时遥测为准':'请以实时飞控状态为准'}}</p>
  <dialog ref="dialog">
    <h2>{{autoMission?'确认启动真实 AUTO 航线':autoArm?'确认下发并自动解锁':'确认替换飞控航线'}}</h2>
    <p>目标设备：<strong>{{vehicle.selectedDeviceCode.value.toUpperCase()}}</strong></p>
    <p>下发 {{prepared.items.length}} 项规划指令，另加飞控 HOME 项。将替换该设备现有航线。</p>
    <p v-if="autoMission">此操作将实际驱动无人机起飞并执行当前航点，最后返航。不会绕过飞控预解锁检查；启动失败后可能保持已解锁，请核对实时状态。</p>
    <p v-else-if="autoArm">校验成功后会请求正常解锁，电机可能转动。飞控预解锁检查失败时会停止，不会强制解锁。</p>
    <label v-if="needsSafety"><input v-model="safety" type="checkbox">{{autoMission?'我已确认航线、飞行器与场地状态，具备接管条件，授权本次真实起飞及 AUTO 航线执行。':'我已确认全部桨叶拆除，电机固定牢靠，周围无人和杂物，允许本次台架操作。'}}</label>
    <div class="actions"><button type="button" @click="dialog?.close()">取消</button><button type="button" :disabled="needsSafety && !safety" @click="submit">{{autoMission?'确认真实起飞并执行航线':autoArm?'确认下发并解锁':'确认下发'}}</button></div>
  </dialog>
</section>
</template>
<style scoped>
.mission-transfer{margin-top:14px;padding-top:14px;border-top:1px solid #424b50;font-size:12px}.mission-transfer h2{font-size:14px;margin:0 0 8px}.mission-transfer p{line-height:1.6;color:#b6bec5}.mission-transfer label{display:flex;align-items:flex-start;gap:6px;line-height:1.6;margin:8px 0}.mission-transfer input{accent-color:#f1c16e}.mission-transfer button{background:#302a22;color:#ffdc9a;border:1px solid #635438;padding:7px 10px;border-radius:5px;font:inherit;cursor:pointer}.mission-transfer button:disabled{opacity:.45;cursor:default}.mission-transfer [role=alert],.hint{color:#ffb99a}.mission-transfer dialog{max-width:440px;background:#252a2e;color:#edf0f2;border:1px solid #82704e;border-radius:8px;padding:20px}.mission-transfer dialog::backdrop{background:#000a}.actions{display:flex;justify-content:flex-end;gap:10px;margin-top:14px}
</style>
<style scoped>
.mission-transfer select{max-width:100%;min-width:0;background:#1b2024;color:#edf0f2;border:1px solid #635438;border-radius:4px;padding:6px;font:inherit}
</style>

