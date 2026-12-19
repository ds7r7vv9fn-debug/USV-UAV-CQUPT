import type { GroundPlan } from './groundStationPlan'
import type { GroundMissionItem } from '@/api/groundStation'
import { prepareWaypointRehearsal } from './waypointRehearsal'
export function prepareFcuMission(plan: GroundPlan): GroundMissionItem[] {
  prepareWaypointRehearsal(plan)
  if (plan.fence.length || plan.rally.length) throw new Error('本次只下发航线；请先移除围栏和集结点，避免误以为它们已写入飞控。')
  if (plan.speedMps > 20) throw new Error('本机测试任务巡航速度上限为 20 m/s。')
  const rows: GroundMissionItem[] = plan.items.map((p,index) => ({
    seq:index,frame:3,command:p.kind==='takeoff'?22:p.kind==='roi'?195:16,current:0,autocontinue:1,
    x:Math.round(p.lat*1e7),y:Math.round(p.lon*1e7),z:p.altitudeM,param1:0,param2:0,param3:0,param4:null,
  }))
  rows.splice(1,0,{seq:1,frame:2,command:178,current:0,autocontinue:1,x:0,y:0,z:0,param1:1,param2:plan.speedMps,param3:-1,param4:0})
  if (plan.returnToLaunch) rows.push({seq:rows.length,frame:2,command:20,current:0,autocontinue:1,x:0,y:0,z:0,param1:0,param2:0,param3:0,param4:0})
  if (rows.length > 254 || rows.some(r=>r.z===null || r.z<0 || r.z>120)) throw new Error('本机测试任务须不超过 254 项，高度范围 0–120 m。')
  return rows.map((r,seq)=>({...r,seq}))
}

