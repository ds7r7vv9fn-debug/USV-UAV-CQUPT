import type { RuntimeCommandType } from '@/api/runtimeControl'
import type { RuntimeNode } from '@/types/monitoring'
import type { GatewayEnvelope, PoseBatchPayload } from '@/types/realtime'
import { normalizeNodeCode, type NodeCommunicationRow } from './nodeCommunication'

const NON_LIVE_SOURCE = /mock|unity|virtual|algorithm|browser|replay|demo|simulat|gazebo|history|playback|(?:^|[-_.])sim(?:$|[-_.])/i
const POSE_TIMEOUT_MS = 3000

export const expectedObservationDevices = [
  { code: 'uav-01', name: '真实机载电脑', type: 'UAV' as const },
  { code: 'uav-02', name: '协同无人机 2', type: 'UAV' as const },
  { code: 'uav-03', name: '协同无人机 3', type: 'UAV' as const },
  { code: 'usv-01', name: '协同无人艇 1', type: 'USV' as const },
  { code: 'usv-02', name: '协同无人艇 2', type: 'USV' as const },
  { code: 'usv-03', name: '协同无人艇 3', type: 'USV' as const },
]

export function overviewPoseStatus(
  batch: GatewayEnvelope<PoseBatchPayload> | null | undefined,
  connected: boolean,
  now: number,
  expectedCodes: string[],
) {
  if (!connected) return { count: 0, label: '链路断开' }
  if (!batch) return { count: 0, label: '待数据' }
  const { payload, source } = batch
  if (!Array.isArray(payload?.vehicles)) return { count: 0, label: '待有效位姿' }
  if (typeof source !== 'string' || !source.trim()) return { count: 0, label: '来源未知' }
  if (NON_LIVE_SOURCE.test(source) || /^ROS_WEBSOCKET$/i.test(source)) return { count: 0, label: '非实时源' }
  const at = Date.parse(batch.timestamp || payload.snapshotTime || '')
  const elapsed = now - at
  if (!Number.isFinite(elapsed) || elapsed < 0) return { count: 0, label: '时间异常' }
  if (elapsed > POSE_TIMEOUT_MS) return { count: 0, label: '位姿过期' }
  // A protobuf scalar omitted by a gateway gets decoded as zero.
  const threshold = payload.freshnessThresholdMs && payload.freshnessThresholdMs > 0
    ? Math.min(payload.freshnessThresholdMs, POSE_TIMEOUT_MS) : POSE_TIMEOUT_MS
  if (elapsed > threshold) return { count: 0, label: '位姿过期' }
  const expected = new Set(expectedCodes.map(normalizeNodeCode))
  const excluded = new Set([...(payload.staleDeviceCodes ?? []), ...(payload.missingDeviceCodes ?? [])]
    .map(normalizeNodeCode))
  const valid = new Set<string>()
  for (const sample of payload.vehicles ?? []) {
    if (typeof sample?.deviceCode !== 'string') continue
    if (sample.sourceTimestamp) {
      const sourceAge = now - Date.parse(sample.sourceTimestamp)
      if (!Number.isFinite(sourceAge) || sourceAge < -1000 || sourceAge > threshold) continue
    }
    const code = normalizeNodeCode(sample.deviceCode ?? '')
    const position = sample.localPositionEnuM
    if (!expected.has(code) || excluded.has(code) || sample.fresh === false || sample.positionValid === false
      || !position || ![position.x, position.y, position.z].every(Number.isFinite)) continue
    if (sample.ageMs != null && (!Number.isFinite(sample.ageMs) || sample.ageMs < 0
      || sample.ageMs + elapsed > threshold)) continue
    valid.add(code)
  }
  return { count: valid.size, label: valid.size ? '实时' : '待有效位姿' }
}

export function overviewUnityStatus(channel: {
  connected: boolean
  platformReady: boolean
  controlsReady: boolean
  error: string
}) {
  const ready = channel.connected && channel.platformReady && !channel.error
  const controlReady = ready && channel.controlsReady
  const label = channel.error ? '故障' : !channel.connected ? '等待' : !ready ? '初始化中'
    : controlReady ? '已就绪' : '控制未就绪'
  return { ready, controlReady, label }
}

export function currentControlState(node: RuntimeNode | undefined, now: number) {
  const age = now - Date.parse(node?.controlStateReceivedAt ?? '')
  if (!Number.isFinite(age) || age < 0 || age > 2000
    || node?.controlStateFresh !== true || node.controlConnectionState !== 'ONLINE') return 'UNKNOWN'
  return node.controlOperationalState?.trim().toUpperCase() || 'UNKNOWN'
}

export function overviewDeviceConnection(row: NodeCommunicationRow, node?: RuntimeNode): NodeCommunicationRow {
  if (row.state !== 'online' || !node) return row
  // RuntimeStateService also emits ROS_WEBSOCKET heartbeats for Gazebo.
  if (NON_LIVE_SOURCE.test(node.instanceId ?? '') || NON_LIVE_SOURCE.test(node.telemetrySource ?? '')) {
    return {
      ...row, state: 'unknown', stateLabel: '仿真', qualityPercent: null, bars: 0,
      qualityLabel: '待检测', reason: '当前为仿真或回放数据，无法确认实机在线',
    }
  }
  return row
}

export function overviewTelemetry(node: RuntimeNode, row: NodeCommunicationRow) {
  if (row.state !== 'online') return { live: false, label: '暂无遥测' }
  const source = (node.telemetrySource || node.source).trim().toUpperCase()
  if (!['ROS_WEBSOCKET', 'ROS_GATEWAY_V1'].includes(source)) {
    return { live: false, label: NON_LIVE_SOURCE.test(source) ? '非实时源' : '来源未知' }
  }
  const at = Date.parse(node.telemetryAt ?? '')
  // LocalDateTime is server-local. Compare the two server timestamps, then
  // advance by the heartbeat age from the same monitoring snapshot.
  const age = Date.parse(node.lastHeartbeatAt ?? '') - at + (row.heartbeatAgeSeconds ?? 0) * 1000
  if (!Number.isFinite(age)) return { live: false, label: '等待遥测' }
  if (node.telemetryStale !== false || age > 15000 || age < -1000) return { live: false, label: '遥测过期' }
  return { live: true, label: '实时遥测' }
}

export function isUsvSafetyStop(command: RuntimeCommandType) {
  return command === 'USV_STOP' || command === 'USV_EMERGENCY_STOP'
}

export function overviewCommandBlock(
  command: RuntimeCommandType,
  device: { communication: NodeCommunicationRow } | undefined,
  busy: boolean,
) {
  if (!device) return '未找到设备'
  if (isUsvSafetyStop(command)) return ''
  if (busy) return '上一条指令执行中'
  const row = device.communication
  if (row.state !== 'online') return row.reason
  return ''
}

export function overviewMissionBlock(options: {
  state: string
  busy: boolean
  prepare: boolean
  canRetry: boolean
  controls: boolean
  real: boolean
  poseCount: number
  expectedCount: number
}) {
  const { state, busy, prepare, canRetry, controls, real, poseCount, expectedCount } = options
  if (busy || state === 'STARTING' || state === 'CANCELLING') return '任务指令处理中'
  if (prepare || canRetry) return ''
  if (!controls) return 'Unity 控制桥未就绪'
  if (state === 'RUNNING') return ''
  if (state !== 'READY' && !(state === 'IDLE' && real)) return '当前任务不可启动'
  if (real && poseCount < expectedCount) return `等待 ROS 实时位姿 ${poseCount}/${expectedCount}`
  return ''
}
