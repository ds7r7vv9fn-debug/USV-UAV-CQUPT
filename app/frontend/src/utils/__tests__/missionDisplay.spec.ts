import { describe, expect, it } from 'vitest'
import type { RuntimeNode } from '@/types/monitoring'
import { algorithmDisplay, verifiedOnlineCount } from '../missionDisplay'

describe('协同态势数据真实性', () => {
  const now = 10000
  const node = {
    code:'uav-01', name:'无人机', type:'UAV', status:'ONLINE', source:'ROS_GATEWAY_V1', endpoint:'',
    lastHeartbeatAt:'2026-01-01T08:00:00Z', heartbeatAgeSeconds:0,
  } as RuntimeNode
  it('设备计数只使用可核实的心跳，错误来源、过期快照、重复标识均不算在线', () => {
    expect(verifiedOnlineCount([node], now, now)).toBe(1)
    expect(verifiedOnlineCount([node], now, now+7000)).toBeNull()
    expect(verifiedOnlineCount([node, {...node, code:'UAV_001'}], now, now)).toBeNull()
    expect(verifiedOnlineCount([{...node,source:'UNITY_WEBGL'}], now, now)).toBeNull()
    expect(verifiedOnlineCount([{...node,instanceId:'gazebo'}], now, now)).toBeNull()
    expect(verifiedOnlineCount([], null, now)).toBeNull()
  })
  it('单次历史查询与已结束的运行批次不显示帧更新中', () => {
    expect(algorithmDisplay('LIVE', now, now, true, false, false)).toBe('历史算法帧')
    expect(algorithmDisplay('LIVE', now, now, true, true, true)).toBe('历史算法帧')
    expect(algorithmDisplay('WAITING_FIRST_FRAME', null, now, false, false, false)).toBe('暂无运行批次')
  })
  it('没有新序号时，轮询成功也不能让旧帧保鲜', () => {
    expect(algorithmDisplay('LIVE', now, now, true, true, false)).toBe('算法帧更新中')
    expect(algorithmDisplay('LIVE', now, now+3001, true, true, false)).toBe('算法帧未更新')
    expect(algorithmDisplay('POLL_FAILED', now, now, true, true, false)).toBe('算法帧获取失败')
  })
})
