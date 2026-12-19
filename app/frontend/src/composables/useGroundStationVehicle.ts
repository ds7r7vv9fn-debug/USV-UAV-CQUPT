import { computed, onBeforeUnmount, onMounted, ref, watch, type InjectionKey } from 'vue'

import { isRealtimeEnvelopeApplicable, poseBatchTimestampMs } from '@/services/realtimeTrajectoryAdapter'
import { fetchGroundStation, type GroundDevice, type GroundSnapshot } from '@/api/groundStation'
import { useMonitoringStore } from '@/stores/monitoring'
import { normalizePlatformDeviceCode, usePlatformWaypointStore } from '@/stores/platformWaypoint'
import { useRealMissionRuntimeStore } from '@/stores/realMissionRuntime'
import { useRealtimeStore } from '@/stores/realtime'
import type { MapCoordinate } from '@/types/groundStationMap'

const POSE_TTL_MS = 3_000
const NODE_TELEMETRY_TTL_MS = 15_000

export function groundTelemetryOnline(device: GroundDevice, receivedAt: number, now: number) {
  const elapsed = now - receivedAt
  const age = device.heartbeatAgeMs
  return device.online && elapsed >= 0 && elapsed <= 5_000
    && typeof age === 'number' && age >= 0 && age + elapsed <= 5_000
}

export function groundPositionFresh(device: GroundDevice, receivedAt: number, now: number) {
  return groundTelemetryOnline(device, receivedAt, now) && device.positionValid
    && typeof device.positionAgeMs === 'number' && device.positionAgeMs >= 0
    && device.positionAgeMs + now - receivedAt <= 5_000
}

function mapCoordinate(lat?: number | null, lon?: number | null): MapCoordinate | null {
  if (typeof lat !== 'number' || typeof lon !== 'number'
    || !Number.isFinite(lat) || !Number.isFinite(lon)
    || Math.abs(lat) > 85.05112878 || Math.abs(lon) > 180) return null
  return { lat, lon }
}

