// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { createPinia, disposePinia, setActivePinia } from 'pinia'
import { http } from '@/api/http'
import { useAuthStore } from '@/stores/auth'
import { useConnectivityStore } from '@/stores/connectivity'
import { usePlatformWaypointStore } from '@/stores/platformWaypoint'
import { installLocalViewer } from '../localViewer'

vi.mock('../edition', () => ({ localEdition: true, offlineMessage: '本地版未连接平台' }))

const localOrigin = 'http://127.0.0.1:17874'
const defaultAdapter = http.defaults.adapter
const pinia = () => setActivePinia(createPinia())
let stores: ReturnType<typeof pinia>[] = []

beforeEach(() => {
  stores = [pinia()]
  vi.stubGlobal('location', { origin: localOrigin })
  localStorage.clear()
})

afterEach(() => {
  http.defaults.adapter = defaultAdapter
  stores.forEach(disposePinia)
  vi.unstubAllGlobals()
})

describe('本地版与平台隔离', () => {
  it('在其他站点拒绝创建访客', () => {
    vi.stubGlobal('location', { origin: 'https://fleet.example.org' })
    expect(installLocalViewer).toThrow('请从本地版 EXE 打开网页')
    expect(useAuthStore().user).toBeNull()
    expect(http.defaults.adapter).toBe(defaultAdapter)
  })

  it('访客无管理权限，读写均在本地中止', async () => {
    installLocalViewer()
    await useAuthStore().initialize()
    expect(useAuthStore().user?.role).toBe('VIEWER')
    expect(http.defaults.adapter).not.toBe(defaultAdapter)
    await expect(http.get('/test-only')).rejects.toMatchObject({ code: 'LOCAL_ONLY' })
    await expect(http.post('/test-only', {})).rejects.toMatchObject({ code: 'LOCAL_ONLY' })
    expect(useConnectivityStore().backend).toBe('OFFLINE')
  })

  it('保留另一标签已更新的草稿和当前标签未导出的修改', () => {
    installLocalViewer()
    const first = usePlatformWaypointStore()
    first.draft.altitudeM = 30
    stores.push(pinia())
    installLocalViewer()
    const second = usePlatformWaypointStore()
    expect(second.draft.altitudeM).toBe(30)
    first.draft.altitudeM = 40
    second.draft.altitudeM = 50
    expect(second.draftConflict).toBe(true)
    expect(second.draftSaveFailed).toBe(true)
    expect(second.draft.altitudeM).toBe(50)
    stores.push(pinia())
    installLocalViewer()
    expect(usePlatformWaypointStore().draft.altitudeM).toBe(40)
  })
})
