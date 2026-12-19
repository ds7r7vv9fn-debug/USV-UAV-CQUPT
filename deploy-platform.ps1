$ErrorActionPreference = 'Stop'
$bundle = $PSScriptRoot
$repo = Join-Path $bundle 'app'
$runtime = Join-Path $bundle 'runtime'
if ($bundle -ine 'J:\UAV_USV_Platform') { throw 'Extract this package to J:\ first.' }
if (!(Test-Path -LiteralPath 'J:\SAN60电子探测仪\cpp_collector\ei2d_worker.exe') -or !(Test-Path -LiteralPath 'J:\SAN60电子探测仪\ei2d.dll')) { throw '请把压缩包中的两个目录都解压至 J 盘根目录。' }
if (Test-Path -LiteralPath (Join-Path $runtime 'mysql-data\mysql')) { throw '该目录已有数据库。请使用启动平台.cmd，勿覆盖原有平台。' }
$private = Join-Path $repo '.local-tools'
$logs = Join-Path $repo '.logs'
$temporary = Join-Path $runtime 'tmp'
$data = Join-Path $runtime 'mysql-data'
New-Item -ItemType Directory -Force -Path $private,$logs,$temporary,$data | Out-Null
$env:TEMP = $temporary
$env:TMP = $temporary
if (-not [Environment]::Is64BitOperatingSystem) { throw 'Windows x64 is required.' }
if (-not (Test-Path (Join-Path $env:SystemRoot 'System32\vcruntime140.dll'))) {
    Write-Warning 'VC++ runtime installation writes system components to the system drive.'
    if ((Read-Host 'Type YES to install it, or press Enter to cancel') -cne 'YES') { throw 'System runtime installation cancelled.' }
    $installer = Join-Path $runtime 'vc-redist-layout\VC_redist.x64.exe'
    $install = Start-Process $installer -ArgumentList '/install','/quiet','/norestart' -Verb RunAs -Wait -PassThru
    if ($install.ExitCode -notin @(0,1638,3010)) { throw 'VC++ runtime installation failed.' }
}
function New-RandomBytes([int]$Count) {
    $bytes = New-Object byte[] $Count
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return ,$bytes
}
function New-HexSecret { return ([BitConverter]::ToString((New-RandomBytes 32))).Replace('-','').ToLowerInvariant() }
$secretFile = Join-Path $private 'local-secrets.json'
if (Test-Path -LiteralPath $secretFile) { $secrets = Get-Content -LiteralPath $secretFile -Raw | ConvertFrom-Json }
else { $secrets = [pscustomobject]@{AdminPassword=(New-HexSecret).Substring(0,24)} }
foreach ($name in @('MysqlPassword','MysqlRootPassword','IntegrationToken','GimbalAdapterToken','MotorControlToken','VoiceAsrToken','GroundStationToken')) {
    if (-not $secrets.PSObject.Properties[$name]) { $secrets | Add-Member -NotePropertyName $name -NotePropertyValue (New-HexSecret) }
}
if (-not $secrets.PSObject.Properties['VoiceResultEncryptionKey']) {
    $secrets | Add-Member -NotePropertyName 'VoiceResultEncryptionKey' -NotePropertyValue ([Convert]::ToBase64String((New-RandomBytes 32)))
}
[IO.File]::WriteAllText($secretFile,($secrets|ConvertTo-Json),[Text.UTF8Encoding]::new($false))
$mysqlRoot = (Get-ChildItem (Join-Path $runtime 'mysql') -Directory | Select-Object -First 1).FullName
$mysqlBin = Join-Path $mysqlRoot 'bin'
$ini = Join-Path $runtime 'mysql.ini'
$mysqlBase = $mysqlRoot.Replace('\','/')
$mysqlData = $data.Replace('\','/')
@"
[mysqld]
basedir=$mysqlBase
datadir=$mysqlData
port=3307
bind-address=127.0.0.1
mysqlx=OFF
character-set-server=utf8mb4
[client]
port=3307
"@ | Set-Content -LiteralPath $ini -Encoding ASCII
$pythonRoot = Join-Path $runtime 'python'
foreach ($venv in @((Join-Path $repo 'asr-service\.venv'),(Join-Path $repo 'algorithm-service\.venv'),(Join-Path $bundle 'extras\green-boat\.venv-web'))) {
    $cfg = Join-Path $venv 'pyvenv.cfg'
    if (Test-Path -LiteralPath $cfg) {
        $text = "home = $pythonRoot`ninclude-system-site-packages = false`nversion = 3.12.14`nexecutable = $pythonRoot\python.exe`n"
        [IO.File]::WriteAllText($cfg,$text,[Text.UTF8Encoding]::new($false))
    }
}
if (-not (Test-Path -LiteralPath (Join-Path $data 'mysql'))) {
    $probe = [Net.Sockets.TcpClient]::new()
    try { $probe.Connect('127.0.0.1',3307); $occupied=$true } catch { $occupied=$false } finally { $probe.Dispose() }
    if ($occupied) { throw 'Port 3307 is occupied. Stop the existing platform before initialization.' }
    & (Join-Path $mysqlBin 'mysqld.exe') ('--defaults-file='+$ini) --initialize-insecure
    if ($LASTEXITCODE -ne 0) { throw 'Database initialization failed.' }
    $mysql = Start-Process (Join-Path $mysqlBin 'mysqld.exe') -ArgumentList ('--defaults-file="'+$ini+'"'),'--console' -WorkingDirectory $data -WindowStyle Hidden -PassThru -RedirectStandardOutput "$logs\mysql-setup.out.log" -RedirectStandardError "$logs\mysql-setup.err.log"
    $deadline=(Get-Date).AddSeconds(45)
    do {
        Start-Sleep -Milliseconds 500
        $probe=[Net.Sockets.TcpClient]::new()
        try { $probe.Connect('127.0.0.1',3307);$ready=$true } catch {$ready=$false} finally {$probe.Dispose()}
    } until ($ready -or $mysql.HasExited -or (Get-Date)-gt$deadline)
    if (-not $ready) { throw 'Database did not become ready. See app\.logs.' }
    $sql=@"
ALTER USER 'root'@'localhost' IDENTIFIED BY '$($secrets.MysqlRootPassword)';
CREATE DATABASE IF NOT EXISTS uav_usv_platform CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'uavusv'@'localhost' IDENTIFIED BY '$($secrets.MysqlPassword)';
CREATE USER IF NOT EXISTS 'uavusv'@'127.0.0.1' IDENTIFIED BY '$($secrets.MysqlPassword)';
GRANT ALL PRIVILEGES ON uav_usv_platform.* TO 'uavusv'@'localhost';
GRANT ALL PRIVILEGES ON uav_usv_platform.* TO 'uavusv'@'127.0.0.1';
FLUSH PRIVILEGES;
"@
    $sqlFile=Join-Path $temporary ('initialize-'+[guid]::NewGuid().ToString('N')+'.sql')
    try {
        [IO.File]::WriteAllText($sqlFile,$sql,[Text.UTF8Encoding]::new($false))
        Get-Content -LiteralPath $sqlFile | & (Join-Path $mysqlBin 'mysql.exe') --host=127.0.0.1 --port=3307 --user=root
        if ($LASTEXITCODE -ne 0) { throw 'Database user setup failed.' }
        $env:MYSQL_PWD=$secrets.MysqlRootPassword
        & (Join-Path $mysqlBin 'mysqladmin.exe') --host=127.0.0.1 --port=3307 --user=root shutdown
        if ($LASTEXITCODE -ne 0) { throw 'Database setup shutdown failed.' }
    } finally {
        Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $sqlFile -Force -ErrorAction SilentlyContinue
    }
}
"Website: http://127.0.0.1:5174/`nUsername: admin`nPassword: $($secrets.AdminPassword)`n" | Set-Content (Join-Path $bundle '首次部署信息.txt') -Encoding UTF8
Write-Host '请使用首次部署信息.txt 中的随机密码。'
& (Join-Path $bundle 'start-platform.ps1')
