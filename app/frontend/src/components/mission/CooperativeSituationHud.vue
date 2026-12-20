<script setup lang="ts">
import { computed, reactive, watch } from 'vue'
import type { AuthoritativeFrame } from '@/types/authoritativeFrame'
import {
  appendVehicleHistoryPoint,
  resetVehicleHistoriesForScope,
  type VehicleHistory,
} from '@/services/realtimeTrajectoryAdapter'

const props=defineProps<{frame:AuthoritativeFrame|null;selectedDeviceCode?:string;algorithmStatusText?:string;emptyLabel?:string;updating?:boolean}>()
const emit=defineEmits<{select:[code:string];placeThreat:[x:number,y:number]}>()
const width=1200,height=620,plot={x:22,y:22,w:1156,h:576}
const vehicleHistories=reactive<Record<string,VehicleHistory>>({})
const targetHistories=reactive<Record<string,Array<{x:number;y:number}>>>({})
const telemetry=reactive({distance:[] as number[],minimumSpacing:[] as number[],stability:[] as number[]})
let frameScope=''
const observationOnly=computed(()=>!props.frame || props.frame.mode==='OBSERVATION_ONLY')

const visibleTargets=computed(()=>props.frame?.targets.filter(item=>item.visible!==false&&item.type!=='ESCORT_TARGET')||[])
const objects=computed(()=>props.frame?[...props.frame.agents,...visibleTargets.value]:[])
const uavs=computed(()=>props.frame?.agents.filter(item=>item.type==='UAV')||[])
const usvs=computed(()=>props.frame?.agents.filter(item=>item.type==='USV')||[])
const captureTarget=computed(()=>props.frame?.targets.find(item=>item.type==='CAPTURE_TARGET'))
const activeTarget=computed(()=>observationOnly.value
  ? visibleTargets.value[0]
  : visibleTargets.value.find(item=>item.type===(props.frame?.algorithmCode==='ESCORT_GUARD'?'THREAT_TARGET':'CAPTURE_TARGET')))
