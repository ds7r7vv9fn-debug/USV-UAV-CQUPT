<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, reactive, ref, shallowRef, watch } from 'vue'
import { Crosshair, Expand, Flag, LocateFixed, MapPin, Minus, Navigation, Plus } from '@lucide/vue'
import type { MapCoordinate, MapFeature } from '@/types/groundStationMap'
import { gcj02ToWgs84, wgs84ToGcj02 } from '@/utils/mapCoordinates'
import {
  clamp,
  fitMapBounds,
  isMapCoordinate,
  nearestWorldX,
  projectMapCoordinate as projectWgs84,
  unprojectMapCoordinate as unprojectWgs84,
  wrapWorldX,
  type WorldPoint,
} from './mapProjection'
import { nearestOfflineZoom, offlineMapContainsPoint, offlineMapCoversTile, parseOfflineMap, type OfflineMap } from './offlineMap'

type MapTool = 'pan' | 'waypoint' | 'takeoff' | 'roi' | 'fence' | 'rally'
type Basemap = 'overview' | 'offline' | 'street' | 'gaode' | 'sentinel'
type PointerGesture = { id: number; start: WorldPoint; center: WorldPoint }
type MapTile = { key: string; url: string; left: number; top: number; size: number; zoom: number; column: number; row: number }
type TileFrame = { id: number; tiles: MapTile[]; loaded: Set<string> }

const props = defineProps<{
  features: MapFeature[]
  tool: MapTool
  center?: MapCoordinate | null
  selectedId?: string | null
  defaultSatellite?: boolean
  liveSatellite?: boolean
  initialSatellite?: 'gaode' | 'sentinel'
}>()
const emit = defineEmits<{ place: [coordinate: MapCoordinate]; select: [id: string] }>()

const streetMaxZoom = 19
const gaodeMaxZoom = 18
const overviewMaxZoom = 4 // The bundled 4096 px image has one source pixel per map pixel at Z4.
const tileSize = 256
const worldCenter = { x: 0.5, y: 0.5 }
const defaultXyz = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'
const xyzTemplate = (import.meta.env.VITE_GROUND_STATION_XYZ_TILES as string | undefined)?.trim() || defaultXyz
const xyzAttribution = (import.meta.env.VITE_GROUND_STATION_XYZ_ATTRIBUTION as string | undefined)?.trim()
const isOsm = xyzTemplate === defaultXyz
const offlineMapBase = `${import.meta.env.BASE_URL}ground-station/offline-map`
const gaodeCacheBase = `${import.meta.env.BASE_URL}ground-station/gaode-local`
const satelliteUrl = 'https://www.amap.com/ssr/embed/view?lng=106.6065&lat=29.5346&zoom=17&maptype=satellite&platform=pc'
const toolNames: Record<MapTool, string> = {
  pan: '平移地图', waypoint: '添加航点', takeoff: '设置起飞点', roi: '设置兴趣点',
  fence: '添加围栏顶点', rally: '添加集结点',
}
const featureNames: Record<MapFeature['kind'], string> = {
  route: '航线', fence: '围栏', rally: '集结点', roi: '兴趣点', track: '轨迹', vehicle: '设备', rehearsal: '演练无人机',
}
const directionKeys: Record<string, WorldPoint | undefined> = {
  ArrowLeft: { x: -1, y: 0 }, ArrowRight: { x: 1, y: 0 },
  ArrowUp: { x: 0, y: -1 }, ArrowDown: { x: 0, y: 1 },
}

const surface = ref<HTMLElement | null>(null)
const backdrop = ref<HTMLCanvasElement | null>(null)
const dimensions = ref({ width: 0, height: 0 })
const camera = ref({ ...worldCenter, zoom: 0 })
const cursor = ref<WorldPoint | null>(null)
const dragging = ref(false)
const basemap = ref<Basemap>(props.liveSatellite && (navigator.onLine || props.initialSatellite !== 'sentinel')
  ? (props.initialSatellite ?? 'gaode') : 'overview')
const offlineMap = shallowRef<OfflineMap | null>(null)
const gaodeCache = shallowRef<{ center: MapCoordinate; tiles: Set<string>; revision: string } | null>(null)
const loadingOfflineMap = ref(true)
const networkAvailable = ref(navigator.onLine)
const usesImageTiles = computed(() => basemap.value === 'gaode' || basemap.value === 'sentinel')
const showingSatellite = ref(props.defaultSatellite === true && props.tool === 'pan' && networkAvailable.value)
const loadedTiles = ref(new Set<string>())
const satellite = ref<'loading' | 'ready' | 'unavailable'>('loading')
const failedTiles = ref(new Set<string>())
const activeFrame = shallowRef<TileFrame | null>(null)
const pendingFrame = shallowRef<TileFrame | null>(null)
const imageryError = ref(false)
let frameId = 0
let manifestRequest: AbortController | undefined
let gaodeCacheRequest: AbortController | undefined
let mapTouched = false
let centerChangedDuringLoad = false
let gesture: PointerGesture | undefined
let observer: ResizeObserver | undefined
let satelliteImage: HTMLImageElement | undefined
let lastWheelAt = 0

// Only satellite display uses GCJ02. RTK, saved plans and emitted points stay WGS84.
function projectMapCoordinate(point: MapCoordinate): WorldPoint {
  if (basemap.value !== 'gaode') return projectWgs84(point)
  const converted=wgs84ToGcj02(point.lat,point.lon)
  return projectWgs84({lat:converted.latitude,lon:converted.longitude})
}
function unprojectMapCoordinate(point: WorldPoint): MapCoordinate {
  const coordinate=unprojectWgs84(point)
  if (basemap.value !== 'gaode') return coordinate
  const converted=gcj02ToWgs84(coordinate.lat,coordinate.lon)
  return {lat:converted.latitude,lon:converted.longitude}
}

