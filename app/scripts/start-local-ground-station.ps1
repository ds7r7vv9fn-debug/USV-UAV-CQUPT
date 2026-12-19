param([switch]$Stop)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $projectRoot '.local-tools\environment.ps1')
$python = Join-Path $tools 'python\python.exe'
$entry = Join-Path $projectRoot 'vehicle-gateway\run_local.py'
$config = Join-Path $projectRoot 'vehicle-gateway\config.local.json'
$pidFile = Join-Path $projectRoot '.local-tools\ground-station.pid'
$owned = $false
if (Test-Path -LiteralPath $pidFile) {
    $adapterId = [int](Get-Content -LiteralPath $pidFile)
    $process = Get-CimInstance Win32_Process -Filter "ProcessId=$adapterId" -ErrorAction SilentlyContinue
    $owned = $process -and $process.ExecutablePath -eq $python -and $process.CommandLine.Contains($entry)
}
if ($Stop) {
    if ($owned) { [Diagnostics.Process]::GetProcessById($adapterId).Kill() }
    return
}
if ($owned) { return }
if (-not $env:GROUND_STATION_TOKEN -or $env:GROUND_STATION_TOKEN.Length -lt 32) { throw 'Local ground-station token is missing.' }
if (-not (Test-Path -LiteralPath $config)) { throw 'Local ground-station configuration is missing.' }
if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'vehicle-gateway\.deps\pymavlink'))) { throw 'Install vehicle-gateway requirements into vehicle-gateway/.deps first.' }
$arguments = @(('"' + $entry + '"'), '--config', ('"' + $config + '"'))
$process = Start-Process $python -ArgumentList $arguments -WorkingDirectory (Split-Path $entry) -WindowStyle Hidden -RedirectStandardOutput (Join-Path $projectRoot '.logs\ground-station-live.out.log') -RedirectStandardError (Join-Path $projectRoot '.logs\ground-station-live.err.log') -PassThru
$process.Id | Set-Content -LiteralPath $pidFile
Write-Output "Local ground-station adapter started (PID $($process.Id)); control remains disabled."
