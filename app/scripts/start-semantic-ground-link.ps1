param([switch]$Stop)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $projectRoot '.local-tools\environment.ps1')
$python = Join-Path $tools 'python\python.exe'
$entry = Join-Path $projectRoot 'vehicle-gateway\semantic_mavlink_client.py'
$pidFile = Join-Path $projectRoot '.local-tools\ground-station-semantic.pid'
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
$arguments = @(('"' + $entry + '"'))
$selection = Join-Path $projectRoot '.local-tools\semantic-read-only-device.txt'
if (Test-Path -LiteralPath $selection) {
    $code = (Get-Content -LiteralPath $selection -Raw).Trim()
    $config = Get-Content -LiteralPath (Join-Path $projectRoot 'vehicle-gateway\config.local.json') -Raw | ConvertFrom-Json
    $device = @($config.devices | Where-Object { $_.deviceCode -eq $code -and $_.type -eq 'USV' -and $_.peerHost -eq '127.0.0.1' })
    if ($device.Count -ne 1) { throw 'Read-only semantic device must be one configured local USV.' }
    $arguments += @('--read-only-peer-port', [string]$device[0].peerPort, '--read-only-target-port', [string]$config.udpPort)
}
$process = Start-Process $python -ArgumentList $arguments -WorkingDirectory (Split-Path $entry) -WindowStyle Hidden -RedirectStandardOutput (Join-Path $projectRoot '.logs\ground-station-semantic-live.out.log') -RedirectStandardError (Join-Path $projectRoot '.logs\ground-station-semantic-live.err.log') -PassThru
$process.Id | Set-Content -LiteralPath $pidFile
Write-Output "Receive-only semantic ground link started (PID $($process.Id))."
