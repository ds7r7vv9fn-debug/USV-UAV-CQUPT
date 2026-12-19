param([switch]$NoBrowser)
$ErrorActionPreference = 'Stop'
$projectRoot = $PSScriptRoot
$url = 'http://127.0.0.1:5174/'
$startupLock = [Threading.Mutex]::new($false, 'Local\UAVUSVPlatformStartup')
$ownsLock = $false

function Test-HttpReady([string]$Address, [switch]$Health) {
    try {
        if ($Health) { return (Invoke-RestMethod $Address -TimeoutSec 2).status -eq 'UP' }
        return (Invoke-WebRequest $Address -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200
    } catch { return $false }
}

function Wait-HttpReady([string]$Address, [int]$Seconds, $Child, [switch]$Health) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    do {
        if (Test-HttpReady $Address -Health:$Health) { return }
        if ($Child -and $Child.HasExited) { throw "Service exited. See $projectRoot\.logs" }
        Start-Sleep -Milliseconds 500
    } until ((Get-Date) -gt $deadline)
    throw "Service did not become ready: $Address. See $projectRoot\.logs"
}

function Test-DatabasePort {
    $probe = [Net.Sockets.TcpClient]::new()
    try { $probe.Connect('127.0.0.1', 3307); return $true }
    catch { return $false }
    finally { $probe.Dispose() }
}

try {
    $ownsLock = $startupLock.WaitOne(0)
    if (-not $ownsLock) {
        Write-Output 'Another startup is running. Waiting for the website...'
        Wait-HttpReady $url 120 $null
        if (-not $NoBrowser) { Start-Process $url }
        return
    }
    . (Join-Path $projectRoot '.local-tools\environment.ps1')
    New-Item -ItemType Directory -Force -Path (Join-Path $projectRoot '.logs') | Out-Null

    Write-Output '[1/3] Starting database...'
    if (-not (Test-DatabasePort)) {
        $mysql = Join-Path $tools 'mysql\mysql-8.4.13-winx64\bin\mysqld.exe'
        $mysqlIni = Join-Path $tools 'mysql.ini'
        $database = Start-Process $mysql -ArgumentList ('--defaults-file="' + $mysqlIni + '"'), '--console' `
            -WorkingDirectory (Join-Path $tools 'mysql-data') -WindowStyle Hidden `
            -RedirectStandardOutput "$projectRoot\.logs\mysql.out.log" -RedirectStandardError "$projectRoot\.logs\mysql.err.log" -PassThru
        $deadline = (Get-Date).AddSeconds(45)
        do {
            if (Test-DatabasePort) { break }
            if ($database.HasExited) { throw 'Database exited. See app\.logs\mysql.err.log' }
            Start-Sleep -Milliseconds 500
        } until ((Get-Date) -gt $deadline)
        if (-not (Test-DatabasePort)) { throw 'Database did not become ready. See app\.logs\mysql.err.log' }
    }

    Write-Output '[2/3] Starting backend...'
    $healthUrl = 'http://127.0.0.1:8081/actuator/health'
    if (-not (Test-HttpReady $healthUrl -Health)) {
        $jar = Join-Path $projectRoot 'backend\target\platform-backend-0.1.0-SNAPSHOT.jar'
        $backend = Start-Process "$env:JAVA_HOME\bin\java.exe" -ArgumentList '-jar', ('"' + $jar + '"'), '--server.address=127.0.0.1' `
            -WorkingDirectory $projectRoot -WindowStyle Hidden `
            -RedirectStandardOutput "$projectRoot\.logs\backend.out.log" -RedirectStandardError "$projectRoot\.logs\backend.err.log" -PassThru
        $backend.Id | Set-Content -LiteralPath "$projectRoot\.local-tools\backend.pid"
        Wait-HttpReady $healthUrl 90 $backend -Health
    }

    Write-Output '[3/3] Starting frontend...'
    if (-not (Test-HttpReady $url)) {
        $vite = Join-Path $projectRoot 'frontend\node_modules\vite\bin\vite.js'
        $frontend = Start-Process "$tools\node\node.exe" -ArgumentList ('"' + $vite + '"'), '--host', '127.0.0.1', '--port', '5174', '--strictPort' `
            -WorkingDirectory "$projectRoot\frontend" -WindowStyle Hidden `
            -RedirectStandardOutput "$projectRoot\.logs\frontend.out.log" -RedirectStandardError "$projectRoot\.logs\frontend.err.log" -PassThru
        $frontend.Id | Set-Content -LiteralPath "$projectRoot\.local-tools\frontend.pid"
        Wait-HttpReady $url 45 $frontend
    }
    if (-not $NoBrowser) { Start-Process $url }
    Write-Output "Website ready: $url"

    # Load device adapters and models after the website is available.
    # Their readiness is independent of the web server.
    try {
        $worker = Join-Path $projectRoot 'scripts\start-platform-devices.ps1'
        $workerPidFile = Join-Path $projectRoot '.local-tools\startup-devices.pid'
        $workerRunning = $false
        if (Test-Path -LiteralPath $workerPidFile) {
            $workerProcessId = [int](Get-Content -LiteralPath $workerPidFile)
            $existingWorker = Get-CimInstance Win32_Process -Filter "ProcessId=$workerProcessId" -ErrorAction SilentlyContinue
            $workerRunning = $existingWorker -and $existingWorker.CommandLine -and $existingWorker.CommandLine.Contains($worker)
        }
        if (-not $workerRunning) {
            $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $workerProcess = Start-Process $windowsPowerShell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"') `
                -WorkingDirectory $projectRoot -WindowStyle Hidden `
                -RedirectStandardOutput "$projectRoot\.logs\startup-devices.out.log" -RedirectStandardError "$projectRoot\.logs\startup-devices.err.log" -PassThru
            $workerProcess.Id | Set-Content -LiteralPath $workerPidFile
        }
    } catch { Write-Warning "Website is ready; device startup: $($_.Exception.Message)" }
} catch {
    Write-Host "STARTUP FAILED: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if ($ownsLock) { $startupLock.ReleaseMutex() }
    $startupLock.Dispose()
}