const worldSize = computed(() => tileSize * 2 ** camera.value.zoom)
const activeOfflineMap = computed(() => basemap.value === 'offline' ? offlineMap.value : null)
const offlineDisplayFloor = computed(() => Math.max(0, (activeOfflineMap.value?.minZoom ?? 0) - 2))
const worldFitZoom = computed(() => Math.max(0, Math.log2(Math.max(dimensions.value.width, dimensions.value.height) / tileSize)))
const minZoom = computed(() => basemap.value === 'overview' ? worldFitZoom.value : offlineDisplayFloor.value)
const maxZoom = computed(() => basemap.value === 'overview'
  ? Math.max(overviewMaxZoom, worldFitZoom.value)
  : basemap.value === 'gaode' ? gaodeMaxZoom : activeOfflineMap.value?.maxZoom ?? streetMaxZoom)
const visibleBounds = computed(() => ({
  left: camera.value.x - dimensions.value.width / (2 * worldSize.value),
  top: camera.value.y - dimensions.value.height / (2 * worldSize.value),
  right: camera.value.x + dimensions.value.width / (2 * worldSize.value),
  bottom: camera.value.y + dimensions.value.height / (2 * worldSize.value),
}))

function setCamera(center: WorldPoint, zoom = camera.value.zoom) {
  const overview = basemap.value === 'overview'
  const nextZoom = clamp(zoom, overview ? worldFitZoom.value : 0, maxZoom.value)
  const verticalMargin = overview ? Math.min(0.5, dimensions.value.height / (2 * tileSize * 2 ** nextZoom)) : 0
  camera.value = { x: wrapWorldX(center.x), y: clamp(center.y, verticalMargin, 1 - verticalMargin), zoom: nextZoom }
}

function fitWorldOverview() {
  setCamera(worldCenter, worldFitZoom.value)
}

function centerOfflineMap() {
  const map = offlineMap.value
  if (!map) return
  mapTouched = true
  if (basemap.value !== 'offline') setBasemap('offline')
  setCamera(projectMapCoordinate(map.center), map.levels.find(level => level >= 15) ?? map.maxZoom)
}

function resetView() {
  const map = activeOfflineMap.value
  if (isMapCoordinate(props.center)) setCamera(projectMapCoordinate(props.center), map ? nearestOfflineZoom(map, 14) : 14)
  else if (map) centerOfflineMap()
  else if (basemap.value === 'gaode' && gaodeCache.value) {
    setCamera(projectWgs84(gaodeCache.value.center), 16)
  }
  else if (basemap.value === 'sentinel' && props.initialSatellite === 'sentinel') {
    setCamera(projectMapCoordinate({ lat: 29.5346, lon: 106.6065 }), 14)
  } else fitWorldOverview()
}

function resetByUser() {
  mapTouched = true
  if (basemap.value === 'overview') fitWorldOverview()
  else resetView()
}

function atScreen(point: WorldPoint): WorldPoint {
  return {
    x: visibleBounds.value.left + point.x / worldSize.value,
    y: visibleBounds.value.top + point.y / worldSize.value,
  }
}

function onScreen(point: WorldPoint): WorldPoint {
  return {
    x: (point.x - visibleBounds.value.left) * worldSize.value,
    y: (point.y - visibleBounds.value.top) * worldSize.value,
  }
}

function screenCenter(): WorldPoint {
  return { x: dimensions.value.width / 2, y: dimensions.value.height / 2 }
}

function zoomBy(delta: number, anchor = screenCenter()) {
  mapTouched = true
  const floor = Math.min(camera.value.zoom, minZoom.value)
  let nextZoom = clamp(camera.value.zoom + delta, floor, maxZoom.value)
  const map = activeOfflineMap.value
  if (map && nextZoom >= map.minZoom && !map.levels.includes(nextZoom)) {
    const nativeZoom = delta > 0
      ? map.levels.find(level => level >= nextZoom)
      : map.levels.filter(level => level <= nextZoom).pop()
    nextZoom = nativeZoom ?? nextZoom
  }
  if (nextZoom === camera.value.zoom) return
  const worldAnchor = atScreen(anchor)
  const mid = screenCenter()
  const nextSize = tileSize * 2 ** nextZoom
  setCamera({
    x: worldAnchor.x - (anchor.x - mid.x) / nextSize,
    y: worldAnchor.y - (anchor.y - mid.y) / nextSize,
  }, nextZoom)
}

const validFeatures = computed(() => props.features.flatMap(feature => {
  const points = feature.coordinates.filter(isMapCoordinate).map(projectMapCoordinate)
  return points.length ? [{ feature, points }] : []
}))

function fitFeatures() {
  showPlanningMap()
  mapTouched = true
  const points = validFeatures.value.flatMap(({ points }) => points)
  if (!points.length) {
    resetView()
    return
  }
  const bounds = fitMapBounds(points)
  const paddedWidth = Math.max(32, dimensions.value.width - 120)
  const paddedHeight = Math.max(32, dimensions.value.height - 120)
  const desiredSize = Math.min(paddedWidth / bounds.width, paddedHeight / bounds.height)
  const zoom = Math.floor(Math.log2(desiredSize / tileSize))
  const nativeZoom = activeOfflineMap.value?.levels.filter(level => level <= zoom).pop()
  setCamera(bounds, nativeZoom ?? zoom)
}