export function useGroundStationVehicle() {
  const monitoring = useMonitoringStore()
  const realtime = useRealtimeStore()
  const mission = useRealMissionRuntimeStore()
  const waypoint = usePlatformWaypointStore()
  const clock = ref(Date.now())
  const track = ref<MapCoordinate[]>([])
  const adapterSnapshot = ref<GroundSnapshot>()
  const adapterCheckedAt = ref(0)
  const adapterError = ref('')
  const adapterLoading = ref(false)
  let mounted = false
  let timer: ReturnType<typeof setInterval> | undefined
  let adapterTimer: ReturnType<typeof setInterval> | undefined

  const adapterOnline = computed(() => !!adapterSnapshot.value?.adapterOnline
    && clock.value - adapterCheckedAt.value >= 0 && clock.value - adapterCheckedAt.value <= 5_000)

  async function refreshAdapter() {
    if (adapterLoading.value) return
    adapterLoading.value = true
    try {
      const next = await fetchGroundStation()
      if (!mounted) return
      adapterCheckedAt.value = Date.now()
      clock.value = Date.now()
      adapterSnapshot.value = next
      adapterError.value = ''
    } catch {
      if (mounted) {
        adapterSnapshot.value = undefined
        adapterError.value = '本机遥测适配器暂不可用，正在重试。'
      }
    } finally { adapterLoading.value = false }
  }

  const devices = computed(() => monitoring.nodes.filter(node => node.type === 'UAV' || node.type === 'USV').map(node => {
    const matches = adapterSnapshot.value?.devices.filter(device => normalizePlatformDeviceCode(device.deviceCode)
      === normalizePlatformDeviceCode(node.code) && device.type === node.type) ?? []
    const device = matches.length === 1 ? matches[0] : undefined
    if (!device) return node
    const online = adapterOnline.value && groundTelemetryOnline(device, adapterCheckedAt.value, clock.value)
    const valid = online && groundPositionFresh(device, adapterCheckedAt.value, clock.value)
    return { ...node, status: online ? 'ONLINE' as const : 'OFFLINE' as const,
      name: device.displayName || node.name,
      latitude: valid ? device.latitude ?? null : null, longitude: valid ? device.longitude ?? null : null,
      batteryLevel: online ? device.batteryPercent ?? null : null,
      telemetryAt: online ? new Date(adapterCheckedAt.value - (device.heartbeatAgeMs ?? 0)).toISOString() : null,
      telemetryStale: !online,
    }
  }))
  const selectedDeviceCode = computed({
    get: () => waypoint.selectedDeviceCode,
    set: waypoint.setSelectedDeviceCode,
  })
  const selected = computed(() => {
    const matches = devices.value.filter(node => normalizePlatformDeviceCode(node.code) === selectedDeviceCode.value)
    return matches.length === 1 ? matches[0] : undefined
  })
  const connected = computed(() => adapterOnline.value || realtime.connected)
  const adapterDevice = computed(() => {
    if (!adapterOnline.value || !selected.value) return undefined
    const matches = adapterSnapshot.value?.devices.filter(device => normalizePlatformDeviceCode(device.deviceCode)
      === selectedDeviceCode.value && device.type === selected.value?.type) ?? []
    const device = matches.length === 1 ? matches[0] : undefined
    return device && groundTelemetryOnline(device, adapterCheckedAt.value, clock.value) ? device : undefined
  })
  const deviceOnline = computed(() => selected.value?.status === 'ONLINE')
  const telemetryFresh = computed(() => {
    const node = selected.value
    if (!deviceOnline.value || node?.telemetryStale !== false || !node.telemetryAt) return false
    const age = clock.value - Date.parse(node.telemetryAt)
    return age >= 0 && age <= NODE_TELEMETRY_TTL_MS
  })
  const sample = computed(() => {
    const batch = realtime.poseBatch
    if (!deviceOnline.value || !connected.value || !batch
      || !isRealtimeEnvelopeApplicable(batch, {
        missionId: mission.currentMissionId,
        runId: mission.currentRunId,
      }, 'OBSERVATION')) return undefined
    const timestamp = poseBatchTimestampMs(batch)
    const age = clock.value - timestamp
    if (timestamp <= 0 || age < -1_000 || age > POSE_TTL_MS) return undefined
    const vehicle = batch.payload.vehicles.find(pose => normalizePlatformDeviceCode(pose.deviceCode) === selectedDeviceCode.value)
    if (!vehicle || vehicle.fresh === false || vehicle.positionValid === false) return undefined
    if (typeof vehicle.ageMs === 'number' && (vehicle.ageMs < 0 || vehicle.ageMs + Math.max(0, age) > POSE_TTL_MS)) return undefined
    return vehicle
  })
  const currentLocation = computed(() => {
    const device = adapterDevice.value
    if (device) return groundPositionFresh(device, adapterCheckedAt.value, clock.value)
      ? mapCoordinate(device.latitude, device.longitude) : null
    const geo = sample.value?.globalPosition
    const gps = mapCoordinate(geo?.latitudeDeg, geo?.longitudeDeg)
    if (gps) return gps
    const node = selected.value
    return telemetryFresh.value ? mapCoordinate(node?.latitude, node?.longitude) : null
  })
  const position = computed(() => {
    const node = selected.value
    const point = currentLocation.value
    if (!node || !point) return null
    const heading = adapterDevice.value?.headingDeg ?? sample.value?.headingDeg
    return {
      id: node.code,
      label: node.code,
      coordinates: [point],
      track: track.value,
      ...(typeof heading === 'number' && Number.isFinite(heading) ? { headingDeg: heading } : {}),
    }
  })

  watch([selectedDeviceCode, currentLocation], ([code, point], [previousCode]) => {
    if (code !== previousCode || !point) track.value = []
    if (!point) return
    const last = track.value[track.value.length - 1]
    if (!last || point.lat !== last.lat || point.lon !== last.lon) track.value = [...track.value.slice(-159), point]
  })

  function refresh() {
    clock.value = Date.now()
    return Promise.all([monitoring.refresh(), refreshAdapter()])
  }

  onMounted(() => {
    mounted = true
    realtime.connect()
    monitoring.connectEvents()
    void refresh()
    timer = setInterval(() => { clock.value = Date.now() }, 500)
    adapterTimer = setInterval(() => { void refreshAdapter() }, 1_000)
  })
  onBeforeUnmount(() => {
    mounted = false
    clearInterval(timer)
    clearInterval(adapterTimer)
  })

  return {
    devices, selected, selectedDeviceCode, deviceOnline, telemetryFresh, sample, position, connected, clock, refresh,
    adapterSnapshot, adapterCheckedAt, adapterOnline, adapterDevice,
    loading: computed(() => monitoring.loading || adapterLoading.value),
    error: computed(() => adapterError.value || (!adapterOnline.value ? monitoring.error : '')),
  }
}

export const groundStationVehicleKey: InjectionKey<ReturnType<typeof useGroundStationVehicle>> = Symbol('ground-station-vehicle')

