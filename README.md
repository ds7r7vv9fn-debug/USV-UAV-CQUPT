# USV-UAV-CQUPT

无人船与无人机协同网页平台，2026 年 12 月 19 日 Windows 版。包含地面站与航点规划、遥测、云台、激光雷达、SAN60 实时频谱与热力图、仿真及识别服务的本机代码。

## 安装 Windows 版

使用 [Releases](https://github.com/ds7r7vv9fn-debug/USV-UAV-CQUPT/releases) 中的 `USV-UAV-CQUPT-20261219-Windows-x64.zip` 完整部署包。GitHub 自动生成的 Source code 压缩包只含源码，便携运行环境、设备 DLL 与模型权重随完整部署包提供。

1. 校验完整 ZIP，按[部署说明](docs/Windows部署说明.txt)将两个目录解压到 J 盘根目录，避免覆盖已有部署。
2. 首次运行 `J:\UAV_USV_Platform\部署到本机.cmd`，按提示初始化独立数据库。
3. 打开 [本机网页](http://127.0.0.1:5174/)，用 `admin` 和本次生成的“首次部署信息.txt”中的随机密码登录。

完整包大小为 1,304,994,081 字节。SHA-256 校验值为

```text
bc572e07a6b9641252c7588debb57bb3426f94a4d1168ca894b961d4a78766dc
```

## 源码目录

| 路径 | 内容 |
| --- | --- |
| [app/frontend](app/frontend) | Vue、Vite、地图瓦片与当前使用的 Unity WebGL 资源 |
| [app/backend](app/backend) | Java 17、Spring Boot、REST 与 WebSocket 接口、数据库迁移 |
| [app/vehicle-gateway](app/vehicle-gateway) | 无人船语义链路、无人机 Wi-Fi 遥测、GNSS 和 SAN60 适配器 |
| [app/ntrip-client](app/ntrip-client) | 差分客户端与桥接 |
| [app/algorithm-service](app/algorithm-service) | 任务算法 |
| [app/asr-service](app/asr-service) 与 [extras/green-boat](extras/green-boat) | 语音及图像识别服务 |
| [app/scripts](app/scripts) | 本机服务与设备启动脚本 |

## 开发与配置

前端在 `app/frontend` 下使用 Node.js 24 运行 `npm ci` 和 `npm run dev`。默认开发端口为 5174，`/api` 代理至本机 8081。

后端使用 Java 17。在 `app/backend/src/main/resources` 将 `application-local.example.yml` 复制为 `application-local.yml`。在 `app/backend` 目录执行 `.\mvnw.cmd package`。运行时使用独立的 MySQL 数据库和本地环境变量，具体变量见 [environment.ps1](app/.local-tools/environment.ps1)。

地面站配置模板为 `app/vehicle-gateway/config.example.json`，运行时文件名为 `config.local.json`。无人机采用 Wi-Fi 只读遥测，按部署说明配置 `app/.local-tools/uav-san60.json`。实机连接还依赖现场网络、机载服务和匹配的访问凭据。请勿提交本机账号、令牌、控制密钥和采集记录。
