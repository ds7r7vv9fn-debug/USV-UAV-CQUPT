param([switch]$NoBrowser)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\.local-tools\environment.ps1"
$source=Join-Path $repo 'ntrip-client\ntrip_client.py'
$bridgeSource=Join-Path $repo 'ntrip-client\semantic_rtcm_bridge.py'
$python=Join-Path $env:PYTHON_HOME 'python.exe'
try{$current=Invoke-RestMethod 'http://127.0.0.1:18085/api/status' -TimeoutSec 2}catch{$current=$null}
if(-not $current){
 $process=Start-Process $python -ArgumentList ('"'+$source+'"') -WorkingDirectory (Join-Path $repo 'ntrip-client') -WindowStyle Hidden -RedirectStandardOutput (Join-Path $repo '.logs\ntrip.out.log') -RedirectStandardError (Join-Path $repo '.logs\ntrip.err.log') -PassThru
 $process.Id|Set-Content (Join-Path $repo '.local-tools\ntrip.pid')
 $deadline=(Get-Date).AddSeconds(15)
 do{Start-Sleep -Milliseconds 500;try{$current=Invoke-RestMethod 'http://127.0.0.1:18085/api/status' -TimeoutSec 1}catch{$current=$null}}until($current -or (Get-Date)-gt $deadline)
 if(-not $current){throw 'NTRIP startup failed; see app\.logs\ntrip.err.log'}
}
try{$bridgeId=[int](Get-Content (Join-Path $repo '.local-tools\ntrip-bridge.pid') -ErrorAction Stop);$bridgeProcess=Get-Process -Id $bridgeId -ErrorAction Stop}catch{$bridgeProcess=$null}
if(-not $bridgeProcess){
 $bridgeProcess=Start-Process $python -ArgumentList ('"'+$bridgeSource+'"') -WorkingDirectory (Join-Path $repo 'ntrip-client') -WindowStyle Hidden -RedirectStandardOutput (Join-Path $repo '.logs\ntrip-bridge.out.log') -RedirectStandardError (Join-Path $repo '.logs\ntrip-bridge.err.log') -PassThru
 $bridgeProcess.Id|Set-Content (Join-Path $repo '.local-tools\ntrip-bridge.pid')
}
if(-not $NoBrowser){Start-Process 'http://127.0.0.1:18085/'}
