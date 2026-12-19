param([switch]$Stop)
$ErrorActionPreference='Stop'
$projectRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $projectRoot '.local-tools\environment.ps1')
$entry=Join-Path $projectRoot 'vehicle-gateway\dual_rtcm_bridge.py'
$pidFile=Join-Path $projectRoot '.local-tools\dual-rtcm.pid'
if(Test-Path $pidFile){
 $processId=[int](Get-Content $pidFile)
 $process=Get-Process -Id $processId -ErrorAction SilentlyContinue
 if($process -and $process.Path -eq (Join-Path $tools 'python\python.exe')){
  if($Stop){Stop-Process -Id $processId -Force};return
 }
}
if($Stop){return}
$process=Start-Process (Join-Path $tools 'python\python.exe') -ArgumentList ('"'+$entry+'"') -WorkingDirectory (Split-Path $entry) -WindowStyle Hidden -RedirectStandardOutput (Join-Path $projectRoot '.logs\dual-rtcm.out.log') -RedirectStandardError (Join-Path $projectRoot '.logs\dual-rtcm.err.log') -PassThru
$process.Id | Set-Content $pidFile
