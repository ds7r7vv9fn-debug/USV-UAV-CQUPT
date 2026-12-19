<script setup lang="ts">
import { computed, nextTick, onActivated, onDeactivated, onBeforeUnmount, onMounted, reactive, ref, shallowRef, watch } from 'vue'
import { Download, LocateFixed, Map as MapIcon, Maximize2, Minimize2, Minus, Plus, Upload } from '@lucide/vue'
import { fetchSan60State, controlSan60, interpolateSan60 } from '@/api/san60'
import { worldToLocation } from '@/utils/mapProjection'
import { gcj02ToWgs84, wgs84ToGcj02 } from '@/utils/mapCoordinates'

const props = defineProps<{ embedded?: boolean }>()
let inactive = false
type Sample = { latitude: number; longitude: number; dbm: number; time: number }
type CaptureRecord = { format: string; session_id: string; bands: { center_mhz: number; bandwidth_mhz: number; points: Sample[] }[] }
const recorded = ref<CaptureRecord | null>(null), importFeedback = ref('')
async function importCapture(event: Event) {
  const input = event.target as HTMLInputElement, file = input.files?.[0]; if (!file) return
  try {
    if (file.size > 20 * 1024 * 1024) throw new Error('文件超过 20 MB')
    const data = JSON.parse(await file.text()) as CaptureRecord
    if (data.format !== 'san60-rtk-heatmap-v1' || typeof data.session_id !== 'string' || !Array.isArray(data.bands) || !data.bands.length || data.bands.length > 16 || data.bands.some(b => !Number.isFinite(b.center_mhz) || b.center_mhz < 800 || b.center_mhz > 6000 || b.bandwidth_mhz !== 4 || !Array.isArray(b.points) || b.points.length > 10000 || b.points.some(p => !Number.isFinite(p.latitude) || Math.abs(p.latitude) > 90 || !Number.isFinite(p.longitude) || Math.abs(p.longitude) > 180 || !Number.isFinite(p.dbm) || !Number.isFinite(p.time)))) throw new Error('采集文件格式无效')
    ++samplingGeneration; ++interpolationGeneration; clearTimeout(timer)
    recorded.value = data; demo.value = false; online.value = false; restartFeedback.value = ''
    if (!data.bands.some(b => Math.abs(b.center_mhz - targetCenterMhz.value) < 1e-6)) targetCenterMhz.value = data.bands[0]!.center_mhz
    showRecordedBand(); importFeedback.value = `已导入 ${data.session_id}`
  } catch (error) { importFeedback.value = `导入失败：${error instanceof Error ? error.message : '文件无效'}` }
  finally { input.value = '' }
}
function showRecordedBand() {
  const b = recorded.value?.bands.find(b => Math.abs(b.center_mhz - targetCenterMhz.value) < 1e-6)
  ++interpolationGeneration; grid = null; lastGridKey = ''; renderedBandKey = ''; hadPosition = false
  samples.value = b?.points || []; band.value = b ? `${b.center_mhz - 2}–${b.center_mhz + 2} MHz` : '等待频段'
  quality.value = '记录中各解状态'; message.value = '已保存的 SAN60 + RTK 时间配对数据'
  locate(); draw(); void completeGrid()
}
function selectDataSource(event: Event) {
  const value = (event.target as HTMLSelectElement).value
  if (value === 'recorded') return
  recorded.value = null; demo.value = value === 'demo'; changeMode()
}
const targetCenterMhz = ref(3494.950011844), targetBandwidthMhz = 4
const frequencyOptions = [
  { value: 2400, label: '2.4 GHz（2400 MHz）' },
  { value: 3000, label: '3 GHz（3000 MHz）' },
  { value: 5000, label: '5 GHz（5000 MHz）' },
  { value: 3494.950011844, label: '3.495 GHz（之前最强峰值）' },
]
const demo = ref(!props.embedded && new URLSearchParams(window.location.search).get('source') === 'demo'), heat = ref(true), track = ref(true), bounds = ref(true)
// 南京市栖霞区区情概览 https://www.njqxq.gov.cn/ssqx/qxgk/
const qixia = { minLat: 32.047222, maxLat: 32.244722, minLon: 118.761667, maxLon: 119.247222 }
const opacity = ref(68), zoom = ref(11)
const latitude = ref((qixia.minLat + qixia.maxLat) / 2), longitude = ref((qixia.minLon + qixia.maxLon) / 2)
const samples = ref<Sample[]>([]), message = ref('示例数据 · 非实测结果'), online = ref(false)
const band = ref('2460–2464 MHz'), quality = ref('等待设备'), canvas = ref<HTMLCanvasElement>(), stage = ref<HTMLElement>()
const frequencyInfo = computed(() => {
  const values = band.value.match(/\d+(?:\.\d+)?/g)?.map(Number)
  if (!values || values.length !== 2 || !values.every(Number.isFinite) || values[1]! <= values[0]!) return null
  return { center: (values[0]! + values[1]!) / 2, bandwidth: values[1]! - values[0]! }
})
const coordinateRange = computed(() => {
  const points = samples.value.filter(p => Number.isFinite(p.latitude) && Number.isFinite(p.longitude))
  if (!points.length) return null
  return { minLat: Math.min(...points.map(p => p.latitude)), maxLat: Math.max(...points.map(p => p.latitude)),
    minLon: Math.min(...points.map(p => p.longitude)), maxLon: Math.max(...points.map(p => p.longitude)) }
})
function coordinate(value: number | undefined, axis: 'lat' | 'lon') {
  if (value === undefined) return '—'
  return `${Math.abs(value).toFixed(8)}° ${axis === 'lat' ? (value < 0 ? 'S' : 'N') : (value < 0 ? 'W' : 'E')}`
}
function mhz(value: number | undefined) { return value === undefined ? '—' : `${Number(value.toFixed(6))} MHz` }
const width = ref(1000), height = ref(700), mapError = ref(false)
const imagery = ref<'amap' | 'eox'>('amap')
const gaodeCacheBase = `${import.meta.env.BASE_URL}ground-station/gaode-local`
const gaodeCache = shallowRef<{ tiles: Set<string>; revision: string } | null>(null)
const gaodeCacheRequest = new AbortController()
async function loadGaodeCache() {
  try {
    const response = await fetch(`${gaodeCacheBase}/manifest.json`, { cache: 'no-cache', signal: gaodeCacheRequest.signal })
    if (!response.ok) return
    const manifest = await response.json()
    if (disposed || manifest?.version !== 1 || !Array.isArray(manifest.tiles)) return
    const tiles = new Set<string>(manifest.tiles.filter(
      (tile: unknown): tile is string => typeof tile === 'string' && /^\d{1,2}\/\d{1,6}\/\d{1,6}$/.test(tile),
    ))
    const revision = typeof manifest.revision === 'string' && /^[a-zA-Z0-9-]{1,48}$/.test(manifest.revision) ? manifest.revision : ''
    if (tiles.size) gaodeCache.value = { tiles, revision }
  } catch {
    // Online tiles are used when the local cache is unavailable.
  }
}
const imageryName = computed(() => imagery.value === 'amap' ? '高德卫星影像' : 'EOX Sentinel-2（2024）')
function changeImagery() { pendingZoom.value = null; mapError.value = false; drag = null; draw() }
const interpolationStatus = ref('正在准备补全网格…')
const restarting = ref(false), restartFeedback = ref('')
let samplingGeneration = 0
type Grid = { values: (number | null)[]; rows: number; cols: number; minLat: number; maxLat: number; minLon: number; maxLon: number }
let grid: Grid | null = null, interpolationGeneration = 0, lastGridKey = '', renderedBandKey = ''
async function completeGrid() {
  const id = ++interpolationGeneration, points = samples.value
  const bandKey = JSON.stringify([demo.value, band.value])
  const key = JSON.stringify([demo.value, band.value, points])
  if (key === lastGridKey && grid) return
  // Keep the last complete frame visible while the DLL computes its replacement.
  // A source/band change or cleared measurement must not reuse an unrelated grid.
  if (bandKey !== renderedBandKey || !points.length) { grid = null; draw() }
  if (points.length < 3) { interpolationStatus.value = '等待至少 3 个空间采样点'; return }
  const minLat = Math.min(...points.map(p => p.latitude)), maxLat = Math.max(...points.map(p => p.latitude))
  const minLon = Math.min(...points.map(p => p.longitude)), maxLon = Math.max(...points.map(p => p.longitude))
  if (maxLat - minLat < 1e-9 || maxLon - minLon < 1e-9) { interpolationStatus.value = '需要覆盖二维区域的采样轨迹'; return }
  const rows = 128, cols = 128, values = Array<number>(rows * cols).fill(0), counts = Array<number>(rows * cols).fill(0)
  for (const p of points) {
    const row = Math.min(rows - 1, Math.max(0, Math.round((maxLat - p.latitude) / (maxLat - minLat) * (rows - 1))))
    const col = Math.min(cols - 1, Math.max(0, Math.round((p.longitude - minLon) / (maxLon - minLon) * (cols - 1))))
    const index = row * cols + col
    // mW avoids confusing negative dBm or a real 0 dBm measurement with missing cells.
    values[index]! += 10 ** (p.dbm / 10); counts[index]!++
  }
  for (let i = 0; i < values.length; i++) if (counts[i]) values[i]! /= counts[i]!
  if (counts.filter(n => n > 0).length < 3) { interpolationStatus.value = '有效采样网格不足'; return }
  if (!frequencyInfo.value) { interpolationStatus.value = '等待有效测试频段'; return }
  const frequency = frequencyInfo.value.center
  interpolationStatus.value = '正在调用补全算法…'
  try {
    const data = await interpolateSan60({ rows, cols, frequency, values })
    if (data.engine !== 'ei2d.dll' || data.values?.length !== rows * cols) throw new Error('补全结果无效')
    if (disposed || id !== interpolationGeneration) return
    grid = { rows, cols, minLat, maxLat, minLon, maxLon, values: data.values.map((v: number | null) => v !== null && Number.isFinite(v) && v > 0 ? 10 * Math.log10(v) : null) }
    lastGridKey = key; renderedBandKey = bandKey; interpolationStatus.value = `DLL 补全已完成 · ${cols} × ${rows} 网格`; draw()
  } catch (error) { if (id === interpolationGeneration) interpolationStatus.value = `补全失败：${error instanceof Error ? error.message : '服务不可用'}` }
}
let timer: ReturnType<typeof setTimeout> | undefined, observer: ResizeObserver | undefined, disposed = false
let drag: { id: number; x: number; y: number; cx: number; cy: number; active: boolean } | null = null
function world(lat: number, lon: number, z = zoom.value) {
  if (imagery.value === 'amap') {
    const converted = wgs84ToGcj02(lat, lon); lat = converted.latitude; lon = converted.longitude
  }
  const size = 256 * 2 ** z, phi = Math.max(-85, Math.min(85, lat)) * Math.PI / 180
  return { x: (lon + 180) / 360 * size, y: (1 - Math.log(Math.tan(phi) + 1 / Math.cos(phi)) / Math.PI) / 2 * size }
}
function setCenter(x: number, y: number) {
  const projected = worldToLocation(x, y, zoom.value)
  const location = imagery.value === 'amap' ? gcj02ToWgs84(projected.latitude, projected.longitude) : projected
  longitude.value = location.longitude
  latitude.value = location.latitude
}
const center = computed(() => world(latitude.value, longitude.value))
function tilesAtZoom(targetZoom: number, maxLevel = targetZoom) {
  const targetCenter = world(latitude.value, longitude.value, targetZoom)
  const result = [], left = targetCenter.x - width.value / 2, top = targetCenter.y - height.value / 2
  const level = Math.min(imagery.value === 'amap' ? 18 : 14, maxLevel), size = 256 * 2 ** (targetZoom - level)
  const minX = Math.floor(left / size), maxX = Math.ceil((left + width.value) / size) - 1
  const minY = Math.floor(top / size), maxY = Math.ceil((top + height.value) / size) - 1
  // Cache a surrounding ring for the next zoom-out without waiting for offscreen tiles.
  for (let y = minY - 1; y <= maxY + 1; y++)
    for (let x = minX - 1; x <= maxX + 1; x++) {
      const n = 2 ** level
      const tileX = ((x % n) + n) % n
      const localKey = `${level}/${tileX}/${y}`
      const cache = imagery.value === 'amap' ? gaodeCache.value : null
      const onlineUrl = imagery.value === 'amap'
        ? `https://webst0${1 + (tileX + y) % 4}.is.autonavi.com/appmaptile?style=6&x=${tileX}&y=${y}&z=${level}`
        : `https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2024_3857/default/g/${level}/${y}/${tileX}.jpg`
      const local = cache?.tiles.has(localKey)
      if (y >= 0 && y < n) result.push({ key: `${imagery.value}/${level}/${y}/${x}${local ? '/local/' + cache.revision : ''}`, column: x, row: y, level,
        visible: x >= minX && x <= maxX && y >= minY && y <= maxY,
        x: Math.round(x * size - left), y: Math.round(y * size - top), size,
        fallback: local ? onlineUrl : undefined,
        url: local ? `${gaodeCacheBase}/${localKey}.jpg${cache.revision ? '?v=' + cache.revision : ''}` : onlineUrl })
    }
  return result
}
// Keep a coarser, geographically aligned image beneath missing detail tiles.
const overview = computed(() => {
  const level = Math.min(imagery.value === 'amap' ? 18 : 14, zoom.value)
  return tilesAtZoom(zoom.value, level - 1).filter(tile => tile.visible)
})
const tiles = computed(() => tilesAtZoom(zoom.value))
let nextTileLayerId = 0
const activeTileLayerId = ref(0)
type ZoomFrame = { id: number; tiles: ReturnType<typeof tilesAtZoom>; loaded: Set<string>; failed: Set<string> }
const pendingZoom = shallowRef<ZoomFrame | null>(null)
const activeTiles = shallowRef<ReturnType<typeof tilesAtZoom> | null>(null)
const decodedTiles = new Set<string>()
let tileLoadTimeout: ReturnType<typeof setTimeout> | undefined
function cancelZoomLoad() { clearTimeout(tileLoadTimeout); pendingZoom.value = null }
function projectTiles(source: ReturnType<typeof tilesAtZoom>) {
  const left = center.value.x - width.value / 2, top = center.value.y - height.value / 2
  return source.map(tile => {
    const size = 256 * 2 ** (zoom.value - tile.level)
    return { ...tile, x: Math.round(tile.column * size - left), y: Math.round(tile.row * size - top), size }
  })
}
watch([latitude, longitude, imagery, width, height, gaodeCache], () => { cancelZoomLoad(); activeTiles.value = null; mapError.value = false })
const tileLayers = computed(() => {
  const layers = [{ id: activeTileLayerId.value, tiles: projectTiles(activeTiles.value ?? tiles.value), loaded: undefined as Set<string> | undefined }]
  if (pendingZoom.value) layers.push({ id: pendingZoom.value.id, tiles: projectTiles(pendingZoom.value.tiles), loaded: pendingZoom.value.loaded })
  return layers
})
function finishZoom(frame: ZoomFrame, timedOut = false) {
  if (pendingZoom.value !== frame) return
  const visible = frame.tiles.filter(tile => tile.visible)
  if (!timedOut && !visible.every(tile => frame.loaded.has(tile.key) || frame.failed.has(tile.key))) return
  if (visible.some(tile => frame.loaded.has(tile.key))) {
    activeTileLayerId.value = frame.id
    activeTiles.value = frame.tiles
  }
  cancelZoomLoad()
  mapError.value = visible.some(tile => !frame.loaded.has(tile.key))
  draw()
}
async function tileLoaded(layerId: number, key: string, event: Event) {
  const frame = pendingZoom.value
  try {
    // Only imagery replacement waits for decoding. Camera zoom and all overlays update immediately.
    const image = event.target as HTMLImageElement
    if (image.decode) await image.decode()
    if (disposed) return
    decodedTiles.delete(key); decodedTiles.add(key)
    if (decodedTiles.size > 512) decodedTiles.delete(decodedTiles.values().next().value!)
    if (!frame || frame.id !== layerId || pendingZoom.value !== frame) return
    frame.loaded.add(key)
    finishZoom(frame)
  } catch { tileFailed(layerId, key) }
}
// Retry slow or failed visible tiles once on another AMap shard.
const retryTimers = new WeakMap<HTMLImageElement, ReturnType<typeof setTimeout>>()
function retryTile(img: HTMLImageElement) {
  clearTimeout(retryTimers.get(img))
  if (img.dataset.fallback && !img.dataset.localFallback) {
    img.dataset.localFallback = 'true'
    img.src = img.dataset.fallback
    return true
  }
  if (img.dataset.retried || img.dataset.visible !== 'true' || !img.src.startsWith('https://webst0')) return false
  img.dataset.retried = 'true'
  img.src = img.src.replace(/webst0([1-4])\./, (_, n) => 'webst0' + (Number(n) % 4 + 1) + '.')
  return true
}
function scheduleRetry(img: HTMLImageElement) {
  if (img.dataset.visible !== 'true' || img.dataset.retried || img.naturalWidth || retryTimers.has(img)) return
  retryTimers.set(img, setTimeout(() => {
    retryTimers.delete(img)
    if (!img.naturalWidth) retryTile(img)
  }, 3500))
}
const vTileRetry = {
  mounted: scheduleRetry,
  updated: scheduleRetry,
  unmounted(img: HTMLImageElement) { clearTimeout(retryTimers.get(img)) },
}
function onTileError(id: number, key: string, event: Event) {
  if (!retryTile(event.target as HTMLImageElement)) tileFailed(id, key)
}
function tileFailed(layerId: number, key: string) {
  if (pendingZoom.value?.id === layerId) {
    if (!pendingZoom.value.tiles.find(tile => tile.key === key)?.visible) return
    pendingZoom.value.failed.add(key)
    finishZoom(pendingZoom.value)
  } else if (activeTileLayerId.value === layerId && tiles.value.some(tile => tile.key === key && tile.visible)) mapError.value = true
}
function screen(s: Sample) { const p = world(s.latitude, s.longitude); return { x: p.x - center.value.x + width.value / 2, y: p.y - center.value.y + height.value / 2 } }
const path = computed(() => samples.value.map(s => { const p = screen(s); return `${p.x},${p.y}` }).join(' '))
const extent = computed(() => {
  if (!samples.value.length) return null
  const p = samples.value.map(screen), xs = p.map(v => v.x), ys = p.map(v => v.y)
  return { x: Math.min(...xs) - 25, y: Math.min(...ys) - 25, w: Math.max(...xs) - Math.min(...xs) + 50, h: Math.max(...ys) - Math.min(...ys) + 50 }
})
const peak = computed(() => samples.value.reduce<Sample | null>((a, s) => !a || s.dbm > a.dbm ? s : a, null))
const peakPosition = computed(() => peak.value ? screen(peak.value) : null)
const meterPixels = computed(() => 1 / (156543.03392 * Math.cos(latitude.value * Math.PI / 180) / 2 ** zoom.value))
const settingsOpen = ref(true)
const enlarged = ref(false)
const mapScale = computed(() => {
  const target = Math.min(120, width.value * .23) / meterPixels.value
  if (!Number.isFinite(target) || target <= 0) return { pixels: 0, label: '' }
  const base = 10 ** Math.floor(Math.log10(target))
  const step = [5, 2.5, 2, 1].find(value => value * base <= target) ?? 1
  const metres = step * base
  return { pixels: metres * meterPixels.value, label: metres >= 1000 ? metres / 1000 + ' km' : metres + ' m' }
})
function example() {
  pendingZoom.value = null
  band.value = '2460–2464 MHz'
  const result: Sample[] = [], baseLat = 29.533, baseLon = 106.604
  for (let row = 0; row < 11; row++) for (let col = 0; col < 11; col++) {
    const x = (row % 2 ? 10 - col : col) * 1.4 - 7, y = row * 1.4 - 7
    result.push({ latitude: baseLat + y / 111320, longitude: baseLon + x / (111320 * Math.cos(baseLat * Math.PI / 180)),
      dbm: -94 + 48 * Math.exp(-((x - 1.5) ** 2 / 15 + (y + 1.3) ** 2 / 20)) + 8 * Math.exp(-((x + 4) ** 2 + (y - 4) ** 2) / 12), time: row * 11 + col })
  }
  samples.value = result; latitude.value = baseLat; longitude.value = baseLon; zoom.value = 21
  message.value = '示例数据 · 用于预览地图叠加效果'; quality.value = '示例轨迹'; void completeGrid()
}
function color(t: number) {
  const stops = [[14, 48, 146], [0, 145, 208], [17, 205, 164], [152, 224, 63], [255, 207, 49], [255, 76, 53]]
  const n = Math.max(0, Math.min(.999, t)) * (stops.length - 1), i = Math.floor(n), f = n - i
  return stops[i]!.map((v, k) => Math.round(v * (1 - f) + stops[i + 1]![k]! * f))
}
function draw() {
  nextTick(() => {
    const c = canvas.value, ctx = c?.getContext('2d'); if (!c || !ctx) return
    const ratio = Math.min(window.devicePixelRatio || 1, 2)
    const pixelWidth = Math.round(width.value * ratio), pixelHeight = Math.round(height.value * ratio)
    if (c.width !== pixelWidth) c.width = pixelWidth
    if (c.height !== pixelHeight) c.height = pixelHeight
    ctx.clearRect(0, 0, c.width, c.height)
    if (!heat.value || !grid) return
    const raster = document.createElement('canvas'); raster.width = grid.cols; raster.height = grid.rows
    const rc = raster.getContext('2d')!, image = rc.createImageData(grid.cols, grid.rows)
    grid.values.forEach((value, i) => { if (value === null) return; const rgb = color((value + 100) / 60); image.data.set([...rgb, Math.round(opacity.value * 2.55)], i * 4) })
    rc.putImageData(image, 0, 0)
    const a = screen({ latitude: grid.maxLat, longitude: grid.minLon, dbm: 0, time: 0 }), b = screen({ latitude: grid.minLat, longitude: grid.maxLon, dbm: 0, time: 0 })
    ctx.imageSmoothingEnabled = true; ctx.imageSmoothingQuality = 'high'
    ctx.drawImage(raster, a.x * ratio, a.y * ratio, (b.x - a.x) * ratio, (b.y - a.y) * ratio)
  })
}
async function poll() {
  if (disposed || inactive || restarting.value || recorded.value) return
  const generation = samplingGeneration
  if (!demo.value) try {
    const result = await fetchSan60State(), s = result.state
    if (disposed || inactive || generation !== samplingGeneration) return
    // Follow the shared backend selection; other open tabs must not force an old band back.
    if (s?.band.length === 2) targetCenterMhz.value = (s.band[0]! + s.band[1]!) / 2
    online.value = result.connected
    band.value = s?.band ? `${s.band.join('–')} MHz` : '等待频段'
    quality.value = s?.gnss?.status || '等待定位'
    const values = (s?.spatial?.track || []).filter(p => Number.isFinite(p.latitude) && Number.isFinite(p.longitude))
      .map(p => ({ latitude: p.latitude!, longitude: p.longitude!, dbm: p.dbm, time: p.time }))
    samples.value = values
    message.value = online.value ? (values.length ? '实时 SAN60 + RTK 实测数据' : '频谱在线，等待有效定位配对') : '等待设备遥测'
    if (values.length && !hadPosition) { locate(); hadPosition = true }
    await completeGrid()
  } catch { if (disposed || generation !== samplingGeneration) return; online.value = false; message.value = '本机接口暂未连接，等待服务启动' }
  if (!disposed && !inactive && generation === samplingGeneration) timer = setTimeout(poll, 250)
}
let hadPosition = false
function changeMode() { ++samplingGeneration; restartFeedback.value = ''; samples.value = []; grid = null; ++interpolationGeneration; hadPosition = false; clearTimeout(timer); if (demo.value) example(); else { message.value = '正在连接本机接口…'; quality.value = '等待定位'; interpolationStatus.value = '等待空间采样点'; showQixia() } void poll() }
async function restartSampling() {
  if (demo.value || restarting.value || recorded.value) return
  restarting.value = true; restartFeedback.value = ''; ++samplingGeneration; ++interpolationGeneration
  clearTimeout(timer)
  try {
    await controlSan60({ action: 'clear' })
    // Clear the UI as soon as the server confirms, even if resume subsequently fails.
    grid = null; samples.value = []; lastGridKey = ''; renderedBandKey = ''; hadPosition = false
    interpolationStatus.value = '等待新一轮空间采样点'; draw()
    await controlSan60({ action: 'live' })
    restartFeedback.value = `已于 ${new Date().toLocaleTimeString('zh-CN', { hour12: false })} 重新开始采样`
  } catch (error) {
    restartFeedback.value = `重新采集失败：${error instanceof Error ? error.message : '服务不可用'}`
  } finally {
    restarting.value = false
    if (!disposed) void poll()
  }
}
async function changeTargetFrequency(event: Event) {
  const select = event.target as HTMLSelectElement, nextCenter = Number(select.value)
  if (demo.value || restarting.value || !frequencyOptions.some(option => option.value === nextCenter)) return
  if (recorded.value) { targetCenterMhz.value = nextCenter; showRecordedBand(); return }
  restarting.value = true; restartFeedback.value = ''; ++samplingGeneration; ++interpolationGeneration; clearTimeout(timer)
  try {
    await controlSan60({ action: 'settings', band: [nextCenter - targetBandwidthMhz / 2, nextCenter + targetBandwidthMhz / 2], voxel: .1 })
    targetCenterMhz.value = nextCenter; band.value = `${nextCenter - 2}–${nextCenter + 2} MHz`
    grid = null; samples.value = []; lastGridKey = ''; renderedBandKey = ''; hadPosition = false
    interpolationStatus.value = '等待新频段空间采样点'; draw()
    await controlSan60({ action: 'live' })
    restartFeedback.value = `已切换至 ${mhz(nextCenter)}，重新开始采样`
  } catch (error) {
    select.value = String(targetCenterMhz.value)
    restartFeedback.value = `频率切换失败：${error instanceof Error ? error.message : '服务不可用'}`
  } finally { restarting.value = false; if (!disposed) void poll() }
}
function zoomBy(delta: number) {
  const targetZoom = Math.max(3, Math.min(22, zoom.value + delta))
  if (targetZoom === zoom.value) return
  const previous = activeTiles.value ?? tiles.value
  cancelZoomLoad()
  activeTiles.value = previous
  zoom.value = targetZoom
  mapError.value = false
  const next = tilesAtZoom(targetZoom)
  const available = new Set(previous.filter(tile => decodedTiles.has(tile.key)).map(tile => tile.key))
  if (!next.filter(tile => tile.visible).every(tile => available.has(tile.key))) {
    const frame = { id: ++nextTileLayerId, tiles: next, loaded: reactive(new Set<string>()), failed: new Set<string>() }
    pendingZoom.value = frame
    tileLoadTimeout = setTimeout(() => {
      finishZoom(frame, true)
    }, 6000)
  }
  draw()
}
function locate() {
  const range = coordinateRange.value
  if (range) fitRange(range, 156, 220)
}
function showQixia() { fitRange(qixia, 52, 80) }
function fitRange(range: typeof qixia, paddingX: number, paddingY: number) {
  cancelZoomLoad()
  activeTiles.value = null
  mapError.value = false
  latitude.value = (range.minLat + range.maxLat) / 2
  longitude.value = (range.minLon + range.maxLon) / 2
  const a = world(range.maxLat, range.minLon, 21)
  const b = world(range.minLat, range.maxLon, 21)
  const fit = Math.min(Math.max(1, width.value - paddingX) / Math.max(1, Math.abs(b.x - a.x)),
    Math.max(1, height.value - paddingY) / Math.max(1, Math.abs(b.y - a.y)))
  zoom.value = Math.max(3, Math.min(21, 21 + Math.floor(Math.log2(fit))))
  draw()
}
function down(e: PointerEvent) { if (e.button !== 0 || drag || (e.target as HTMLElement).closest('button,a,input')) return; pendingZoom.value = null; stage.value?.setPointerCapture(e.pointerId); drag = { id: e.pointerId, x: e.clientX, y: e.clientY, cx: center.value.x, cy: center.value.y, active: false } }
function move(e: PointerEvent) {
  if (!drag || drag.id !== e.pointerId) return
  const dx = e.clientX - drag.x, dy = e.clientY - drag.y
  if (!drag.active && Math.hypot(dx, dy) < 4) return
  drag.active = true
  setCenter(drag.cx - dx, drag.cy - dy); draw()
}
function endDrag(e: PointerEvent) {
  if (drag?.id !== e.pointerId) return
  drag = null
  if (stage.value?.hasPointerCapture(e.pointerId)) stage.value.releasePointerCapture(e.pointerId)
}
function exportData() { const url = URL.createObjectURL(new Blob([JSON.stringify({ demo: demo.value, band: band.value, samples: samples.value }, null, 2)], { type: 'application/json' })); const a = document.createElement('a'); a.href = url; a.download = 'signal-heatmap.json'; a.click(); URL.revokeObjectURL(url) }
onMounted(() => { void loadGaodeCache(); if (demo.value) example(); else { message.value = '正在连接实时 SAN60 + RTK…'; band.value = '等待频段'; interpolationStatus.value = '等待空间采样点' }; 
  let initial = true
  observer = new ResizeObserver(entries => {
    const rect = entries[0]!.contentRect
    if (!rect.width || !rect.height) return
    pendingZoom.value = null
    width.value = rect.width
    height.value = rect.height
    if (initial && !demo.value && !samples.value.length) showQixia()
    else draw()
    initial = false
  }); if (stage.value) observer.observe(stage.value); void poll() })