const bounds=computed(()=>{
  const points=objects.value.flatMap(item=>[
    {x:item.x,y:item.y},
    ...(item.type==='UAV'||item.type==='USV'
      ? (vehicleHistories[item.code]||[]).flat().slice(-160)
      : (targetHistories[item.code]||[]).slice(-160)),
  ])
  if(!points.length)return{minX:-80,maxX:80,minY:-48,maxY:48}
  let minX=Math.min(...points.map(p=>p.x)),maxX=Math.max(...points.map(p=>p.x))
  let minY=Math.min(...points.map(p=>p.y)),maxY=Math.max(...points.map(p=>p.y))
  const cx=(minX+maxX)/2,cy=(minY+maxY)/2
  let spanX=Math.max(120,maxX-minX+38),spanY=Math.max(80,maxY-minY+32)
  const aspect=plot.w/plot.h
  if(spanX/spanY>aspect)spanY=spanX/aspect;else spanX=spanY*aspect
  minX=cx-spanX/2;maxX=cx+spanX/2;minY=cy-spanY/2;maxY=cy+spanY/2
  return{minX,maxX,minY,maxY}
})
const sx=(x:number)=>plot.x+(x-bounds.value.minX)/(bounds.value.maxX-bounds.value.minX)*plot.w
const sy=(y:number)=>plot.y+plot.h-(y-bounds.value.minY)/(bounds.value.maxY-bounds.value.minY)*plot.h
const color=(type:string)=>type==='UAV'?'#ffc83d':type==='USV'?'#ff646d':'#3fc9f2'
const label=(item:{code:string;type:string})=>item.type==='CAPTURE_TARGET'?'围捕目标':item.type==='THREAT_TARGET'?'威胁目标':item.type.includes('TARGET')?'任务目标':item.code.toUpperCase().replace('_','-')
const targetPath=(code:string,recent=false)=>{
  const points=targetHistories[code]||[],source=recent?points.slice(-80):points
  return source.map((point,index)=>`${index?'L':'M'} ${sx(point.x)} ${sy(point.y)}`).join(' ')
}
const vehiclePaths=(code:string,recent=false)=>{
  const segments=vehicleHistories[code]||[]
  if(!recent)return segments.map(segment=>segment.map((point,index)=>`${index?'L':'M'} ${sx(point.x)} ${sy(point.y)}`).join(' '))
  let remaining=80
  return segments.slice().reverse().map(segment=>{
    const source=segment.slice(-remaining);remaining=Math.max(0,remaining-source.length)
    return source.map((point,index)=>`${index?'L':'M'} ${sx(point.x)} ${sy(point.y)}`).join(' ')
  }).reverse().filter(Boolean)
}
const routePath=computed(()=>props.frame?.route.map((point,index)=>`${index?'L':'M'} ${sx(point[0]||0)} ${sy(point[1]||0)}`).join(' ')||'')
const polygon=(items:Array<{x:number;y:number}>)=>items.map(item=>`${sx(item.x)},${sy(item.y)}`).join(' ')
const ringRadius=computed(()=>captureTarget.value&&usvs.value.length?usvs.value.reduce((sum,item)=>sum+Math.hypot(item.x-captureTarget.value!.x,item.y-captureTarget.value!.y),0)/usvs.value.length*plot.w/(bounds.value.maxX-bounds.value.minX):0)
const currentStage=computed(()=>String(props.frame?.metrics?.missionStage||props.frame?.phase||''))
const enclosure=computed(()=>['ENCIRCLEMENT','GAP_REPAIR','STABLE_CONTAINMENT','SAFE_GATE_TRANSIT','COMPLETED','CAPTURED'].includes(currentStage.value))
const phaseLabel=computed(()=>({ASSIGNMENT:'任务分配',TRANSIT:'航行接近',ESCAPE:'目标逃逸',PURSUIT:'追逃压制',INTERCEPT:'协同拦截',BLOCKING:'阻断攻击',ENCIRCLEMENT:'动态围捕',GAP_REPAIR:'动态围捕',STABLE_CONTAINMENT:'稳定闭环',SAFE_GATE_TRANSIT:'通过安全门',CAPTURED:'围捕完成',GUARDING:'编队护航',GUARD_RECONFIGURATION:'守卫重构',THREAT_DETECTION:'意图识别',ESCORTING:'编队护航',APPROACHING:'意图识别',FORMING:'守卫编队形成',ORBITING:'动态护卫',THREAT_RESPONSE:'威胁响应',COMPLETED:'任务完成'}[currentStage.value]||currentStage.value||'等待算法帧'))
const steps=computed(()=>props.frame?.algorithmCode==='ESCORT_GUARD'?['编队护航','意图识别','守卫重构','协同拦截','追逃压制','动态围捕','稳定闭环','完成']:['目标逃逸','协同追击','截击部署','动态围捕','稳定闭环','完成'])
const phaseIndex=computed(()=>{
  const capture:Record<string,number>={ASSIGNMENT:0,TRANSIT:0,ESCAPE:0,PURSUIT:1,INTERCEPT:2,ENCIRCLEMENT:3,GAP_REPAIR:3,STABLE_CONTAINMENT:4,CAPTURED:5,COMPLETED:5}
  const escort:Record<string,number>={GUARDING:0,ESCORTING:0,THREAT_DETECTION:1,GUARD_RECONFIGURATION:2,INTERCEPT:3,BLOCKING:3,ESCAPE:4,PURSUIT:4,ENCIRCLEMENT:5,GAP_REPAIR:5,STABLE_CONTAINMENT:6,SAFE_GATE_TRANSIT:6,COMPLETED:7}
  const indexes=props.frame?.algorithmCode==='ESCORT_GUARD'?escort:capture
  return indexes[currentStage.value]??0
})
const format=(v:number|undefined,d=1)=>Number.isFinite(v)?Number(v).toFixed(d):'--'
function quality(items:Array<{x:number;y:number}>,target?:{x:number;y:number}){
  if(items.length<3)return null
  const values=target?items.map(item=>Math.hypot(item.x-target.x,item.y-target.y)):[Math.hypot(items[0]!.x-items[1]!.x,items[0]!.y-items[1]!.y),Math.hypot(items[1]!.x-items[2]!.x,items[1]!.y-items[2]!.y),Math.hypot(items[2]!.x-items[0]!.x,items[2]!.y-items[0]!.y)]
  const mean=values.reduce((a,b)=>a+b,0)/values.length,sd=Math.sqrt(values.reduce((s,v)=>s+(v-mean)**2,0)/values.length)
  return Math.max(0,Math.min(100,100-sd/Math.max(mean,1)*180))
}
const uavQuality=computed(()=>quality(uavs.value))
const usvQuality=computed(()=>quality(usvs.value,activeTarget.value))
const usvQualityLabel=computed(()=>observationOnly.value?'USV 编队质量':props.frame?.algorithmCode==='ESCORT_GUARD'?'USV 护卫环质量':'USV 环形围捕质量')
const latest=(values:number[])=>values.length?values[values.length-1]:undefined
const metric=(value:number|undefined,suffix:string,d=1)=>Number.isFinite(value)?`${format(value,d)}${suffix}`:'--'
const selectedObject=computed(()=>objects.value.find(item=>item.code.toLowerCase()===props.selectedDeviceCode?.toLowerCase())??null)
const situationJudgement=computed(()=>{
  if(!props.frame)return props.emptyLabel || '暂无有效轨迹'
  if(observationOnly.value)return props.algorithmStatusText||'等待算法首帧'
  if (!props.updating && props.algorithmStatusText) return props.algorithmStatusText
  if(props.frame.algorithmCode==='ESCORT_GUARD')return ['THREAT_RESPONSE','COMPLETED'].includes(props.frame.phase)?'护航响应已建立':'护航编队运行中'
  return enclosure.value?'包围态势已形成':'包围态势建立中'
})
const metricCards=computed(()=>[
  {key:'uav',title:'UAV 编队质量',value:uavs.value.length>=3?metric(uavQuality.value??undefined,'%',0):'--',tone:'uav'},
  {key:'usv',title:usvQualityLabel.value,value:usvs.value.length>=3&&activeTarget.value?metric(usvQuality.value??undefined,'%',0):'--',tone:'usv'},
  {key:'distance',title:'目标平均距离',value:metric(latest(telemetry.distance),' m'),tone:'neutral'},
  {key:'minimumSpacing',title:'最小水平间距',value:metric(latest(telemetry.minimumSpacing),' m'),tone:'safe'},
  {key:'stability',title:'编队稳定度',value:metric(latest(telemetry.stability),'%',0),tone:'neutral'},
])
watch(()=>props.frame,()=>{
  // Never carry measurements over when a target, vehicle or entire frame vanishes.
  if (!activeTarget.value || !props.frame?.agents.length) {
    telemetry.distance = []
    telemetry.stability = []
    telemetry.minimumSpacing = []
  }
  if(!props.frame)return
  const nextScope=`${props.frame.missionId??'workspace'}:${props.frame.runId??'no-run'}`
  if(frameScope!==nextScope){frameScope=resetVehicleHistoriesForScope(frameScope,nextScope,vehicleHistories);Object.keys(targetHistories).forEach(k=>delete targetHistories[k]);telemetry.distance=[];telemetry.minimumSpacing=[];telemetry.stability=[]}
  for(const item of props.frame.agents){
    const history=vehicleHistories[item.code]||(vehicleHistories[item.code]=[])
    appendVehicleHistoryPoint(history,{x:item.x,y:item.y,positionAuthority:item.positionAuthority,coordinateFrame:props.frame.coordinateFrame??null,runId:props.frame.runId})
  }
  for(const item of visibleTargets.value){
    const list=targetHistories[item.code]||(targetHistories[item.code]=[]),last=list[list.length-1]
    if(!last||Math.hypot(last.x-item.x,last.y-item.y)>.06)list.push({x:item.x,y:item.y})
    if(list.length>520)list.splice(0,list.length-520)
  }
  if(activeTarget.value&&props.frame.agents.length){
    const agents=props.frame.agents,distances=agents.map(item=>Math.hypot(item.x-activeTarget.value!.x,item.y-activeTarget.value!.y)),pairs:number[]=[]
    for(let i=0;i<agents.length;i++)for(let j=i+1;j<agents.length;j++)pairs.push(Math.hypot(agents[i]!.x-agents[j]!.x,agents[i]!.y-agents[j]!.y))
    const mean=distances.reduce((a,b)=>a+b,0)/distances.length,sd=Math.sqrt(distances.reduce((s,v)=>s+(v-mean)**2,0)/distances.length)
    telemetry.distance.push(mean)
    if (pairs.length) {
      telemetry.minimumSpacing.push(Math.min(...pairs))
      telemetry.stability.push(Math.max(0,100-sd/Math.max(mean,1)*150))
    } else {
      telemetry.minimumSpacing = []
      telemetry.stability = []
    }
    for(const values of Object.values(telemetry))if(values.length>72)values.splice(0,values.length-72)
  }
},{immediate:true})