const paths = computed(() => validFeatures.value.flatMap(({ feature, points }) => {
  if (points.length < 2) return []
  let previousX = nearestWorldX(points[0]!.x, camera.value.x)
  const screen = points.map(point => {
    previousX = nearestWorldX(point.x, previousX)
    return onScreen({ x: previousX, y: point.y })
  })
  return [{ ...feature, points: screen.map(({ x, y }) => `${x.toFixed(1)},${y.toFixed(1)}`).join(' '), closed: points.length >= 3 && feature.kind === 'fence' }]
}))

const markers = computed(() => validFeatures.value.flatMap(({ feature, points }) => {
  if (feature.kind === 'track'
    || (points.length > 1 && (feature.kind === 'route' || feature.kind === 'fence' || feature.kind === 'rehearsal'))) return []
  const point = points[0]!
  const screen = onScreen({ x: nearestWorldX(point.x, camera.value.x), y: point.y })
  if (screen.x < -24 || screen.y < -24 || screen.x > dimensions.value.width + 24 || screen.y > dimensions.value.height + 24) return []
  const heading = Number.isFinite(feature.headingDeg) ? feature.headingDeg! : 0
  return [{ ...feature, ...screen, heading }]
}))

const coords = computed(() => unprojectMapCoordinate(cursor.value ? atScreen(cursor.value) : camera.value))
const scale = computed(() => {
  const latitude = unprojectMapCoordinate(camera.value).lat * Math.PI / 180
  const metersPerPixel = 40_075_016.69 * Math.cos(latitude) / worldSize.value
  const maxDistance = metersPerPixel * 100
  const magnitude = 10 ** Math.floor(Math.log10(maxDistance))
  const distance = ([5, 2, 1].find(factor => factor * magnitude <= maxDistance) ?? 1) * magnitude
  return { width: distance / metersPerPixel, label: distance >= 1000 ? `${distance / 1000} km` : `${distance} m` }
})

function formatCoordinate(value: number, positive: string, negative: string) {
  return `${Math.abs(value).toFixed(5)}° ${value < 0 ? negative : positive}`
}

function localPoint(event: MouseEvent): WorldPoint {
  const rect = surface.value!.getBoundingClientRect()
  return {
    x: (event.clientX - rect.left) * (rect.width ? dimensions.value.width / rect.width : 1),
    y: (event.clientY - rect.top) * (rect.height ? dimensions.value.height / rect.height : 1),
  }
}

function startGesture(event: PointerEvent) {
  if (showingSatellite.value || event.button !== 0 || !event.isPrimary || !surface.value) return
  mapTouched = true
  gesture = { id: event.pointerId, start: localPoint(event), center: { x: camera.value.x, y: camera.value.y } }
  if (document.activeElement !== surface.value) surface.value.focus({ preventScroll: true })
  surface.value.setPointerCapture?.(event.pointerId)
}

function moveGesture(event: PointerEvent) {
  if (showingSatellite.value || !surface.value) return
  const position = localPoint(event)
  cursor.value = position
  if (!gesture || gesture.id !== event.pointerId) return
  const dx = position.x - gesture.start.x
  const dy = position.y - gesture.start.y
  if (!dragging.value && Math.hypot(dx, dy) < 4) return
  dragging.value = true
  setCamera({ x: gesture.center.x - dx / worldSize.value, y: gesture.center.y - dy / worldSize.value })
}

function placeAt(position: WorldPoint) {
  if (props.tool === 'pan') return
  const point = atScreen(position)
  if (point.y >= 0 && point.y <= 1) emit('place', unprojectMapCoordinate(point))
}

function selectMarker(id: string) {
  mapTouched = true
  emit('select', id)
}

function finishGesture(event: PointerEvent) {
  if (!gesture || gesture.id !== event.pointerId || !surface.value) return
  const point = localPoint(event)
  if (!dragging.value && event.type === 'pointerup'
    && point.x >= 0 && point.y >= 0 && point.x <= dimensions.value.width && point.y <= dimensions.value.height) placeAt(point)
  gesture = undefined
  dragging.value = false
  if (surface.value.hasPointerCapture?.(event.pointerId)) surface.value.releasePointerCapture(event.pointerId)
}

function onWheel(event: WheelEvent) {
  if (showingSatellite.value || event.deltaY === 0 || !surface.value || gesture) return
  if (event.timeStamp - lastWheelAt < 75 && lastWheelAt > 0) return
  lastWheelAt = event.timeStamp
  const anchor = localPoint(event)
  cursor.value = anchor
  zoomBy(event.deltaY < 0 ? 1 : -1, anchor)
}

function onKeyDown(event: KeyboardEvent) {
  if (showingSatellite.value) return
  const step = 80 / worldSize.value
  const delta = directionKeys[event.key]
  if (delta) {
    mapTouched = true
    setCamera({ x: camera.value.x + delta.x * step, y: camera.value.y + delta.y * step })
  }
  else if (event.key === '+' || event.key === '=') zoomBy(1)
  else if (event.key === '-') zoomBy(-1)
  else if (event.key === 'Home') resetByUser()
  else if (event.key === 'Enter' && props.tool !== 'pan') {
    mapTouched = true
    placeAt(screenCenter())
  }
  else return
  event.preventDefault()
}