onBeforeUnmount(() => { disposed = true; gaodeCacheRequest.abort(); cancelZoomLoad(); clearTimeout(timer); observer?.disconnect() })
onActivated(() => { if (inactive) { inactive = false; draw(); void poll() } })
onDeactivated(() => { enlarged.value = false; inactive = true; cancelZoomLoad(); ++samplingGeneration; clearTimeout(timer) })
</script>

<template>
  <div class="heatmap-app" :class="{ embedded }">
    <header class="top"><div class="brand"><span class="brand-icon">◉</span><div><strong>电磁空间态势</strong><small>ELECTROMAGNETIC FIELD / SATELLITE</small></div></div><nav><RouterLink to="/situational-awareness">频谱与定位</RouterLink><span class="selected">卫星热力图</span></nav><div class="status"><i :class="{ live: online && !demo }" />{{ recorded ? '已保存的采集记录' : demo ? '示例预览' : online ? '本机实时连接' : '等待本机设备' }}</div></header>
    <div class="summary">
      <div class="summary-title"><MapIcon :size="18" />卫星信号热力图</div>
      <div class="readings">
        <div><span>有效采样点</span><strong>{{ samples.length.toLocaleString() }}</strong></div>
        <div><span>最强功率</span><strong>{{ peak?.dbm.toFixed(1) ?? '—' }} <small>dBm</small></strong></div>
        <div><span>目标频段</span><strong>{{ band }}</strong></div>
        <div><span>定位状态</span><strong>{{ quality }}</strong></div>
      </div>
      <div class="actions">
        <button :aria-expanded="settingsOpen" aria-controls="heat-settings" @click="settingsOpen = !settingsOpen">
          {{ settingsOpen ? '收起设置' : '展开设置' }}
        </button>
        <button :disabled="!samples.length" @click="exportData"><Download :size="14" />导出测量数据</button>
      </div>
    </div>
    <main>
      <aside v-show="settingsOpen" id="heat-settings">
        <section>
          <h2>数据输入</h2>
          <label>数据源
            <select :value="recorded ? 'recorded' : demo ? 'demo' : 'local'" :disabled="restarting" @change="selectDataSource">
              <option value="demo">示例数据 · 效果预览</option>
              <option value="local">实时 SAN60 + RTK</option>
              <option v-if="recorded" value="recorded">已导入的联合采集记录</option>
            </select>
          </label>
          <label class="import-capture"><Upload :size="14" />导入联合采集记录
            <input type="file" accept=".json,application/json" :disabled="restarting" @change="importCapture">
          </label>
          <p v-if="importFeedback" class="restart-feedback" role="status">{{ importFeedback }}</p>
          <div class="source"><i :class="{ live: online && !demo && !recorded }" />{{ message }}</div>
        </section>
        <section>
          <h2>地图图层</h2>
          <label>卫星影像源
            <select v-model="imagery" @change="changeImagery">
              <option value="amap">高德卫星影像</option>
              <option value="eox">EOX Sentinel-2（对比）</option>
            </select>
          </label>
          <label class="check"><input v-model="heat" type="checkbox" @change="draw">信号强度热力图 <span class="swatch" /></label>
          <label class="check"><input v-model="track" type="checkbox">采样轨迹 <span class="line" /></label>
          <label class="check"><input v-model="bounds" type="checkbox">测量区域边界 <span class="outline" /></label>
          <label class="range">热力图不透明度 <b>{{ opacity }}%</b>
            <input v-model.number="opacity" type="range" min="10" max="95" :disabled="!heat" @input="draw">
          </label>
          <p class="note">{{ interpolationStatus }}</p>
        </section>
      <section class="measurement-info"><h2>测试参数与范围 <span>{{ demo ? '示例' : '实测' }}</span></h2>
        <label>目标频率<select :value="targetCenterMhz" :disabled="demo || restarting" @change="changeTargetFrequency"><option v-if="!frequencyOptions.some(option => Math.abs(option.value - targetCenterMhz) < 1e-6)" :value="targetCenterMhz">当前频率（{{ mhz(targetCenterMhz) }}）</option><option v-for="option in frequencyOptions" :key="option.value" :value="option.value">{{ option.label }}</option></select></label>
        <button class="restart-sampling" type="button" :disabled="demo || restarting || !!recorded" @click="restartSampling">{{ restarting ? '正在重新开始…' : '重新采集' }}</button>
        <p v-if="restartFeedback" class="restart-feedback" role="status">{{ restartFeedback }}</p>
        <dl>
          <dt>中心频率</dt><dd>{{ mhz(frequencyInfo?.center) }}<small v-if="!demo" class="auto-label">固定目标频率</small></dd>
          <dt>带宽</dt><dd>{{ mhz(frequencyInfo?.bandwidth) }}</dd>
          <dt>最小经度</dt><dd>{{ coordinate(coordinateRange?.minLon, 'lon') }}</dd>
          <dt>最大经度</dt><dd>{{ coordinate(coordinateRange?.maxLon, 'lon') }}</dd>
          <dt>最小纬度</dt><dd>{{ coordinate(coordinateRange?.minLat, 'lat') }}</dd>
          <dt>最大纬度</dt><dd>{{ coordinate(coordinateRange?.maxLat, 'lat') }}</dd>
        </dl><p class="note">{{ demo ? '示例频段。' : '按所选中心频率固定监测，带宽 4 MHz。切换频率或重新采集会清空当前在线样点与热力图，已保存文件保留。' }}经纬度范围来自有效采样点（WGS84）。</p>
      </section>
      <p class="note">热区表示实测接收功率较高的位置。{{ imagery === 'amap' ? '影像清晰度取决于当地卫星底图。' : '区域级合成影像，近距离放大会模糊。' }}</p>
    </aside><div ref="stage" class="map" :class="{ enlarged }" tabindex="0" aria-label="卫星信号分布地图" @keydown.esc="enlarged = false" :aria-busy="!!pendingZoom" @pointerdown="down" @pointermove="move" @pointerup="endDrag" @pointercancel="endDrag" @lostpointercapture="endDrag" @wheel.prevent="zoomBy($event.deltaY < 0 ? 1 : -1)">
      <img v-for="tile in overview" :key="tile.key" class="tile" alt="" draggable="false" fetchpriority="low"
        :src="tile.url" :style="{ left: tile.x + 'px', top: tile.y + 'px', width: tile.size + 'px', height: tile.size + 'px' }">
      <div v-for="layer in tileLayers" :key="layer.id" class="imagery-layer" :class="{ 'imagery-pending': layer.loaded }" aria-hidden="true">
        <img v-tile-retry v-for="tile in layer.tiles" :key="tile.key" class="tile" :class="{ 'tile-awaiting-decode': layer.loaded && !layer.loaded.has(tile.key) }" :src="tile.url" :data-fallback="tile.fallback" :data-visible="tile.visible" :style="{ left: tile.x + 'px', top: tile.y + 'px', width: tile.size + 'px', height: tile.size + 'px' }" draggable="false" alt="" @load="tileLoaded(layer.id, tile.key, $event)" @error="onTileError(layer.id, tile.key, $event)">
      </div>
      <canvas ref="canvas" class="overlay" />
      <svg class="overlay" :viewBox="`0 0 ${width} ${height}`"><rect v-if="bounds && extent" :x="extent.x" :y="extent.y" :width="extent.w" :height="extent.h" fill="none" stroke="#e7dd90" stroke-width="1.5" stroke-dasharray="7 5"/><polyline v-if="track" :points="path" fill="none" stroke="#7bfff0" stroke-opacity=".8" stroke-width="1.5"/><g v-if="peakPosition"><circle :cx="peakPosition.x" :cy="peakPosition.y" r="12" fill="none" stroke="#fff"/><circle :cx="peakPosition.x" :cy="peakPosition.y" r="3" fill="white"/><text :x="peakPosition.x + 18" :y="peakPosition.y - 14" fill="white" stroke="#071b24" stroke-width="3" paint-order="stroke" font-size="13">峰值 {{ peak?.dbm.toFixed(1) }} dBm</text></g></svg>
      <div class="map-top">
        <button type="button" title="返回南京市栖霞区全景" @click="showQixia"><LocateFixed :size="14" />南京市栖霞区</button>
        <span>{{ imageryName }}</span>
        <span :class="{ warning: demo || (!online && !recorded) }">
          {{ demo ? '示例数据 · 非实测' : recorded ? '已保存的实测记录' : online ? '实时采集' : samples.length ? '历史采样' : '等待采集' }}
        </span>
      </div>
      <div v-if="mapError" class="map-alert">部分影像加载失败，缩放仍可用</div>
      <div v-if="!demo && !samples.length" class="empty">
        {{ recorded ? '本频段暂无采样点' : online ? '等待有效定位与频谱配对' : '等待 SAN60 与 RTK 采样' }}
      </div>
      <div class="map-tools">
        <button :aria-label="enlarged ? '还原地图' : '放大视图'" :title="enlarged ? '还原地图 (Esc)' : '放大视图'" @click="enlarged = !enlarged">
          <Minimize2 v-if="enlarged" :size="17" /><Maximize2 v-else :size="17" />
        </button>
        <button aria-label="放大地图" :disabled="zoom >= 22" title="放大地图" @click="zoomBy(1)"><Plus :size="18" /></button>
        <output class="zoom-level" aria-label="地图缩放级别">{{ zoom }}</output>
        <button aria-label="缩小地图" :disabled="zoom <= 3" title="缩小地图" @click="zoomBy(-1)"><Minus :size="18" /></button>
        <button aria-label="定位测量区域" title="定位测量区域" :disabled="!samples.length" @click="locate"><LocateFixed :size="18" /></button>
      </div>
      <div v-show="heat" class="legend">
        <div>接收功率 <b>dBm</b></div>
        <div class="gradient">
          <i v-if="peak" :style="{ left: Math.max(0, Math.min(100, (peak.dbm + 100) / 60 * 100)) + '%' }" />
        </div>
        <div class="ticks"><span>−100</span><span>−80</span><span>−60</span><span>−40</span></div>
      </div>
      <div class="map-footer"><span>{{ coordinate(latitude, 'lat') }} · {{ coordinate(longitude, 'lon') }} <b>WGS84</b></span><a v-if="imagery === 'amap'" href="https://www.amap.com" target="_blank" rel="noreferrer">© 高德地图 · 卫星影像</a><a v-else href="https://maps.eox.at" target="_blank" rel="noreferrer">Sentinel-2 cloudless © EOX · Contains modified Copernicus Sentinel data 2024</a></div>
      <div class="scale" :style="{ width: mapScale.pixels + 'px' }">{{ mapScale.label }}</div>
    </div></main>
  </div>