function placeThreat(event:MouseEvent){
  if(props.frame?.algorithmCode!=='ESCORT_GUARD')return
  const svg=event.currentTarget as SVGSVGElement,matrix=svg.getScreenCTM();if(!matrix)return
  const p=svg.createSVGPoint();p.x=event.clientX;p.y=event.clientY;const local=p.matrixTransform(matrix.inverse())
  if(local.x<plot.x||local.x>plot.x+plot.w||local.y<plot.y||local.y>plot.y+plot.h)return
  emit('placeThreat',bounds.value.minX+(local.x-plot.x)/plot.w*(bounds.value.maxX-bounds.value.minX),bounds.value.minY+(plot.y+plot.h-local.y)/plot.h*(bounds.value.maxY-bounds.value.minY))
}
</script>

<template>
  <section class="situation-hud">
    <header class="situation-summary">
      <div class="metric-grid">
        <article v-for="item in metricCards" :key="item.key" class="metric-card" :class="item.tone">
          <span>{{ item.title }}</span><strong>{{ item.value }}</strong>
          <small v-if="!frame">暂无数据</small>
          <small v-else-if="item.key==='uav'">{{ uavs.length }}/3 个轨迹点</small>
          <small v-else-if="item.key==='usv'">{{ usvs.length }}/3 个轨迹点</small>
          <small v-else-if="item.key==='minimumSpacing'">二维水平距离</small>
          <small v-else>按当前帧计算</small>
        </article>
      </div>
    </header>
    <div class="map-stage">
      <aside class="situation-side unit-panel">
        <div class="side-title"><span>作战单元</span><b>{{ objects.length }} 个目标</b></div>
        <dl class="unit-counts">
          <div><dt>UAV</dt><dd>{{ uavs.length }}/3</dd></div>
          <div><dt>USV</dt><dd>{{ usvs.length }}/3</dd></div>
          <div><dt>任务目标</dt><dd>{{ visibleTargets.length }}</dd></div>
        </dl>
        <div class="selected-unit">
          <span>当前观察</span>
          <strong>{{ selectedObject?.code.toUpperCase().replace('_','-') || '点击轨迹设备' }}</strong>
          <template v-if="selectedObject">
            <small>东向 {{ format(selectedObject.x,1) }} m</small>
            <small>北向 {{ format(selectedObject.y,1) }} m</small>
            <small>航向 {{ format(selectedObject.heading,0) }}°</small>
          </template>
        </div>
      </aside>
      <div class="map-shell">
        <svg class="map" :viewBox="`0 0 ${width} ${height}`" @dblclick="placeThreat">
        <defs><pattern id="hud-grid" width="64" height="64" patternUnits="userSpaceOnUse"><path d="M64 0H0V64" fill="none" stroke="#3a91a3" stroke-opacity=".14"/></pattern></defs>
        <rect :x="plot.x" :y="plot.y" :width="plot.w" :height="plot.h" class="water"/><rect :x="plot.x" :y="plot.y" :width="plot.w" :height="plot.h" fill="url(#hud-grid)"/>
        <path v-if="routePath" :d="routePath" class="route"/>
        <polygon v-if="frame?.algorithmCode==='GB_SFLA_CS'&&uavs.length===3&&enclosure" :points="polygon(uavs)" class="uav-form"/>
        <circle v-if="frame?.algorithmCode==='GB_SFLA_CS'&&usvs.length===3&&captureTarget&&enclosure" :cx="sx(captureTarget.x)" :cy="sy(captureTarget.y)" :r="ringRadius" class="usv-form"/>
        <g v-for="item in objects" :key="item.code">
          <template v-if="item.type==='UAV'||item.type==='USV'">
            <path v-for="(segment,index) in vehiclePaths(item.code)" :key="`old-${index}`" :d="segment" :stroke="color(item.type)" class="trail old"/>
            <path v-for="(segment,index) in vehiclePaths(item.code,true)" :key="`recent-${index}`" :d="segment" :stroke="color(item.type)" class="trail recent"/>
          </template>
          <template v-else><path :d="targetPath(item.code)" :stroke="color(item.type)" class="trail old"/><path :d="targetPath(item.code,true)" :stroke="color(item.type)" class="trail recent"/></template>
          <g class="marker" :class="{selected:item.code.toLowerCase()===selectedDeviceCode?.toLowerCase()}" @click.stop="emit('select',item.code.toLowerCase())">
            <circle :cx="sx(item.x)" :cy="sy(item.y)" :r="item.type.includes('TARGET')?7:5" :fill="color(item.type)"/>
            <line :x1="sx(item.x)" :y1="sy(item.y)" :x2="sx(item.x)+Math.cos(item.heading*Math.PI/180)*14" :y2="sy(item.y)-Math.sin(item.heading*Math.PI/180)*14" :stroke="color(item.type)"/>
            <text :x="sx(item.x)+10" :y="sy(item.y)-10" :fill="color(item.type)">{{ label(item) }}</text>
          </g>
        </g>
        </svg>
        <div v-if="!frame" class="trajectory-empty" role="status">{{ emptyLabel || '暂无有效轨迹' }}</div>
      </div>
      <aside class="situation-side target-panel">
        <div class="side-title"><span>态势摘要</span><b>{{ !frame ? '暂无数据' : observationOnly ? '仅观察' : phaseLabel }}</b></div>
        <div class="judgement"><i :class="{ready:enclosure}"/><span>{{ situationJudgement }}</span></div>
        <dl class="target-data">
          <div><dt>帧序号</dt><dd>{{ frame ? 'SEQ ' + frame.sequence : '—' }}</dd></div>
          <div><dt>目标东向</dt><dd>{{ format(activeTarget?.x,1) }} m</dd></div>
          <div><dt>目标北向</dt><dd>{{ format(activeTarget?.y,1) }} m</dd></div>
        </dl>
        <div class="legend">
          <span><i class="uav"/>UAV</span><span><i class="usv"/>USV</span><span><i class="target"/>任务目标 / 敌船</span>
        </div>
      </aside>
    </div>
    <footer v-if="!observationOnly" class="phase">
      <div class="phase-title"><span>任务阶段</span><b>{{ phaseLabel }}</b></div>
      <div class="arc"><i :style="{width:`${phaseIndex/(steps.length-1)*100}%`}"/></div>
      <ol><li v-for="(step,index) in steps" :key="step" :class="{active:index<=phaseIndex,current:index===phaseIndex}"><i/>{{ step }}</li></ol>
    </footer>
    <footer v-else class="phase"><div class="phase-title"><span>任务阶段</span><b>{{ algorithmStatusText || '等待算法首帧' }}</b></div></footer>
  </section>
