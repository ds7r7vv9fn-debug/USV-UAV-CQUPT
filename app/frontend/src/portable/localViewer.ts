import { AxiosError } from 'axios'
import { http } from '@/api/http'
import { useAuthStore } from '@/stores/auth'
import { useConnectivityStore } from '@/stores/connectivity'
import { offlineMessage } from './edition'

// The desktop host has no API, credentials, proxy or writable HTTP endpoints.
// A real platform always opens separately and owns its own session.
export function installLocalViewer() {
  if (location.origin !== 'http://127.0.0.1:17874') {
    throw new Error('请从本地版 EXE 打开网页')
  }
  document.title = 'UAV-USV 本地版 · 协同仿真平台'
  http.defaults.adapter = async config => {
    throw new AxiosError(offlineMessage, 'LOCAL_ONLY', config, undefined, {
      config, headers: {}, status: 403, statusText: 'Local viewer',
      data: { code: 'LOCAL_ONLY', message: offlineMessage },
    })
  }
  useConnectivityStore().markFailure('OFFLINE', offlineMessage)
  useAuthStore().$patch({ initialized: true, user: { username: '本地访客', role: 'VIEWER' } })
}
