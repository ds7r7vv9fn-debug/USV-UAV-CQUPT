param([switch]$Stop)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $projectRoot '.local-tools\environment.ps1')
$python = Join-Path $tools 'python\python.exe'
$entry = Join-Path $projectRoot 'vehicle-gateway\radio_mavlink_client.py'
$pidFile = Join-Path $projectRoot '.local-tools\ground-station-radio.pid'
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
if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'vehicle-gateway\radio-deps\serial\__init__.py'))) { throw 'Local pyserial dependency is missing.' }
$process = Start-Process $python -ArgumentList ('"' + $entry + '"') -WorkingDirectory (Split-Path $entry) -WindowStyle Hidden -RedirectStandardOutput (Join-Path $projectRoot '.logs\ground-station-radio.out.log') -RedirectStandardError (Join-Path $projectRoot '.logs\ground-station-radio.err.log') -PassThru
$process.Id | Set-Content -LiteralPath $pidFile
Write-Output "USV radio ground link started (PID $($process.Id))."