const viewportTiles = computed(() => {
  const tiles: MapTile[] = []
  const layer = basemap.value
  const map = activeOfflineMap.value
  const displayZoom = camera.value.zoom
  const zoom = layer==='gaode' ? Math.min(gaodeMaxZoom,Math.floor(displayZoom))
    : layer === 'sentinel' ? Math.min(14, Math.floor(displayZoom)) : map ? Math.max(displayZoom, map.minZoom) : displayZoom
  if (showingSatellite.value || layer === 'overview' || !dimensions.value.width || !dimensions.value.height
    || (map && (displayZoom < offlineDisplayFloor.value || !map.levels.includes(zoom)))) {
    return { tiles, outside: 0 }
  }
  let outside = 0
  const count = 2 ** zoom
  const size = worldSize.value / count
  const { left, right, top, bottom } = visibleBounds.value
  const startRow = Math.max(0, Math.floor(top * count))
  const endRow = Math.min(count, Math.ceil(bottom * count))
  const cache = gaodeCache.value
  const cacheSuffix = cache?.revision ? `?v=${cache.revision}` : ''
  for (let row = startRow; row < endRow; row += 1) {
    for (let column = Math.floor(left * count); column < Math.ceil(right * count); column += 1) {
      const x = ((column % count) + count) % count
      if (map && !offlineMapCoversTile(map, x, row, count)) {
        outside += 1
        continue
      }
      const gaodeTile = `${zoom}/${x}/${row}`
      const locallyCached = layer === 'gaode' && cache?.tiles.has(gaodeTile)
      if (layer === 'gaode' && !locallyCached && !networkAvailable.value) continue
      tiles.push({
        key: `${layer}/${zoom}/${column}/${row}`,
        url: locallyCached
          ? `${gaodeCacheBase}/${gaodeTile}.jpg${cacheSuffix}`
          : layer==='gaode'
          ? `https://webst0${1 + (x + row) % 4}.is.autonavi.com/appmaptile?style=6&x=${x}&y=${row}&z=${zoom}`
          : layer === 'sentinel'
          ? `https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2024_3857/default/g/${zoom}/${row}/${x}.jpg`
          : map
          ? `${offlineMapBase}/tiles/${zoom}/${x}/${row}.${map.tileExtension}`
          : xyzTemplate.replace('{z}', String(zoom)).replace('{x}', String(x)).replace('{y}', String(row)),
        left: (column - left * count) * size,
        top: (row - top * count) * size,
        size,
        zoom,column,row,
      })
    }
  }
  return { tiles, outside }
})
const visibleTiles = computed(() => viewportTiles.value.tiles)
const imageryLayers = computed(() => usesImageTiles.value ? [activeFrame.value,pendingFrame.value].flatMap(frame=>{
  if(!frame)return []
  return [{id:frame.id,pending:frame.id===pendingFrame.value?.id,tiles:frame.tiles.map(tile=>{
    const size=tileSize*2**(camera.value.zoom-tile.zoom)
    return {...tile,loaded:frame.loaded.has(tile.key),size,left:tile.column*size-visibleBounds.value.left*worldSize.value,
      top:tile.row*size-visibleBounds.value.top*worldSize.value}
  })}]
}) : [])
async function imageryLoaded(id:number,key:string,event:Event) {
  try {
    const image=event.target as HTMLImageElement
    if(image.decode)await image.decode()
    const frame=pendingFrame.value
    if(!frame || frame.id!==id)return
    frame.loaded.add(key)
    if(!frame.tiles.every(tile=>frame.loaded.has(tile.key)))return
    activeFrame.value=frame;pendingFrame.value=null;imageryError.value=false
  } catch {if(pendingFrame.value?.id===id)imageryError.value=true}
}
const outsideOfflineCoverage = computed(() => viewportTiles.value.outside > 0 && visibleTiles.value.length === 0)
const showOfflineReturn = computed(() => {
  const map = activeOfflineMap.value
  return map !== null && (outsideOfflineCoverage.value || camera.value.zoom < offlineDisplayFloor.value)
})

const mapStatus = computed(() => {
  if (showingSatellite.value) return '高德地图 · 在线浏览 · 双击放大'
  if (usesImageTiles.value) {
    const cached = visibleTiles.value.some(tile => tile.url.startsWith(gaodeCacheBase))
    const label = basemap.value === 'sentinel' ? 'Sentinel-2 卫星影像'
      : cached ? '高德卫星影像 · 本地缓存' : '高德卫星影像'
    if (imageryError.value) return activeFrame.value
      ? label + '部分加载失败 · 保留已加载影像'
      : label + '部分加载失败 · 使用本机卫星概览补齐'
    return label + (pendingFrame.value ? ' · 加载中' : ' · WGS84 点位叠加')
  }
  const tiles = visibleTiles.value
  const failed = tiles.filter(tile => failedTiles.value.has(tile.key)).length
  const map = activeOfflineMap.value
  if (map) {
    if (camera.value.zoom < offlineDisplayFloor.value) return '当前视野过大，无法显示离线底图'
    if (outsideOfflineCoverage.value) return '当前位置超出离线地图覆盖范围'
    if (failed && failed === tiles.length) return '当前视野的离线瓦片不可用'
    if (!tiles.some(tile => loadedTiles.value.has(tile.key))) return `正在读取${map.label}`
    if (failed) return `${map.label} · 部分瓦片不可用`
    return viewportTiles.value.outside ? `${map.label} · 超出部分无覆盖` : map.label
  }
  if (basemap.value === 'street') {
    if (failed && failed === tiles.length) return '在线街道底图不可用'
    return failed ? '部分在线街道瓦片不可用' : '在线街道底图'
  }
  if (satellite.value === 'loading') return '载入全球卫星概览'
  if (satellite.value === 'unavailable') return '地图网格'
  return '全球卫星概览 · 离线'
})

