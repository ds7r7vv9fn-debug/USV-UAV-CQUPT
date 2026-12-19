$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\.local-tools\environment.ps1"
if ($env:GREEN_BOAT_ENABLED -ne 'true') { return }
$serviceRoot = $env:GREEN_BOAT_ROOT
$python = Join-Path $serviceRoot '.venv-web\Scripts\python.exe'
$server = Join-Path $serviceRoot 'web_adapter\server.py'
if (!(Test-Path -LiteralPath $python) -or !(Test-Path -LiteralPath $server)) {
    throw 'Green boat Python environment or adapter is missing.'
}
try { $health = Invoke-RestMethod 'http://127.0.0.1:18084/health/ready' -TimeoutSec 2 }
catch { $health = $null }
if ($health.ready -and $health.modelSha256 -eq 'f087d37907ba756561b02f423bd60d6178299eaf3f3737a2153cc5833bf57275') {
    Write-Output 'Green boat inference is ready (preview mode).'
    return
}
if (Get-NetTCPConnection -LocalPort 18084 -State Listen -ErrorAction SilentlyContinue) {
    throw 'Port 18084 is occupied by an unrecognized service.'
}
$process = Start-Process $python -ArgumentList ('"' + $server + '"') -WorkingDirectory $serviceRoot `
    -WindowStyle Hidden -RedirectStandardOutput "$repo\.logs\green-boat.out.log" `
    -RedirectStandardError "$repo\.logs\green-boat.err.log" -PassThru
$process.Id | Set-Content -LiteralPath "$repo\.local-tools\green-boat.pid"
$deadline = (Get-Date).AddSeconds(90)
do {
    Start-Sleep -Seconds 2
    if ($process.HasExited) { throw 'Green boat service exited. See .logs/green-boat.err.log.' }
    try { $health = Invoke-RestMethod 'http://127.0.0.1:18084/health/ready' -TimeoutSec 2 }
    catch { $health = $null }
} until ($health.ready -or (Get-Date) -ge $deadline)
if (!$health.ready) {
    Stop-Process -Id $process.Id -ErrorAction SilentlyContinue
    throw 'Green boat service did not become ready.'
}
Write-Output 'Green boat inference ready. Physical recognition control is disabled.'