</template>

<style scoped>
.situation-hud{display:grid;grid-template-rows:auto minmax(0,1fr) auto;width:100%;height:100%;min-height:560px;overflow:hidden;background:var(--ui-tile);color:var(--ui-ink)}
.situation-summary{padding:10px 12px;border-bottom:1px solid var(--ui-line);background:var(--ui-panel)}
.phase{display:grid;grid-template-rows:auto 8px auto;align-content:center;min-width:0;padding:8px 18px 10px;border-top:1px solid var(--ui-line);background:var(--ui-panel)}
.phase-title{display:flex;align-items:center;justify-content:space-between;margin-bottom:5px}
.phase-title span{color:var(--ui-muted);font-size:11px;letter-spacing:.12em}
.phase-title b{color:var(--ui-blue);font-size:11px}
.arc{height:2px;background:var(--ui-line)}
.arc i{display:block;height:100%;background:var(--ui-blue);box-shadow:none}
.phase ol{display:flex;justify-content:space-between;margin:2px 0 0;padding:0;list-style:none}
.phase li{display:grid;justify-items:center;gap:3px;color:var(--ui-muted);font-size:11px;white-space:nowrap}
.phase li i{width:5px;height:5px;border:1px solid var(--ui-muted);border-radius:50%;background:var(--ui-panel)}
.phase li.active{color:var(--ui-blue)}
.phase li.active i{border-color:var(--ui-blue);background:var(--ui-blue)}
.phase li.current{color:var(--ui-ink);font-weight:800}
.metric-grid{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:7px}
.metric-card{display:grid;grid-template-columns:1fr auto;align-content:center;gap:3px 8px;min-width:0;padding:8px 10px;border:1px solid var(--ui-line);border-radius:6px;background:var(--ui-tile)}
.metric-card span{overflow:hidden;color:var(--ui-text);font-size:11px;white-space:nowrap;text-overflow:ellipsis}
.metric-card strong{grid-row:1/3;grid-column:2;color:var(--ui-ink);font-size:14px}
.metric-card small{color:var(--ui-muted);font-size:11px}
.metric-card.uav{border-color:#f4cda2}
.metric-card.uav strong{color:var(--ui-warn)}
.metric-card.usv{border-color:#f4cbd0}
.metric-card.usv strong{color:var(--ui-danger)}
.metric-card.safe strong{color:var(--ui-ok)}
.map-stage{display:grid;grid-template-columns:210px minmax(0,1fr) 210px;gap:10px;min-height:0;padding:10px 12px}
.map-shell{border-radius:8px;position:relative;min-width:0;min-height:0;overflow:hidden;border:1px solid var(--ui-line);background:#031821}
.map{display:block;width:100%;height:100%}
.trajectory-empty{position:absolute;inset:0;display:grid;place-items:center;color:#c4e2f5;font-size:14px;pointer-events:none}
.situation-side{border-radius:8px;display:flex;min-height:0;flex-direction:column;gap:12px;padding:14px;border:1px solid var(--ui-line);background:var(--ui-panel)}
.side-title{display:grid;gap:3px;padding-bottom:9px;border-bottom:1px solid var(--ui-line)}
.side-title span{color:var(--ui-blue);font-size:11px;letter-spacing:.14em}
.side-title b{color:var(--ui-ink);font-size:12px}
.unit-counts,.target-data{display:grid;gap:6px;margin:0}
.unit-counts div,.target-data div{border-radius:6px;display:flex;align-items:center;justify-content:space-between;padding:8px;border:1px solid var(--ui-line);background:var(--ui-tile)}
.unit-counts dt,.target-data dt{color:var(--ui-muted);font-size:11px}
.unit-counts dd,.target-data dd{margin:0;color:var(--ui-ink);font-size:11px;font-weight:800}
.selected-unit{border-radius:6px;display:grid;gap:7px;margin-top:auto;padding:11px;border:1px solid #c4d3fa;background:var(--ui-selected)}
.selected-unit span{color:var(--ui-muted);font-size:11px}
.selected-unit strong{color:var(--ui-blue);font-size:14px}
.selected-unit small{color:var(--ui-text);font-size:11px}
.judgement{border-radius:6px;display:flex;align-items:center;gap:8px;padding:9px;border:1px solid var(--ui-line);background:var(--ui-tile);color:var(--ui-text);font-size:11px}
.judgement i{width:7px;height:7px;border-radius:50%;background:#d98224;box-shadow:none}
.judgement i.ready{background:var(--ui-ok);box-shadow:none}
.legend{display:grid;gap:8px;margin-top:auto;padding-top:10px;border-top:1px solid var(--ui-line)}
.legend span{display:flex;align-items:center;gap:8px;color:var(--ui-text);font-size:11px}
.legend i{width:8px;height:8px;border-radius:50%}.legend .uav{background:#ffc83d}.legend .usv{background:#ff646d}.legend .target{background:#3fc9f2}.water{fill:#031821;stroke:#23616e}.route{fill:none;stroke:#45d6e8;stroke-width:2;stroke-dasharray:8 6}.trail{fill:none;stroke-width:1.8}.trail.old{opacity:.18}.trail.recent{opacity:.84}.uav-form{fill:#ffc83d0b;stroke:#ffc83d;stroke-width:1.5;stroke-dasharray:7 5}.usv-form{fill:#ff646d09;stroke:#ff646d;stroke-width:1.5;stroke-dasharray:7 5}.marker{cursor:pointer}.marker text{font-size:10px;font-weight:800;paint-order:stroke;stroke:#020b11;stroke-width:3px}.marker.selected circle{stroke:#fff;stroke-width:2.5}.waiting{fill:#6f999f;font-size:15px}
@media(max-width:1280px){.metric-grid{grid-template-columns:repeat(5,minmax(100px,1fr))}.map-stage{grid-template-columns:170px minmax(0,1fr) 170px}.situation-side{padding:10px}.situation-hud{min-height:620px}}
@media(max-width:980px){.map-stage{grid-template-columns:1fr}.situation-side{display:none}}
@media(max-width:900px){.metric-grid{grid-template-columns:repeat(3,minmax(0,1fr))}.situation-hud{min-height:680px}}
</style>