function setBasemap(layer: Basemap) {
  if (layer === basemap.value || (layer === 'offline' && !offlineMap.value)) return
  const coordinate=unprojectMapCoordinate(camera.value)
  basemap.value = layer
  if (layer === 'overview') fitWorldOverview()
  else setCamera(projectMapCoordinate(coordinate), Math.round(camera.value.zoom))
  activeFrame.value=null;pendingFrame.value=null;imageryError.value=false
  loadedTiles.value.clear()
  failedTiles.value.clear()
}

function selectBasemap(event: Event) {
  const layer = (event.currentTarget as HTMLSelectElement).value
  if (layer === 'satellite') {
    if (networkAvailable.value) showingSatellite.value = true
    return
  }
  if (layer !== 'overview' && layer !== 'offline' && layer !== 'street' && layer !== 'gaode' && layer !== 'sentinel') return
  showPlanningMap()
  mapTouched = true
  if (layer === 'overview' && basemap.value === 'overview') fitWorldOverview()
  else setBasemap(layer)
  const map = activeOfflineMap.value
  if (!map) return
  if (!offlineMapContainsPoint(map, camera.value)) centerOfflineMap()
  else if (!map.levels.includes(camera.value.zoom)) setCamera(camera.value, nearestOfflineZoom(map, camera.value.zoom))
}

function showPlanningMap() {
  if (!showingSatellite.value) return
  showingSatellite.value = false
  cursor.value = null
}

function updateNetworkAvailability() {
  networkAvailable.value = navigator.onLine
  if (networkAvailable.value) return
  showPlanningMap()
  if (basemap.value === 'gaode' && gaodeCache.value) return
  if (basemap.value === 'street' || usesImageTiles.value) {
    if (offlineMap.value) centerOfflineMap()
    else setBasemap('overview')
  }
}

async function loadGaodeCache() {
  const controller = new AbortController()
  gaodeCacheRequest = controller
  try {
    const response = await fetch(`${gaodeCacheBase}/manifest.json`, { cache: 'no-cache', signal: controller.signal })
    if (!response.ok) return
    const cache = await response.json()
    if (controller.signal.aborted || cache?.version !== 1 || !isMapCoordinate(cache.center) || !Array.isArray(cache.tiles)) return
    const tiles = new Set<string>(cache.tiles.filter(
      (key: unknown): key is string => typeof key === 'string' && /^\d{1,2}\/\d{1,6}\/\d{1,6}$/.test(key),
    ))
    if (!tiles.size) return
    const revision = typeof cache.revision === 'string' && /^[a-zA-Z0-9-]{1,48}$/.test(cache.revision)
      ? cache.revision : ''
    gaodeCache.value = { center: cache.center, tiles, revision }
    if (basemap.value === 'gaode' && !mapTouched && !isMapCoordinate(props.center)) resetView()
  } catch {
    // An installation without the optional regional cache can use online tiles.
  } finally {
    if (!controller.signal.aborted && !networkAvailable.value && !gaodeCache.value) updateNetworkAvailability()
  }
}

async function loadOfflineMap() {
  const controller = new AbortController()
  manifestRequest = controller
  try {
    const response = await fetch(`${offlineMapBase}/manifest.json`, {
      credentials: 'same-origin',
      mode: 'same-origin',
      cache: 'no-cache',
      signal: controller.signal,
    })
    if (!response.ok) return
    const map = parseOfflineMap(await response.json())
    if (!map || controller.signal.aborted) return
    offlineMap.value = map
    if (!mapTouched && !usesImageTiles.value) {
      setBasemap('offline')
      const center = props.center
      if (isMapCoordinate(center)
        && (centerChangedDuringLoad || offlineMapContainsPoint(map, projectMapCoordinate(center)))) {
        resetView()
      } else centerOfflineMap()
    }
  } catch {
    // The platform can start without a local map package.
  } finally {
    if (!controller.signal.aborted) loadingOfflineMap.value = false
  }
}

function drawSatellite() {
  const canvas = backdrop.value
  const image = satelliteImage
  const { width, height } = dimensions.value
  if ((basemap.value !== 'overview' && !usesImageTiles.value) || !canvas || !image || !image.naturalWidth || !width || !height) return
  const ratio = Math.min(2, window.devicePixelRatio || 1)
  const pixelWidth = Math.max(1, Math.round(width * ratio))
  const pixelHeight = Math.max(1, Math.round(height * ratio))
  if (canvas.width !== pixelWidth || canvas.height !== pixelHeight) {
    canvas.width = pixelWidth
    canvas.height = pixelHeight
  }
  const context = canvas.getContext('2d')
  if (!context) return
  context.setTransform(ratio, 0, 0, ratio, 0, 0)
  context.clearRect(0, 0, width, height)

  const bounds = visibleBounds.value
  const wgsCenter = projectWgs84(unprojectMapCoordinate(camera.value))
  const offsetX = nearestWorldX(wgsCenter.x, camera.value.x) - camera.value.x
  const offsetY = wgsCenter.y - camera.value.y
  const left = bounds.left + offsetX, right = bounds.right + offsetX
  const top = bounds.top + offsetY, bottom = bounds.bottom + offsetY
  const north = Math.max(0, top)
  const south = Math.min(1, bottom)
  if (north >= south) return
  const size = worldSize.value
  for (let copy = Math.floor(left); copy < Math.ceil(right); copy += 1) {
    const west = Math.max(left, copy)
    const east = Math.min(right, copy + 1)
    context.drawImage(image,
      (west - copy) * image.naturalWidth, north * image.naturalHeight,
      (east - west) * image.naturalWidth, (south - north) * image.naturalHeight,
      (west - left) * size, (north - top) * size, (east - west) * size, (south - north) * size,
    )
  }
}

