import { createPinia } from 'pinia'
import { createApp } from 'vue'

import App from './App.vue'
import router from './router'
import { localEdition } from './portable/edition'
import { installLocalViewer } from './portable/localViewer'
import 'element-plus/theme-chalk/base.css'
import 'element-plus/theme-chalk/el-overlay.css'
import 'element-plus/theme-chalk/el-icon.css'
import 'element-plus/theme-chalk/el-button.css'
import 'element-plus/theme-chalk/el-message.css'
import 'element-plus/theme-chalk/el-message-box.css'
import './styles/main.css'
import './styles/responsive.css'
import './styles/workspace-shell.css'

const app = createApp(App)

app.use(createPinia())
if (localEdition) installLocalViewer()
app.use(router)
app.mount('#app')
