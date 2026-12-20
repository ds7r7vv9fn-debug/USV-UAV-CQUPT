import { describe, expect, it } from 'vitest'
import type { RuntimeNode } from '../../types/monitoring'
import type { GatewayEnvelope, PoseBatchPayload } from '../../types/realtime'
import { buildNodeCommunicationRows, isRuntimeNodeList } from '../nodeCommunication'
import {
  currentControlState, overviewCommandBlock, overviewDeviceConnection,
  overviewMissionBlock, overviewPoseStatus, overviewTelemetry, overviewUnityStatus,
} from '../overviewStatus'

const now = Date.parse('2026-01-01T08:00:00Z')
const stamp = (offset = 0) => new Date(now + offset).toISOString()
const expected = ['uav-01', 'uav-02', 'uav-03', 'usv-01', 'usv-02', 'usv-03']
const sample = (deviceCode: string) => ({
  deviceCode, fresh: true, positionValid: true, localPositionEnuM: { x: 1, y: 0, z: 2 },
})
const batch: GatewayEnvelope<PoseBatchPayload> = {
  version: '1', type: 'telemetry.pose_batch', source: 'ros-gateway-v1',
  timestamp: stamp(), sequence: 1, streamId: 'poses', payload: { vehicles: expected.map(sample) },
}
const node: RuntimeNode = {
  id: 1, code: 'uav-01', name: 'UAV #1', type: 'UAV', source: 'ROS_GATEWAY_V1',
  host: null, port: null, endpoint: '', rosNamespace: null, detail: null, instanceId: 'ros-gateway-v1',
  status: 'ONLINE', lastHeartbeatAt: stamp(), heartbeatAgeSeconds: 0, linkQualityPercent: 100,
  positionX: 1, positionY: 0, positionZ: 2, telemetryAt: stamp(), telemetryStale: false,
  controlStateFresh: true, controlStateReceivedAt: stamp(), controlConnectionState: 'ONLINE',
  controlOperationalState: 'GROUNDED',
}
function connection(record = node, available = true, elapsed = 0) {
  const row = buildNodeCommunicationRows([record.code], [record], now + elapsed, now, available)[0]!
  return overviewDeviceConnection(row, record)
}

describe('总览实时位姿', () => {
  it('区分空列表和损坏的监测响应', () => {
    expect(isRuntimeNodeList([node])).toBe(true)
    expect(isRuntimeNodeList([])).toBe(true)
    for (const bad of [null, {}, [null], [{...node, source: null}]]) expect(isRuntimeNodeList(bad)).toBe(false)
  })
  it('尊重源时间戳和网关更短的过期时限', () => {
    const payload = { freshnessThresholdMs: 500, vehicles: [
      { ...sample('uav-01'), sourceTimestamp: stamp(-600) }, sample('uav-02'),
    ] }
    expect(overviewPoseStatus({ ...batch, payload }, true, now, expected).count).toBe(1)
    expect(overviewPoseStatus({ ...batch, payload }, true, now+501, expected).count).toBe(0)
    expect(overviewPoseStatus({ ...batch, source: 'ROS_WEBSOCKET' }, true, now, expected).count).toBe(0)
  })
  it('只计入预期设备的唯一有效位姿，忽略重复别名、无效坐标、过期和缺失设备', () => {
    expect(overviewPoseStatus(batch, true, now, expected).count).toBe(6)
    const payload = {
      vehicles: [sample('uav-01'), sample('UAV_1'), sample('UAV-99'), sample('usv-01'), sample('usv-02'),
        { ...sample('uav-02'), localPositionEnuM: { x: NaN, y: 2, z: 1 } },
        { ...sample('uav-03'), fresh: false }, { ...sample('usv-03'), ageMs: 4000 }],
      staleDeviceCodes: ['USV_1'], missingDeviceCodes: ['usv-02'],
    }
    expect(overviewPoseStatus({ ...batch, payload }, true, now, expected).count).toBe(1)
  })
  it('断连、仿真、时间异常和旧批次不能进入实机就绪状态', () => {
    expect(overviewPoseStatus(batch, false, now, expected).count).toBe(0)
    expect(overviewPoseStatus(batch, true, now + 3001, expected).count).toBe(0)
    for (const override of [{ timestamp: 'bad' }, { timestamp: stamp(8000) }, { source: 'unity-mock' }, { source: '' }]) {
      expect(overviewPoseStatus({ ...batch, ...override }, true, now, expected).count).toBe(0)
    }
  })
})