watch([visibleBounds, basemap, showingSatellite], drawSatellite, { flush: 'post' })
watch(visibleTiles, next => {
  const currentFrame = pendingFrame.value ?? activeFrame.value
  const sameFrame = currentFrame?.tiles.length === next.length
    && currentFrame.tiles.every((tile, index) => tile.key === next[index]?.key && tile.url === next[index]?.url)
  if (usesImageTiles.value && next.length && !sameFrame) {
    pendingFrame.value = { id: ++frameId, tiles: next, loaded: reactive(new Set<string>()) }
    imageryError.value = false
  }
  const current = new Set(next.map(tile => tile.key))
  for (const key of failedTiles.value) if (!current.has(key)) failedTiles.value.delete(key)
  for (const key of loadedTiles.value) if (!current.has(key)) loadedTiles.value.delete(key)
})
watch(pendingFrame, (frame, _previous, onCleanup) => {
  if (!frame) return
  const timeout = window.setTimeout(() => { imageryError.value = true }, 6000)
  onCleanup(() => window.clearTimeout(timeout))
})
watch(() => [props.center?.lat, props.center?.lon], () => {
  if (loadingOfflineMap.value) centerChangedDuringLoad = true
  if (isMapCoordinate(props.center)) {
    showPlanningMap()
    resetView()
  }
})
watch(() => props.tool, next => {
  if (next !== 'pan') showPlanningMap()
})

onMounted(() => {
  window.addEventListener('online', updateNetworkAvailability)
  window.addEventListener('offline', updateNetworkAvailability)
  const measure = () => {
    if (!surface.value) return
    const resizeWorldView = basemap.value === 'overview' && camera.value.x === worldCenter.x
      && camera.value.y === worldCenter.y && camera.value.zoom === worldFitZoom.value
    const { clientWidth: width, clientHeight: height } = surface.value
    dimensions.value = { width, height }
    if (resizeWorldView) fitWorldOverview()
    else if (basemap.value === 'overview') setCamera(camera.value)
  }
  measure()
  resetView()
  void loadOfflineMap()
  if (props.liveSatellite) void loadGaodeCache()
  if (surface.value && typeof ResizeObserver !== 'undefined') {
    observer = new ResizeObserver(measure)
    observer.observe(surface.value)
  }
  satelliteImage = new Image()
  satelliteImage.onload = () => {
    satellite.value = 'ready'
    drawSatellite()
  }
  satelliteImage.onerror = () => { satellite.value = 'unavailable' }
  satelliteImage.src = `${import.meta.env.BASE_URL}ground-station/blue-marble-mercator.jpg`
})

onBeforeUnmount(() => {
  window.removeEventListener('online', updateNetworkAvailability)
  window.removeEventListener('offline', updateNetworkAvailability)
  manifestRequest?.abort()
  gaodeCacheRequest?.abort()
  observer?.disconnect()
  if (satelliteImage) {
    satelliteImage.onload = null
    satelliteImage.onerror = null
  }
})

defineExpose({ fitFeatures, resetView, showPlanningMap })
</script>