</template>

<style scoped>
.heatmap-app {
  --line: #284851;
  --panel: #0b2028;
  --glass: #081d25ee;
  --power: linear-gradient(90deg, #0e3092, #0091d0, #11cda4, #98e03f, #ffcf31, #ff4c35);
  display: flex;
  flex-direction: column;
  gap: 12px;
  height: 100dvh;
  min-height: 520px;
  color: #d8eced;
  font: 13px/1.5 'Microsoft YaHei', sans-serif;
  container: heatmap / inline-size;
}
.heatmap-app.embedded { height: calc(100dvh - 182px); }
.embedded > .top { display: none; }
.top, .brand, nav, .summary, .actions, .summary-title, button, .import-capture, .check, h2, .map-top, .map-footer, .ticks {
  display: flex;
  align-items: center;
  gap: 8px;
}
.top { justify-content: space-between; padding: 12px; }
.brand small { display: block; }
nav a, .summary-title svg, .range b, .readings div:nth-child(2) strong { color: #72e3cf; }
.summary, section, .map { border: 1px solid var(--line); border-radius: 10px; background: var(--panel); }
.summary { justify-content: space-between; flex-wrap: wrap; padding: 12px 16px; gap: 14px; }
.summary-title { font-size: 15px; font-weight: 600; }
.readings { display: flex; flex: 1; justify-content: space-evenly; gap: 12px; }
.readings > div { padding-left: 16px; border-left: 1px solid var(--line); }
.readings span, label, dt, .note, .readings small { font-size: 12px; color: #99b7be; }
.readings strong { display: block; margin-top: 3px; color: #ecfafa; font: 600 16px/1.3 Consolas, 'Microsoft YaHei', sans-serif; }
.readings small { font-weight: 400; }
main { display: flex; flex: 1; min-height: 0; gap: 14px; }
aside { width: clamp(258px, 22%, 305px); flex: none; overflow: auto; scrollbar-width: thin; scrollbar-color: #365963 transparent; padding-right: 4px; }
section { padding: 14px; margin-bottom: 10px; }
h2 { font-size: 14px; margin: 0 0 10px; justify-content: space-between; }
h2 span { font-size: 11px; color: #92b3ba; }
button, .import-capture, select {
  box-sizing: border-box;
  justify-content: center;
  padding: 8px 11px;
  border-radius: 6px;
  border: 1px solid #345960;
  font: inherit;
  font-size: 12px;
  color: #d1ebea;
  background: #14333c;
  cursor: pointer;
}
button:hover:not(:disabled), .import-capture:hover { border-color: #61c7b8; color: #92f2dc; }
button:disabled { opacity: .5; cursor: default; }
button:focus-visible, .import-capture:focus-within, select:focus-visible { outline: 2px solid #72e3cf; }
select { display: block; width: 100%; margin: 5px 0 10px; background: #071b24; }
.import-capture { position: relative; overflow: hidden; border-style: dashed; }
.import-capture input { position: absolute; inset: 0; width: 100%; opacity: 0; cursor: pointer; }
.source, .restart-feedback { margin-top: 10px; font-size: 12px; color: #adc8cb; overflow-wrap: anywhere; }
.source i { display: inline-block; width: 7px; height: 7px; border-radius: 50%; margin-right: 7px; background: #e4b974; }
.source i.live { background: #6ce3bc; }
.check { margin: 11px 0; color: #d2e6e6; cursor: pointer; }
input { accent-color: #61d5c1; }
.check input { width: 15px; height: 15px; margin: 0; }
.swatch, .line, .outline { margin-left: auto; width: 26px; height: 5px; background: var(--power); }
.line { height: 2px; background: #7bfff0; }
.outline { height: 11px; background: none; border: 1px dashed #e7dd90; }
.range { display: block; padding-top: 8px; }
.range b { float: right; }
.range input { display: block; width: 100%; margin: 8px 0 0; }
.note { margin: 10px 0 0; line-height: 1.7; }
.restart-sampling { width: 100%; background: #195348; color: #bdf6e8; }
dl { display: grid; grid-template-columns: auto minmax(0, 1fr); gap: 8px; margin: 14px 0; }
dd { text-align: right; margin: 0; font: 13px Consolas, monospace; overflow-wrap: anywhere; }
.auto-label { display: block; font: 11px 'Microsoft YaHei', sans-serif; color: #86c6bb; }
.map { position: relative; min-width: 0; flex: 1; overflow: hidden; touch-action: none; cursor: grab; background: #142e36; isolation: isolate; }
.map:active { cursor: grabbing; }
.map.enlarged { position: fixed; inset: 12px; z-index: 1300; box-shadow: 0 0 0 100vmax #020c13ed; }
.imagery-layer, .overlay { position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none; }
.tile-awaiting-decode { visibility: hidden; }
.tile { position: absolute; max-width: none; user-select: none; }
.map-top, .map-tools, .legend, .map-footer, .scale, .empty, .map-alert { position: absolute; font-size: 12px; }
.map-top, .legend, .scale, .empty, .map-alert { pointer-events: none; }
.map-top button { pointer-events: auto; background: #073a40ed; color: #aefff0; border: 1px solid #48b6ac; gap: 5px; }
.map-top { top: 14px; left: 14px; gap: 6px; flex-wrap: wrap; max-width: calc(100% - 80px); }
.map-top span, .legend, .empty, .map-alert, .map-tools {
  border: 1px solid #69898e80;
  background: var(--glass);
  border-radius: 7px;
  box-shadow: 0 3px 14px #0003;
  padding: 7px 11px;
}
.map-top .warning, .map-alert { color: #ffdb94; background: #322b1dee; }
.map-tools { display: grid; right: 14px; top: 14px; padding: 3px; }
.map-tools button { width: 34px; height: 34px; border: none; background: transparent; padding: 0; }
.map-tools button:hover:not(:disabled) { background: #255660; }
.map-tools button:first-child, .map-tools button:last-child { border-radius: 0; }
.map-tools button:first-child { border-bottom: 1px solid #39555a; }
.map-tools button:last-child { border-top: 1px solid #39555a; }
.zoom-level { text-align: center; font: 13px Consolas, monospace; color: #93e6d8; }
.legend { bottom: 46px; right: 14px; width: clamp(165px, 25%, 250px); padding: 10px 14px; }
.legend b { float: right; color: #a5bfc5; font-weight: 400; }
.gradient { position: relative; height: 9px; border-radius: 3px; background: var(--power); margin: 9px 0 5px; }
.gradient i { position: absolute; top: -3px; bottom: -3px; width: 3px; transform: translateX(-50%); border-radius: 2px; background: white; box-shadow: 0 0 3px #05151e; }
.ticks, .map-footer { justify-content: space-between; color: #c6dadd; font: 11px Consolas, monospace; }
.map-footer { bottom: 0; left: 0; right: 0; padding: 9px 14px; background: var(--glass); flex-wrap: wrap; }
.map-footer a { color: #b7cbd0; text-decoration: none; font: 11px sans-serif; }
.map-footer b { color: #74d9c9; }
.scale { left: 16px; bottom: 50px; color: white; text-align: center; border: 2px solid white; border-top: 0; padding-bottom: 3px; text-shadow: 0 1px 4px black, 0 0 3px black; box-shadow: 0 1px 2px #0008; }
.empty, .map-alert { top: 50%; left: 50%; transform: translate(-50%, -50%); width: max-content; max-width: calc(100% - 110px); text-align: center; }
.empty { top: auto; bottom: 47px; transform: translateX(-50%); }
.map-alert { top: 90px; }
@container heatmap (max-width: 1100px) {
  .summary-title { display: none; }
  .readings > div { padding-left: 8px; }
  .readings strong { font-size: 14px; }
}
@container heatmap (max-width: 890px) {
  main { flex-direction: column-reverse; }
  aside { display: grid; grid-template-columns: 1fr 1fr; width: auto; gap: 10px; max-height: 235px; }
  .readings { flex-basis: 100%; justify-content: space-between; }
  .map { min-height: 380px; }
  .summary { gap: 9px; }
}
@container heatmap (max-width: 580px) {
  .readings { display: grid; grid-template-columns: 1fr 1fr; }
  aside { grid-template-columns: 1fr; }
  .map-footer { font-size: 10px; gap: 4px; }
  .legend { bottom: 66px; right: 8px; }
  .scale { bottom: 70px; left: 8px; }
  .map-top span { padding: 5px 7px; }
}
@media (max-width: 1150px) {
  .heatmap-app.embedded { min-height: 850px; }
}
</style>