describe('总览节点与控制状态', () => {
  it('明确离线、缺失、过期和查询失败都不能沿用上次在线与信号', () => {
    for (const row of [connection({ ...node, status: 'OFFLINE' }), connection(node, false),
      connection(node, true, 6500), connection({ ...node, controlConnectionState: 'OFFLINE' }),
      connection({ ...node, source: 'UNITY_SCENE' }), connection({ ...node, instanceId: 'gazebo' })]) {
      expect(row.state).not.toBe('online')
      expect(row.qualityPercent).toBeNull()
      expect(overviewTelemetry(node, row).live).toBe(false)
      expect(overviewCommandBlock('UAV_TAKEOFF', { communication: row }, false)).toBeTruthy()
    }
  })
  it('控制状态和设备遥测按各自的时间独立过期', () => {
    expect(overviewTelemetry(node, connection()).live).toBe(true)
    expect(overviewTelemetry({ ...node, telemetryAt: stamp(-14000) }, connection(node, true, 2000)).live).toBe(false)
    expect(overviewTelemetry({ ...node, telemetrySource: 'UNKNOWN' }, connection()).live).toBe(false)
    expect(currentControlState(node, now)).toBe('GROUNDED')
    expect(currentControlState(node, now + 2001)).toBe('UNKNOWN')
    expect(currentControlState({ ...node, controlStateReceivedAt: 'invalid' }, now)).toBe('UNKNOWN')
    expect(currentControlState({ ...node, controlStateReceivedAt: stamp(5000) }, now)).toBe('UNKNOWN')
  })
  it('普通控制要有当前在线证据，停止推进与紧急停止保留原有例外', () => {
    const online = { communication: connection() }
    const offline = { communication: connection({ ...node, code: 'usv-01', type: 'USV', status: 'OFFLINE' }) }
    expect(overviewCommandBlock('UAV_TAKEOFF', online, false)).toBe('')
    expect(overviewCommandBlock('UAV_TAKEOFF', online, true)).toBeTruthy()
    expect(overviewCommandBlock('USV_DEPART', offline, false)).toBeTruthy()
    expect(overviewCommandBlock('USV_STOP', offline, true)).toBe('')
    expect(overviewCommandBlock('USV_EMERGENCY_STOP', offline, true)).toBe('')
  })
})

describe('总览准备与启动', () => {
  it('Unity 桥接连接后仍需初始化完成和控制权限', () => {
    const channel = { connected: true, platformReady: false, controlsReady: true, error: '' }
    expect(overviewUnityStatus(channel).ready).toBe(false)
    expect(overviewUnityStatus({ ...channel, platformReady: true }).controlReady).toBe(true)
    expect(overviewUnityStatus({ ...channel, platformReady: true, controlsReady: false }).controlReady).toBe(false)
    expect(overviewUnityStatus({ ...channel, platformReady: true, error: 'failed' }).ready).toBe(false)
  })
  it('准备与重试不要求位姿，启动需全部就绪，运行中终止不要求位姿', () => {
    const offline = {
      busy: false, prepare: false, canRetry: false, controls: false, real: true, poseCount: 0, expectedCount: 6,
    }
    expect(overviewMissionBlock({ ...offline, state: 'IDLE', prepare: true })).toBe('')
    expect(overviewMissionBlock({ ...offline, state: 'FAILED', canRetry: true })).toBe('')
    expect(overviewMissionBlock({ ...offline, state: 'RUNNING', controls: true })).toBe('')
    for (const state of ['IDLE', 'READY']) {
      const ready = { ...offline, state, controls: true, poseCount: 6 }
      expect(overviewMissionBlock({ ...ready, poseCount: 5 })).toContain('5/6')
      expect(overviewMissionBlock({ ...ready, controls: false })).toContain('Unity')
      expect(overviewMissionBlock(ready)).toBe('')
    }
  })
})