<template>
  <div
    ref="surface"
    class="ground-map"
    :class="{ 'satellite-view': showingSatellite, placing: !showingSatellite && tool !== 'pan', dragging }"
    :tabindex="showingSatellite ? undefined : 0"
    :aria-label="showingSatellite ? '地面站卫星实景' : '地面站地图，可用方向键平移，加减键缩放，编辑模式下按回车在画面中心添加点位'"
    @pointerdown="startGesture"
    @pointermove="moveGesture"
    @pointerup="finishGesture"
    @pointercancel="finishGesture"
    @lostpointercapture="finishGesture"
    @pointerleave="cursor = null"
    @wheel.prevent="onWheel"
    @keydown.self="onKeyDown"
  >
    <div class="map-mode" @pointerdown.stop @wheel.stop>
      <select :value="showingSatellite ? 'satellite' : basemap" aria-label="地图底图" @change="selectBasemap">
        <option value="satellite" :disabled="!networkAvailable">卫星实景（在线）</option>
        <option value="sentinel" :disabled="!networkAvailable">Sentinel-2 卫星底图</option>
        <option value="gaode" :disabled="!networkAvailable && !gaodeCache">高德卫星底图（可叠加航点/遥测）</option>
        <option value="overview">全球卫星概览</option>
        <option v-if="offlineMap" value="offline">
          {{ offlineMap.name }}（离线）
        </option>
        <option value="street">在线街道底图</option>
      </select>
      <span
        role="status"
        :title="!showingSatellite && basemap === 'offline' && offlineMap ? `${offlineMap.name} · Z${offlineMap.minZoom}–Z${offlineMap.maxZoom}` : undefined"
      >{{ mapStatus }}</span>
      <button v-if="showingSatellite" type="button" class="map-planning-open" @click="showPlanningMap">
        切换规划地图
      </button>
      <button v-else-if="showOfflineReturn" type="button" class="map-offline-return" @click="centerOfflineMap">
        返回离线地图
      </button>
      <span v-if="!showingSatellite && tool !== 'pan'" class="map-tool">{{ toolNames[tool] }}</span>
    </div>

    <iframe
      v-if="showingSatellite"
      class="satellite-frame"
      :src="satelliteUrl"
      title="重庆南岸卫星影像"
      referrerpolicy="no-referrer"
      sandbox="allow-scripts allow-same-origin allow-popups"
      allow="geolocation 'none'; camera 'none'; microphone 'none'"
      allowfullscreen
    />
    <template v-else>
      <canvas v-show="basemap === 'overview' || usesImageTiles" ref="backdrop" class="map-layer" aria-hidden="true" />
      <div v-for="layer in imageryLayers" :key="layer.id" class="map-layer imagery-layer" :class="{'imagery-pending':layer.pending}" aria-hidden="true">
        <img v-for="tile in layer.tiles" :key="tile.key" :src="tile.url"
          :style="{left:`${tile.left}px`,top:`${tile.top}px`,width:`${tile.size}px`,height:`${tile.size}px`}" alt="" draggable="false" decoding="async" class="map-tile" :class="{ 'tile-awaiting-decode': layer.pending && !tile.loaded }"
          @load="imageryLoaded(layer.id,tile.key,$event)" @error="imageryError=true" />
      </div>
      <div v-if="basemap !== 'overview' && !usesImageTiles" class="map-layer" aria-hidden="true">
        <img
          v-for="tile in visibleTiles"
          v-show="!failedTiles.has(tile.key)"
          :key="tile.key"
          :src="tile.url"
          :style="{ left: `${tile.left}px`, top: `${tile.top}px`, width: `${tile.size}px`, height: `${tile.size}px` }"
          alt=""
          draggable="false"
          decoding="async"
          class="map-tile"
          @load="loadedTiles.add(tile.key)"
          @error="failedTiles.add(tile.key)"
        />
      </div>

      <svg class="map-layer map-lines" aria-hidden="true">
        <g v-for="path in paths" :key="path.id" :data-kind="path.kind" :data-lane="path.lane">
          <polygon v-if="path.closed" :points="path.points" />
          <polyline v-else :points="path.points" />
        </g>
      </svg>

      <button
        v-for="marker in markers"
        :key="marker.id"
        class="map-marker"
        :class="{ 'is-selected': marker.id === selectedId }"
        :data-kind="marker.kind"
        :data-lane="marker.lane"
        type="button"
        :aria-label="marker.label || featureNames[marker.kind]"
        :aria-pressed="marker.id === selectedId"
        :style="{ left: `${marker.x}px`, top: `${marker.y}px` }"
        @pointerdown.stop
        @click.stop="selectMarker(marker.id)"
      >
        <Navigation v-if="marker.kind === 'vehicle' || marker.kind === 'rehearsal'" :size="18" :style="{ transform: `rotate(${marker.heading - 45}deg)` }" aria-hidden="true" />
        <Flag v-else-if="marker.kind === 'rally'" :size="14" aria-hidden="true" />
        <Crosshair v-else-if="marker.kind === 'roi'" :size="14" aria-hidden="true" />
        <span v-else class="marker-dot" aria-hidden="true" />
        <span v-if="marker.label" class="marker-label" aria-hidden="true">{{ marker.label }}</span>
      </button>

      <span v-if="tool !== 'pan'" class="map-target" aria-hidden="true"><Crosshair :size="20" /></span>

      <div class="map-controls" role="group" aria-label="地图操作" @pointerdown.stop @wheel.stop>
        <button type="button" :disabled="camera.zoom >= maxZoom" title="放大" aria-label="放大" @click="zoomBy(1)"><Plus :size="18" aria-hidden="true" /></button>
        <button type="button" :disabled="camera.zoom <= minZoom" title="缩小" aria-label="缩小" @click="zoomBy(-1)"><Minus :size="18" aria-hidden="true" /></button>
        <button type="button" title="适应所有要素" aria-label="适应所有要素" @click="fitFeatures"><Expand :size="18" aria-hidden="true" /></button>
        <button type="button" title="复位地图" aria-label="复位地图" @click="resetByUser"><LocateFixed :size="18" aria-hidden="true" /></button>
        <button
          v-if="offlineMap"
          type="button"
          title="定位到离线地图"
          aria-label="定位到离线地图"
          @click="centerOfflineMap"
        ><MapPin :size="18" aria-hidden="true" /></button>
      </div>

      <div class="map-coordinates" @pointerdown.stop>
        <span>{{ formatCoordinate(coords.lat, 'N', 'S') }}　{{ formatCoordinate(coords.lon, 'E', 'W') }}</span>
        <span class="map-scale" :style="{ width: `${scale.width}px` }">{{ scale.label }}</span>
      </div>
      <div v-if="satellite === 'ready' || basemap !== 'overview'" class="map-attribution" @pointerdown.stop>
        <template v-if="basemap === 'street'">
          <a v-if="isOsm" href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">© OpenStreetMap contributors</a>
          <span v-else>{{ xyzAttribution || '街道瓦片' }}</span>
        </template>
        <span v-if="basemap === 'offline' && offlineMap">{{ offlineMap.attribution }}</span>
        <span v-if="basemap === 'sentinel'">Sentinel-2 cloudless © EOX · Contains modified Copernicus Sentinel data 2024</span>
        <span v-if="basemap === 'gaode'">高德地图卫星影像 © 高德</span>
        <span v-if="basemap === 'overview' && satellite === 'ready'">NASA Earth Observatory</span>
      </div>

    </template>
  </div>
</template>

