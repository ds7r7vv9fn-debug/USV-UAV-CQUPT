$ErrorActionPreference = 'Stop'
$projectRoot = $PSScriptRoot
$runtimeRoot = Join-Path (Split-Path -Parent $projectRoot) 'runtime'
. (Join-Path $projectRoot 'scripts\platform-processes.ps1')
$failures = [Collections.Generic.List[string]]::new()
$stoppedCount = 0
$env:TEMP = Join-Path $runtimeRoot 'tmp'
$env:TMP = $env:TEMP

function Stop-OwnedPlatformProcess($Item) {
    try {
        # Recheck identity immediately before stopping, rather than trusting an old PID file.
        $current = Get-CimInstance Win32_Process -Filter "ProcessId=$($Item.ProcessId)" -ErrorAction Stop
        if (-not $current) { return }
        $kind = Get-PlatformProcessKind $current $projectRoot
        if (-not $kind -or $kind -eq 'database' -or $current.CreationDate -ne $Item.CreationDate) { return }
        $process = [Diagnostics.Process]::GetProcessById([int]$current.ProcessId)
        $process.Kill()
        if (-not $process.WaitForExit(5000)) { throw 'Process did not exit in time' }
        $script:stoppedCount++
        Write-Output "Stopped $kind (PID $($current.ProcessId))."
    } catch [ArgumentException] {
        # The process already exited.
    } catch { $failures.Add("PID $($Item.ProcessId): $($_.Exception.Message)") }
}

try {
    Write-Output '[1/3] Stopping startup workers, web servers and device adapters...'
    $processes = @(Get-CimInstance Win32_Process)
    foreach ($item in $processes) {
        if ((Get-PlatformProcessKind $item $projectRoot) -eq 'startup') { Stop-OwnedPlatformProcess $item }
    }
    # Rescan after stopping workers so a child launched during cancellation is included.
    foreach ($item in @(Get-CimInstance Win32_Process)) {
        $kind = Get-PlatformProcessKind $item $projectRoot
        if ($kind -and $kind -ne 'database') { Stop-OwnedPlatformProcess $item }
    }

    Write-Output '[2/3] Shutting down the local database normally...'
    $databases = @(Get-CimInstance Win32_Process | Where-Object { (Get-PlatformProcessKind $_ $projectRoot) -eq 'database' })
    if ($databases.Count -gt 0) {
        $previousPassword = $env:MYSQL_PWD
        try {
            $secrets = Get-Content -LiteralPath "$projectRoot\.local-tools\local-secrets.json" -Raw | ConvertFrom-Json
            $env:MYSQL_PWD = $secrets.MysqlRootPassword
            $admin = Join-Path $runtimeRoot 'mysql\mysql-8.4.13-winx64\bin\mysqladmin.exe'
            $shutdown = Start-Process $admin -ArgumentList '--host=127.0.0.1', '--port=3307', '--user=root', '--connect-timeout=5', 'shutdown' `
                -WorkingDirectory $projectRoot -WindowStyle Hidden `
                -RedirectStandardOutput "$projectRoot\.logs\mysql-stop.out.log" -RedirectStandardError "$projectRoot\.logs\mysql-stop.err.log" -PassThru
            # Keep the native handle while waiting; Windows PowerShell can otherwise
            # return a null ExitCode for a process that exits quickly.
            $shutdownHandle = $shutdown.Handle
            if (-not $shutdown.WaitForExit(30000)) {
                $shutdown.Kill()
                throw 'Database shutdown timed out; the database was not force-killed.'
            }
            if ($null -ne $shutdown.ExitCode -and $shutdown.ExitCode -ne 0) { throw 'Database shutdown failed. See app\.logs\mysql-stop.err.log' }
            foreach ($database in $databases) {
                try { $databaseProcess = [Diagnostics.Process]::GetProcessById([int]$database.ProcessId) }
                catch [ArgumentException] { continue }
                if (-not $databaseProcess.WaitForExit(10000)) { throw 'Database is still exiting; no forced termination was used.' }
            }
        } catch { $failures.Add($_.Exception.Message) }
        finally { $env:MYSQL_PWD = $previousPassword }
    } else { Write-Output 'Database is already stopped.' }

    Write-Output '[3/3] Verifying shutdown...'
    $remaining = @(Get-CimInstance Win32_Process | Where-Object { Get-PlatformProcessKind $_ $projectRoot })
    foreach ($item in $remaining) { $failures.Add("Platform process remains: $($item.Name), PID $($item.ProcessId)") }
    if ($failures.Count -gt 0) { throw ($failures -join [Environment]::NewLine) }

    # Only remove known bookkeeping files after their recorded process is gone.
    foreach ($name in @('frontend','backend','asr','green-boat','ground-station','ground-station-semantic','ground-station-radio','dual-rtcm','hyperqgc-mirror','ntrip','ntrip-bridge','san60-live','startup-devices')) {
        $pidFile = Join-Path $projectRoot ".local-tools\$name.pid"
        if (-not (Test-Path -LiteralPath $pidFile)) { continue }
        try {
            $recordedId = 0
            $valid = [int]::TryParse(([IO.File]::ReadAllText($pidFile)).Trim(), [ref]$recordedId)
            $recordedProcess = if ($valid -and $recordedId -gt 0) { Get-CimInstance Win32_Process -Filter "ProcessId=$recordedId" } else { $null }
            if (-not $recordedProcess) { Remove-Item -LiteralPath $pidFile -Force }
            else { Write-Warning "Ignored stale $name PID: it now belongs to another process." }
        } catch { Write-Warning "Could not remove $name PID bookkeeping: $($_.Exception.Message)" }
    }
    Write-Output "Platform stopped. $stoppedCount application processes stopped."
} catch {
    Write-Host "STOP FAILED: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
