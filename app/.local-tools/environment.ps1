$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot
$bundle=Split-Path $repo
$tools=Join-Path $bundle 'runtime'
$secrets=Get-Content (Join-Path $repo '.local-tools\local-secrets.json') -Raw | ConvertFrom-Json
$env:UAVUSV_RUNTIME=$tools
$env:PYTHON_HOME=Join-Path $tools 'python'
$env:JAVA_HOME=(Get-ChildItem (Join-Path $tools 'java') -Directory | Select-Object -First 1).FullName
$env:Path="$(Join-Path $tools 'node');$env:JAVA_HOME\bin;$env:PYTHON_HOME;"+$env:Path
$env:MAVEN_USER_HOME=Join-Path $tools 'maven-home'
$env:MAVEN_OPTS='-Dmaven.repo.local='+(Join-Path $tools 'maven-repository')
$env:MYSQL_URL='jdbc:mysql://127.0.0.1:3307/uav_usv_platform?useUnicode=true&characterEncoding=utf8&serverTimezone=Asia/Shanghai&useSSL=false&allowPublicKeyRetrieval=true'
$env:MYSQL_USERNAME='uavusv'
$env:MYSQL_PASSWORD=$secrets.MysqlPassword
$env:BOOTSTRAP_ADMIN_USERNAME='admin'
$env:BOOTSTRAP_ADMIN_PASSWORD=$secrets.AdminPassword
$env:PLATFORM_INTEGRATION_TOKEN=$secrets.IntegrationToken
$env:APP_ALGORITHM_PYTHON_COMMAND=Join-Path $repo 'algorithm-service\.venv\Scripts\python.exe'
$env:APP_ALGORITHM_RUNNER_PATH=Join-Path $repo 'algorithm-service\runner.py'
$env:VISUAL_SENSOR_WEBSOCKET_ENABLED='false'
$env:VISUAL_SENSOR_WEBSOCKET_URL='ws://10.16.88.211:8765/ws'
$env:APP_GIMBAL_CAMERA_ENABLED='true'
$env:APP_GIMBAL_CAMERA_GATEWAY_URL='http://192.168.10.32:18780'
$env:APP_GIMBAL_CAMERA_GATEWAY_TOKEN=$secrets.GimbalAdapterToken
$env:APP_GIMBAL_CAMERA_STREAM_ENABLED='true'
$env:APP_GIMBAL_CAMERA_STREAM_WS_URL='ws://192.168.10.32:18765/ws'
$env:ROS_ENABLED='true'
$env:ROS_TRANSPORT='dual-test'
$env:ROS_STATE_AUTHORITY='v1'
$env:ROS_WEBSOCKET_URL='ws://192.168.10.32:18766/ws'
$env:LIDAR_STREAM_WS_URL='ws://192.168.10.32:18767/ws'
$env:MOTOR_CONTROL_ENABLED='true'
$env:MOTOR_CONTROL_GATEWAY_URL='http://192.168.10.32:18781'
$env:MOTOR_CONTROL_GATEWAY_TOKEN=$secrets.MotorControlToken
$env:GREEN_BOAT_ROOT=Join-Path $bundle 'extras\green-boat'
$env:GREEN_BOAT_ENABLED='true'
$env:GREEN_BOAT_EXECUTE_ENABLED='false'
$env:GREEN_BOAT_TOKEN=$secrets.VoiceAsrToken
$env:ASR_ENGINE='whisper-small'
$env:ASR_MODEL_PATH=Join-Path $repo 'asr-service\models\whisper-small'
$env:ASR_CPU_THREADS='6'
$env:ASR_BEAM_SIZE='2'
$env:ASR_PORT='18082'
$env:ASR_SERVICE_TOKEN=$secrets.VoiceAsrToken
$env:PYTHONIOENCODING='utf-8'
$env:APP_VOICEINTELLIGENCE_ENABLED='true'
$env:APP_VOICEINTELLIGENCE_PROVIDER='local'
$env:APP_VOICEINTELLIGENCE_INTENT_PROVIDER='rules'
$env:APP_VOICEINTELLIGENCE_BASE_URL='http://127.0.0.1:18082'
$env:APP_VOICEINTELLIGENCE_TOKEN=$secrets.VoiceAsrToken
$env:APP_VOICEINTELLIGENCE_MODEL_REVISION='536b0662742c02347bc0e980a01041f333bce120+uav-usv-domain-prompt-v2-beam-2'
$env:APP_VOICEINTELLIGENCE_MODEL_ALIAS='whisper-small-cpu-int8-r1'
$env:APP_VOICEINTELLIGENCE_RESULT_ENCRYPTION_KEY=$secrets.VoiceResultEncryptionKey
$env:VITE_VOICE_P1_PREPARATION='true'
$env:VITE_VOICE_P1_BACKEND='true'
$env:VITE_VOICE_P1_MOCK='false'
$env:VITE_VOICE_P0_MOCK='false'
$env:VITE_VOICE_ASR_ONLY='true'
Set-Location $repo

# Keep application temporary files on the deployment disk.
$platformTemp=Join-Path $tools 'tmp'
New-Item -ItemType Directory -Force -Path $platformTemp | Out-Null
$env:TEMP=$platformTemp
$env:TMP=$platformTemp
$env:JAVA_TOOL_OPTIONS='-Djava.io.tmpdir='+$platformTemp

# Independent local ground-station telemetry adapter.
$env:GROUND_STATION_ENABLED='true'
$env:GROUND_STATION_CONTROL_ENABLED='false'
$env:GROUND_STATION_GATEWAY_URL='http://127.0.0.1:18089'
$env:GROUND_STATION_TOKEN=$secrets.GroundStationToken
$env:SAN60_LIVE_STREAM='uav-01/uav_01_san60'
