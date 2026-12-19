param([switch]$NoBrowser)
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'app\start-platform.ps1') -NoBrowser:$NoBrowser
