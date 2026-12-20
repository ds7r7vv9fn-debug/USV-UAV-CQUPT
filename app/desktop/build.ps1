[CmdletBinding()]
param(
    [string]$OutputPath = (Join-Path $PSScriptRoot 'UAV-USV.exe'),
    [string]$WorkDirectory = [IO.Path]::GetTempPath()
)

$ErrorActionPreference = 'Stop'
$frontend = (Resolve-Path (Join-Path $PSScriptRoot '../frontend')).Path
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
$workRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($WorkDirectory)
$work = Join-Path $workRoot ('uav-usv-' + [guid]::NewGuid().ToString('N'))
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (!(Test-Path -LiteralPath $compiler)) { $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if (!(Test-Path -LiteralPath $compiler)) { throw 'The .NET Framework C# compiler was not found.' }
if (Test-Path -LiteralPath $output) { throw 'Output already exists. Choose a fresh -OutputPath.' }
if (!(Test-Path -LiteralPath (Join-Path $frontend 'node_modules/vite'))) { throw 'Existing frontend dependencies required.' }
[void][IO.Directory]::CreateDirectory($work)
$dist = Join-Path $work 'web'
$icon = Join-Path $work 'app.ico'
$zip = Join-Path $work 'web.zip'
Write-Host "Build directory: $work"

# Use an empty Vite env directory and do not inherit developer API/tile overrides.
Push-Location $frontend
try {
    $build = @'
for (const key of Object.keys(process.env)) if (/^VITE_/i.test(key)) delete process.env[key];
process.env.NODE_ENV = 'production';
const { build } = await import('vite');
await build({ mode: 'portable', envDir: false, build: { outDir: process.argv[1], sourcemap: false } });
'@
    & node --input-type=module -e $build $dist
    if ($LASTEXITCODE) { throw 'Portable frontend build failed.' }
} finally { Pop-Location }

& (Join-Path $PSScriptRoot 'make-icon.ps1') -OutputPath $icon
[IO.File]::Copy($icon, (Join-Path $dist 'favicon.ico'))
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($file in Get-ChildItem -LiteralPath $dist -File -Recurse -Force) {
        $name = $file.FullName.Substring($dist.Length + 1).Replace('\', '/')
        if ($name -cnotmatch '^(index\.html|favicon\.(ico|svg)|icons\.svg|assets/[\w.-]+\.(js|css|png|svg|woff2?)|ground-station/(blue-marble-mercator\.jpg|gaode-local/(manifest\.json|\d+/\d+/\d+\.jpg))|unity-(overview-test|virtual-fleet)/(index\.html|Build/[\w.-]+\.(data|js|wasm)|TemplateData/[\w.-]+\.(css|png|ico)))$') {
            throw "Unrecognized asset, review before distributing: $name"
        }
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $name, [IO.Compression.CompressionLevel]::Optimal)
    }
} finally { $archive.Dispose() }

$exe = Join-Path $work 'UAV-USV.exe'
$arguments = @('/nologo','/codepage:65001','/optimize+','/platform:anycpu','/target:winexe',
    '/r:System.dll','/r:System.Core.dll','/r:System.Drawing.dll','/r:System.Windows.Forms.dll',
    '/r:System.IO.Compression.dll', "/win32icon:$icon", "/resource:$zip,web.zip", "/out:$exe",
    (Join-Path $PSScriptRoot 'Launcher.cs'), (Join-Path $PSScriptRoot 'StaticServer.cs'))
& $compiler @arguments
if ($LASTEXITCODE) { throw 'Windows launcher build failed.' }
[IO.File]::Copy($exe, $output)
Get-Item -LiteralPath $output | Select-Object FullName, Length
