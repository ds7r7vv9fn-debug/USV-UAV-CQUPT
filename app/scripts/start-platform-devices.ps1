$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $projectRoot '.local-tools\environment.ps1')

foreach ($entry in @(
    @{ Name='Ground station'; Path='scripts\start-local-ground-station.ps1'; Args=@{} }
    @{ Name='Semantic telemetry'; Path='scripts\start-semantic-ground-link.ps1'; Args=@{} }
    @{ Name='USV radio telemetry'; Path='scripts\start-radio-ground-link.ps1'; Args=@{} }
    @{ Name='UAV Wi-Fi telemetry'; Path='scripts\start-uav-wifi-telemetry.ps1'; Args=@{} }
    @{ Name='UAV SAN60 spectrum'; Path='scripts\start-uav-san60-ground.ps1'; Args=@{} }
    @{ Name='RTK'; Path='启动差分客户端.ps1'; Args=@{NoBrowser=$true} }
    @{ Name='Dual RTK corrections'; Path='scripts\start-dual-rtcm.ps1'; Args=@{} }
    @{ Name='Voice model'; Path='启动语音模型.ps1'; Args=@{} }
    @{ Name='Green boat preview'; Path='启动绿船识别.ps1'; Args=@{} }
)) {
    try {
        Write-Output "Starting $($entry.Name)..."
        $arguments = $entry.Args
        & (Join-Path $projectRoot $entry.Path) @arguments
    } catch { Write-Warning "$($entry.Name): $($_.Exception.Message)" }
}

try {
    $bridge = Join-Path $bundle 'extras\san60-live\san60_live_bridge.exe'
    if (-not (Test-Path -LiteralPath $bridge)) { $bridge='J:\SAN60电子探测仪\cpp_collector\san60_live_bridge.exe' }
    $pidFile = Join-Path $projectRoot '.local-tools\san60-live.pid'
    $bridgeUp = $false
    if (Test-Path -LiteralPath $pidFile) {
        $bridgeProcessId = [int](Get-Content -LiteralPath $pidFile)
        $bridgeProcess = Get-Process -Id $bridgeProcessId -ErrorAction SilentlyContinue
        $bridgeUp = $bridgeProcess -and $bridgeProcess.Path -eq $bridge
    }
    if (-not $bridgeUp) {
        if (-not (Test-Path -LiteralPath $bridge)) { throw "SAN60 live bridge is missing: $bridge" }
        $process = Start-Process $bridge -WorkingDirectory (Split-Path $bridge) -WindowStyle Hidden `
            -RedirectStandardOutput "$projectRoot\.logs\san60-live.out.log" -RedirectStandardError "$projectRoot\.logs\san60-live.err.log" -PassThru
        $process.Id | Set-Content -LiteralPath $pidFile
    }
} catch { Write-Warning "SAN60: $($_.Exception.Message)" }
