$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root '.local-tools\environment.ps1')
$python = Join-Path $tools 'python\python.exe'
$entry = Join-Path $root 'vehicle-gateway\uav_wifi_telemetry.py'
$pidFile = Join-Path $root '.local-tools\uav-wifi-telemetry.pid'
if (Test-Path -LiteralPath $pidFile) {
    $adapterId = [int](Get-Content -LiteralPath $pidFile)
    $running = Get-CimInstance Win32_Process -Filter "ProcessId=$adapterId" -ErrorAction SilentlyContinue
    if ($running -and $running.ExecutablePath -eq $python -and $running.CommandLine.Contains($entry)) { return }
}
$arguments = @(('"' + $entry + '"'), ('"' + $root + '"'))
$logs = Join-Path $root '.logs'
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$process = Start-Process $python -ArgumentList $arguments -WorkingDirectory (Split-Path $entry) -WindowStyle Hidden `
    -RedirectStandardOutput (Join-Path $logs 'uav-wifi-telemetry.out.log') `
    -RedirectStandardError (Join-Path $logs 'uav-wifi-telemetry.err.log') -PassThru
$process.Id | Set-Content -LiteralPath $pidFile
Write-Output "UAV read-only Wi-Fi telemetry started (PID $($process.Id))."
