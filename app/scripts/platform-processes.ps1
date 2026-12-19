# Process identity checks shared by shutdown and its verification.
function Test-PlatformArgument([string]$Line, [string]$Argument) {
    return [regex]::IsMatch($Line, '(?i)(?:^|\s)"?' + [regex]::Escape($Argument) + '"?(?=\s|$)')
}

function Get-PlatformProcessKind($Item, [string]$ProjectRoot) {
    $bundleRoot = Split-Path -Parent $ProjectRoot
    $runtimeRoot = Join-Path $bundleRoot 'runtime'
    $executable = $Item.ExecutablePath
    $line = [string]$Item.CommandLine
    if (-not $executable) { return $null }

    if ($Item.Name -match '^(powershell|pwsh)\.exe$' -and $line -match '(?i)(?:^|\s)-File\s') {
        foreach ($script in @(
            (Join-Path $ProjectRoot 'start-platform.ps1'),
            (Join-Path $bundleRoot 'start-platform.ps1'),
            (Join-Path $ProjectRoot '启动平台.ps1'),
            (Join-Path $bundleRoot '启动平台.ps1'),
            (Join-Path $ProjectRoot 'scripts\start-platform-devices.ps1')
        )) {
            if (Test-PlatformArgument $line $script) { return 'startup' }
        }
    }
    if ($executable -eq (Join-Path $runtimeRoot 'node\node.exe') -and
        (Test-PlatformArgument $line (Join-Path $ProjectRoot 'frontend\node_modules\vite\bin\vite.js'))) { return 'frontend' }
    if ($Item.Name -eq 'java.exe' -and $executable.StartsWith((Join-Path $runtimeRoot 'java\'), [StringComparison]::OrdinalIgnoreCase) -and
        (Test-PlatformArgument $line (Join-Path $ProjectRoot 'backend\target\platform-backend-0.1.0-SNAPSHOT.jar'))) { return 'backend' }

    if ($Item.Name -match '^python(w)?\.exe$' -and $executable.StartsWith($bundleRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        foreach ($script in @(
            (Join-Path $ProjectRoot 'vehicle-gateway\run_local.py'),
            (Join-Path $ProjectRoot 'hyperqgc-mirror\server.py'),
            (Join-Path $ProjectRoot 'vehicle-gateway\gateway.py'),
            (Join-Path $ProjectRoot 'vehicle-gateway\semantic_mavlink_client.py'),
            (Join-Path $ProjectRoot 'vehicle-gateway\radio_mavlink_client.py'),
            (Join-Path $ProjectRoot 'vehicle-gateway\uav_radio_telemetry.py'),
            (Join-Path $ProjectRoot 'vehicle-gateway\uav_wifi_telemetry.py'),
            (Join-Path $ProjectRoot 'vehicle-gateway\uav_san60_ground.py'),
            (Join-Path $ProjectRoot 'vehicle-gateway\dual_rtcm_bridge.py'),
            (Join-Path $ProjectRoot 'ntrip-client\ntrip_client.py'),
            (Join-Path $ProjectRoot 'ntrip-client\semantic_rtcm_bridge.py'),
            (Join-Path $ProjectRoot 'asr-service\asr_server.py'),
            (Join-Path $bundleRoot 'extras\green-boat\web_adapter\server.py')
        )) {
            if (Test-PlatformArgument $line $script) { return 'adapter' }
        }
    }
    if ($executable -eq (Join-Path $bundleRoot 'extras\san60-live\san60_live_bridge.exe') -or
        $executable -eq 'J:\SAN60电子探测仪\cpp_collector\san60_live_bridge.exe') { return 'san60' }
    if ($executable -eq (Join-Path $runtimeRoot 'mysql\mysql-8.4.13-winx64\bin\mysqld.exe') -and
        (Test-PlatformArgument ($line.Replace('"', '')) ('--defaults-file=' + (Join-Path $runtimeRoot 'mysql.ini')))) { return 'database' }
    return $null
}
