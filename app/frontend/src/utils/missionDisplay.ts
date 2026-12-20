import type { RuntimeNode } from '@/types/monitoring'
import { buildNodeCommunicationRows, normalizeNodeCode } from './nodeCommunication'
import { expectedObservationDevices, overviewDeviceConnection } from './overviewStatus'

export const observationCodes = expectedObservationDevices.map(device => device.code)

export function verifiedOnlineCount(nodes: RuntimeNode[], observedAt: number | null, now: number) {
  const rows = buildNodeCommunicationRows(observationCodes, nodes, now, observedAt, observedAt !== null)
    .map(row => overviewDeviceConnection(row, nodes.find(node => normalizeNodeCode(node.code) === normalizeNodeCode(row.code))))
  return rows.every(row => row.state === 'unknown') ? null : rows.filter(row => row.state === 'online').length
}

export type AlgorithmFrameState = 'WAITING_FIRST_FRAME' | 'NO_RUNTIME' | 'POLL_FAILED' | 'HISTORY_UNAVAILABLE' | 'LIVE'

export function algorithmDisplay(state: AlgorithmFrameState, receivedAt: number | null,
  now: number, hasRun: boolean, running: boolean, terminal: boolean) {
  if (!hasRun) return '暂无运行批次'
  if (state === 'POLL_FAILED') return '算法帧获取失败'
  if (state === 'HISTORY_UNAVAILABLE') return '历史帧不可用'
  if (state === 'NO_RUNTIME') return '无算法实例'
  if (terminal || !running) return receivedAt === null ? '暂无算法帧' : '历史算法帧'
  if (receivedAt === null) return '等待算法首帧'
  // A successful poll with an empty result must not renew the previous frame.
  return now - receivedAt > 3000 ? '算法帧未更新' : '算法帧更新中'
}
