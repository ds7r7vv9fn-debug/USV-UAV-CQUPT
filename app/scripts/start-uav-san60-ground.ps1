$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $projectRoot '.local-tools\environment.ps1')
$python = Join-Path $tools 'python\python.exe'
$entry = Join-Path $projectRoot 'vehicle-gateway\uav_san60_ground.py'
$config = Join-Path $projectRoot '.local-tools\uav-san60.json'
$pidFile = Join-Path $projectRoot '.local-tools\uav-san60-ground.pid'
if (-not (Test-Path -LiteralPath $config)) { return }
if (Test-Path -LiteralPath $pidFile) {
    $adapterId = [int](Get-Content -LiteralPath $pidFile)
    $process = Get-CimInstance Win32_Process -Filter "ProcessId=$adapterId" -ErrorAction SilentlyContinue
    if ($process -and $process.ExecutablePath -eq $python -and $process.CommandLine.Contains($entry)) { return }
}
$arguments = @(('"' + $entry + '"'), '--config', ('"' + $config + '"'))
$process = Start-Process $python -ArgumentList $arguments -WorkingDirectory (Split-Path $entry) -WindowStyle Hidden `
    -RedirectStandardOutput (Join-Path $projectRoot '.logs\uav-san60-ground.out.log') `
    -RedirectStandardError (Join-Path $projectRoot '.logs\uav-san60-ground.err.log') -PassThru
$process.Id | Set-Content -LiteralPath $pidFile
Write-Output "UAV SAN60 relay started (PID $($process.Id))."