<style scoped>
.ground-map {
  position: relative;
  isolation: isolate;
  width: 100%;
  height: 100%;
  min-width: 0;
  min-height: 255px;
  overflow: hidden;
  background-color: #101d27;
  background-image: linear-gradient(#60778333 1px, transparent 1px), linear-gradient(90deg, #60778333 1px, transparent 1px);
  background-position: center;
  background-size: 48px 48px;
  color: #ecf6f6;
  cursor: grab;
  touch-action: none;
  user-select: none;
}

.ground-map.placing { cursor: crosshair; }
.ground-map.dragging { cursor: grabbing; }
.ground-map:focus-visible { outline: 2px solid #98e8df; outline-offset: -2px; }
.ground-map.satellite-view { display: grid; grid-template-rows: auto minmax(0, 1fr); touch-action: auto; cursor: default; }
.satellite-frame { display: block; width: 100%; height: 100%; min-height: 0; border: 0; background: #16242b; }
.map-layer { position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none; }
.map-tile { position: absolute; max-width: none; }
.tile-awaiting-decode { visibility: hidden; }
.map-lines polyline, .map-lines polygon { fill: none; stroke-width: 3; stroke-linejoin: round; stroke-linecap: round; }
.map-lines [data-kind='route'] { stroke: #6de6ed; }
.map-lines [data-kind='track'] { stroke: #acd0ff; stroke-dasharray: 4 6; }
.map-lines [data-kind='rehearsal'] { stroke: #e5b25a; stroke-dasharray: 4 6; }
.map-lines [data-kind='fence'] { stroke: #f2cb6f; stroke-dasharray: 8 5; }
.map-lines [data-kind='fence'] polygon { fill: #eeae432b; }
.map-lines [data-lane='one'] { stroke: #63e2dc; }
.map-lines [data-lane='two'] { stroke: #d2a4ff; }

.map-marker,
.map-controls button {
  display: grid;
  place-items: center;
  padding: 0;
  cursor: pointer;
}

.map-marker {
  position: absolute;
  width: 25px;
  height: 25px;
  transform: translate(-50%, -50%);
  border: 1px solid currentColor;
  border-radius: 50%;
  color: #93eff2;
  background: #0c242ce8;
  box-shadow: 0 2px 7px #020a15a1;
}

.map-marker:focus-visible, .map-marker:hover { z-index: 2; outline: 2px solid #fff; }
.map-marker.is-selected { z-index: 1; outline: 2px solid #fff; outline-offset: 3px; }
.map-marker[data-kind='fence'] { color: #ffda84; }
.map-marker[data-kind='rally'] { color: #b9eea0; }
.map-marker[data-kind='roi'] { color: #ffb9d9; }
.map-marker[data-kind='vehicle'] { width: 31px; height: 31px; color: #e6f0ff; border-color: #9ebbe7; }
.map-marker[data-kind='rehearsal'] { width: 31px; height: 31px; color: #ffe2a4; border: 2px dashed #e5b25a; }
.map-marker[data-lane='one'] { color: #a6fff6; border-color: #63e2dc; }
.map-marker[data-lane='two'] { color: #ecd4ff; border-color: #d2a4ff; }
.marker-dot { width: 7px; height: 7px; border-radius: 100%; background: currentColor; }
.marker-label { position: absolute; top: 100%; left: 50%; margin-top: 5px; padding: 2px 6px; transform: translateX(-50%); border-radius: 4px; color: #eff6fa; background: #07131cdd; font-size: 11px; white-space: nowrap; pointer-events: none; }
.map-target { position: absolute; top: 50%; left: 50%; display: grid; place-items: center; transform: translate(-50%, -50%); color: #edf7ff; filter: drop-shadow(0 1px 2px #030912); pointer-events: none; }

.map-mode, .map-coordinates, .map-attribution {
  position: absolute;
  display: flex;
  align-items: center;
  gap: 9px;
  padding: 5px 8px;
  border-radius: 5px;
  color: #e8f5f3;
  background: #0b1825ed;
  font-size: 11px;
  line-height: 1.35;
  cursor: default;
}

.map-mode { top: 12px; left: 12px; z-index: 3; max-width: calc(100% - 68px); flex-wrap: wrap; }
.satellite-view .map-mode {
  position: relative;
  inset: auto;
  max-width: none;
  min-height: 32px;
  padding: 5px 12px;
  border-radius: 0;
  border-bottom: 1px solid #40515d;
}
.map-mode select {
  max-width: 100%;
  border: 1px solid #66838e80;
  border-radius: 4px;
  padding: 2px 4px;
  color: inherit;
  background: #0b1825;
  font: inherit;
}
.map-offline-return,
.map-planning-open {
  padding: 2px 7px;
  border: 1px solid #66838e;
  border-radius: 4px;
  color: #edf5f9;
  background: #182a38;
  font: inherit;
  cursor: pointer;
}
.map-offline-return { border-color: #edc878; color: #ffe5a8; background: #392c18; }
.map-offline-return:focus-visible, .map-planning-open:focus-visible {
  outline: 2px solid #ffe5a8;
  outline-offset: 2px;
}
.map-tool { color: #9ce8d8; }
.map-controls { position: absolute; top: 12px; right: 12px; display: grid; gap: 4px; }
.map-controls button { width: 35px; height: 35px; border: 1px solid #66838e80; border-radius: 6px; color: #eef7f8; background: #0b1825ed; }
.map-controls button:hover:not(:disabled), .map-controls button[aria-pressed='true'] { color: #a0e9dc; border-color: #a0e9dc; }
.map-controls button:focus-visible { outline: 2px solid #a0e9dc; outline-offset: 2px; }
.map-controls button:disabled { opacity: 0.5; cursor: default; }
.map-coordinates { bottom: 12px; left: 12px; font-variant-numeric: tabular-nums; }
.map-attribution { right: 12px; bottom: 12px; flex-wrap: wrap; justify-content: end; text-align: right; }
.map-attribution a { color: inherit; }
.map-scale { display: grid; place-items: center; min-width: 28px; border: 1px solid #d7eaed; border-top: 0; white-space: nowrap; }

@container (max-width: 660px) {
  .map-coordinates { bottom: 36px; }
  .map-attribution { bottom: 8px; }
}
</style>
