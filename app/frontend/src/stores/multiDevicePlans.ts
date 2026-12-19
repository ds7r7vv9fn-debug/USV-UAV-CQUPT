import { defineStore } from 'pinia'
import { computed, ref, watch } from 'vue'
import { useAuthStore } from './auth'
import { normalizePlatformDeviceCode } from './platformWaypoint'
import { createGroundPlan, parseGroundPlan, serializeGroundPlan, type GroundPlan } from '@/utils/groundStationPlan'

const PREFIX='ground-station.real-multi-plans.v1:'
export const useMultiDevicePlansStore=defineStore('real-multi-device-plans',()=>{
  const auth=useAuthStore()
  const account=computed(()=>auth.user?.username??null)
  const drafts=ref<Record<string,GroundPlan>>({})
  const storageIssue=ref('')
  let loading=false
  watch(account,username=>{
    loading=true;drafts.value={};storageIssue.value=''
    try {
      const raw=username?localStorage.getItem(PREFIX+username):null
      if(raw){
        if(raw.length>8*1024*1024)throw new Error('Oversized device draft record')
        const data:unknown=JSON.parse(raw)
        if(!data || typeof data!=='object' || Array.isArray(data))throw new Error('Invalid device drafts')
        const recovered:Record<string,GroundPlan>={}
        for(const [code,source] of Object.entries(data)){
          if(!/^[a-z0-9][a-z0-9_-]{0,47}$/.test(code) || ['__proto__','constructor','prototype'].includes(code) || typeof source!=='string')throw new Error('Invalid device draft')
          recovered[code]=parseGroundPlan(source)
        }
        drafts.value=recovered
      }
    } catch {storageIssue.value='真实设备任务草稿恢复失败，请检查或重新规划。'}
    finally {loading=false}
  },{immediate:true,flush:'sync'})
  watch(drafts,plans=>{
    if(loading || !account.value)return
    try {
      localStorage.setItem(PREFIX+account.value,JSON.stringify(Object.fromEntries(Object.entries(plans).map(([code,plan])=>[code,serializeGroundPlan(plan)]))))
      storageIssue.value=''
    } catch {storageIssue.value='真实设备任务草稿未保存，请检查浏览器存储。'}
  },{deep:true,flush:'sync'})
  function ensureDevice(rawCode:string,type:'UAV'|'USV'){
    const code=normalizePlatformDeviceCode(rawCode)
    if(!/^[a-z0-9][a-z0-9_-]{0,47}$/.test(code) || ['__proto__','constructor','prototype'].includes(code))throw new Error('设备编号无效')
    if(!Object.prototype.hasOwnProperty.call(drafts.value,code))drafts.value[code]={...createGroundPlan(),name:code+' 任务',altitudeM:type==='USV'?0:50}
    return drafts.value[code]!
  }
  return {drafts,storageIssue,ensureDevice}
})
