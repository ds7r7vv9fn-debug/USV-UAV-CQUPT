<script setup lang="ts">
import type { GroundDevice } from '@/api/groundStation'
import type { GroundPlan } from '@/utils/groundStationPlan'
defineProps<{devices:GroundDevice[];selectedDeviceCode:string;drafts:Record<string,GroundPlan>;storageIssue:string;sourceAvailable:boolean}>()
const emit=defineEmits<{selectDevice:[code:string];locateDevice:[code:string];fit:[]}>()
const fixNames:Record<number,string>={0:'无定位',1:'无定位',2:'二维定位',3:'单点定位',4:'差分定位',5:'RTK 浮点解',6:'RTK 固定解'}
</script>
<template>
  <section class="multi-devices" aria-labelledby="real-multi-title">
    <header><h2 id="real-multi-title">多机任务 · 真实设备</h2><span>实时识别 {{devices.length}} 台</span></header>
    <p v-if="!sourceAvailable" role="status">本机遥测适配器暂不可用，等待恢复连接。任务草稿仍保留。</p>
    <p v-else-if="!devices.length" role="status">尚未收到真实设备心跳，请检查语义链路或数传连接。</p>
    <div class="multi-device-list" role="group" aria-label="选择真实设备">
      <button v-for="(device,index) in devices" :key="device.deviceCode" type="button" class="multi-device"
        :data-device-code="device.deviceCode" :data-lane="index===0?'one':index===1?'two':undefined"
        :aria-pressed="selectedDeviceCode===device.deviceCode" @click="emit('selectDevice',device.deviceCode)">
        <strong>{{device.displayName || device.deviceCode}}</strong><code>{{device.deviceCode}}</code>
        <small>{{device.type==='USV'?'无人船':'无人机'}} · {{device.online?'在线':'离线'}} · {{device.armed?'已解锁':'未解锁'}}</small>
        <small>{{device.online?(fixNames[device.gpsFix??0] || '定位状态未知'):'遥测已过期'}}</small>
        <small>{{drafts[device.deviceCode]?.items.filter(p=>p.kind==='waypoint').length??0}} 个航点 · {{device.missionUploadEnabled?'支持任务下发':'任务写入未开放'}}</small>
      </button>
    </div>
    <p class="multi-note">地图设备位置来自实时遥测；各设备分别保存草稿，不显示模拟飞行进度。</p>
    <p v-if="devices.find(d=>d.deviceCode===selectedDeviceCode)?.type==='USV'" class="multi-note">无人船当前支持真实定位和独立航点规划；任务写入与执行尚未开放。</p>
    <p v-if="storageIssue" role="alert">{{storageIssue}}</p>
    <div class="multi-actions"><button type="button" :disabled="!devices.find(d=>d.deviceCode===selectedDeviceCode)?.online" @click="emit('locateDevice',selectedDeviceCode)">定位当前设备</button><button type="button" :disabled="!devices.some(d=>d.online && d.positionValid)" @click="emit('fit')">查看全部设备与航点</button></div>
  </section>
</template>
<style scoped>
.multi-devices{display:grid;gap:9px;padding-bottom:13px;margin-bottom:13px;border-bottom:1px solid #41474e;font-size:12px}.multi-devices header{display:flex;justify-content:space-between;align-items:center;gap:8px}.multi-devices h2{font-size:14px;margin:0}.multi-devices header span{color:#f1c16e}.multi-devices p{margin:0;line-height:1.6}.multi-device-list{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:7px}.multi-device{display:grid;gap:4px;min-width:0;text-align:left;padding:8px;border:1px solid #4d535c;border-radius:5px;background:#1b1f23;color:#d7e1e8;font:inherit;cursor:pointer}.multi-device[data-lane=one]{--lane:#63e2dc}.multi-device[data-lane=two]{--lane:#d2a4ff}.multi-device[aria-pressed=true]{border-color:var(--lane,#f1c16e)}.multi-device strong{color:var(--lane,#f1c16e)}.multi-device small,.multi-note{color:#bfcad4}.multi-device code{overflow-wrap:anywhere}.multi-actions{display:flex;flex-wrap:wrap;gap:7px}.multi-actions button{background:#302a22;color:#ffdc9a;border:1px solid #635438;border-radius:4px;padding:5px 7px;font:inherit;cursor:pointer}.multi-actions button:disabled{opacity:.4;cursor:default}
</style>
