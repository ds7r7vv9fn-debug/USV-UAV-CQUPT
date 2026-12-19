$ErrorActionPreference='Stop'
. "$PSScriptRoot\.local-tools\environment.ps1"

$service=Join-Path $repo 'asr-service'
$python=Join-Path $service '.venv\Scripts\python.exe'
$server=Join-Path $service 'asr_server.py'
$pidFile=Join-Path $repo '.local-tools\asr.pid'
$stdout=Join-Path $repo '.logs\asr.out.log'
$stderr=Join-Path $repo '.logs\asr.err.log'

if (!(Test-Path -LiteralPath $python -PathType Leaf)) { throw 'ASR virtual environment is missing.' }
if (!(Test-Path -LiteralPath $env:ASR_MODEL_PATH -PathType Container)) { throw 'ASR model directory is missing.' }

try {
  $ready=(Invoke-RestMethod 'http://127.0.0.1:18082/health/ready' -TimeoutSec 2).ready -eq $true
} catch { $ready=$false }
if ($ready) {
  Write-Output 'Local ASR is already ready at http://127.0.0.1:18082'
  return
}

$listener=Get-NetTCPConnection -LocalPort 18082 -State Listen -ErrorAction SilentlyContinue
if ($listener) { throw 'Port 18082 is occupied by a process that did not pass the ASR readiness check.' }

$process=Start-Process $python -ArgumentList ('"'+$server+'"') -WorkingDirectory $service -WindowStyle Hidden `
  -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
$process.Id | Set-Content -LiteralPath $pidFile

$deadline=(Get-Date).AddMinutes(3)
do {
  Start-Sleep -Seconds 2
  if ($process.HasExited) { throw "ASR exited with code $($process.ExitCode). See $stderr" }
  try { $ready=(Invoke-RestMethod 'http://127.0.0.1:18082/health/ready' -TimeoutSec 2).ready -eq $true }
  catch { $ready=$false }
} until ($ready -or (Get-Date) -gt $deadline)
if (!$ready) { throw "ASR did not become ready. See $stdout and $stderr" }
Write-Output "Local ASR ready. PID=$($process.Id)"
