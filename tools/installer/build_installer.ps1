param(
  [string]$AppVersion = '1.0.0',
  [string]$WebView2Version = '1.0.2792.45'
)

$ErrorActionPreference = 'Stop'
$InstallerDir = $PSScriptRoot
$RootDir = Split-Path (Split-Path $InstallerDir -Parent) -Parent
$DistDir = Join-Path $RootDir 'dist\installer'
$CSharpCompiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'

if (-not (Test-Path $CSharpCompiler)) {
  throw "C# compiler not found at $CSharpCompiler (.NET Framework 4.x required)"
}

function Find-WebView2Files {
  param([string]$BaseDir)
  if (-not (Test-Path $BaseDir)) { return $null }
  $core = Get-ChildItem -Path $BaseDir -Filter 'Microsoft.Web.WebView2.Core.dll' -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match 'lib\\net4\d+\\' } | Select-Object -First 1
  $winforms = Get-ChildItem -Path $BaseDir -Filter 'Microsoft.Web.WebView2.WinForms.dll' -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match 'lib\\net4\d+\\' } | Select-Object -First 1
  $loader = Get-ChildItem -Path $BaseDir -Filter 'WebView2Loader.dll' -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '(win-x64|native\\x64)' } | Select-Object -First 1
  if ($core -and $winforms -and $loader) {
    return @{ Core = $core.FullName; WinForms = $winforms.FullName; Loader = $loader.FullName }
  }
  return $null
}

# Locate or download Microsoft.Web.WebView2 NuGet package
$PkgCacheDir = Join-Path $InstallerDir '.webview2_pkg'
$CandidatePkgDirs = @(
  (Join-Path $RootDir 'apps\bodock_class\build\windows\x64\packages\Microsoft.Web.WebView2'),
  (Join-Path $env:USERPROFILE ".nuget\packages\microsoft.web.webview2\$WebView2Version"),
  $PkgCacheDir
)

$Files = $null
foreach ($cand in $CandidatePkgDirs) {
  $Files = Find-WebView2Files -BaseDir $cand
  if ($Files) { break }
}

if (-not $Files) {
  Write-Host "Downloading Microsoft.Web.WebView2 ($WebView2Version) from NuGet..." -ForegroundColor Yellow
  if (Test-Path $PkgCacheDir) { Remove-Item $PkgCacheDir -Recurse -Force }
  New-Item -ItemType Directory -Force -Path $PkgCacheDir | Out-Null
  $NupkgPath = Join-Path $PkgCacheDir "webview2.zip"
  $NugetUrl = "https://www.nuget.org/api/v2/package/Microsoft.Web.WebView2/$WebView2Version"
  Invoke-WebRequest -Uri $NugetUrl -OutFile $NupkgPath -UseBasicParsing
  Expand-Archive -Path $NupkgPath -DestinationPath $PkgCacheDir -Force
  Remove-Item $NupkgPath -Force
  $Files = Find-WebView2Files -BaseDir $PkgCacheDir
}

if (-not $Files) {
  throw "Could not locate Microsoft.Web.WebView2 net4x DLLs or x64 WebView2Loader.dll inside $PkgCacheDir"
}

$CoreDll = $Files.Core
$WinFormsDll = $Files.WinForms
$LoaderDll = $Files.Loader
$AppManifest = Join-Path $InstallerDir 'app.manifest'
$SourceCs = Join-Path $InstallerDir 'BoDockInstaller.cs'
$AppIcon = Join-Path $RootDir 'apps\bodock_class\windows\runner\resources\app_icon.ico'

Write-Host "Using WebView2 Core:     $CoreDll"
Write-Host "Using WebView2 WinForms: $WinFormsDll"
Write-Host "Using WebView2 Loader:   $LoaderDll"

foreach ($f in @($CoreDll, $WinFormsDll, $LoaderDll, $AppManifest, $SourceCs)) {
  if (-not (Test-Path $f)) {
    throw "Required file not found: $f"
  }
}

New-Item -ItemType Directory -Force -Path $DistDir | Out-Null

$OutExe = Join-Path $DistDir 'BoDock-Online-Installer.exe'

$CompilerArgs = @(
  '/nologo',
  '/optimize+',
  '/target:winexe',
  '/platform:x64',
  "/out:$OutExe",
  "/win32manifest:$AppManifest",
  '/r:System.dll',
  '/r:System.Core.dll',
  '/r:System.Drawing.dll',
  '/r:System.Windows.Forms.dll',
  '/r:System.IO.Compression.dll',
  '/r:System.IO.Compression.FileSystem.dll',
  "/r:$CoreDll",
  "/r:$WinFormsDll",
  "/resource:$CoreDll,Microsoft.Web.WebView2.Core.dll",
  "/resource:$WinFormsDll,Microsoft.Web.WebView2.WinForms.dll",
  "/resource:$LoaderDll,WebView2Loader.dll"
)

if (Test-Path $AppIcon) {
  $CompilerArgs += "/win32icon:$AppIcon"
}

$CompilerArgs += $SourceCs

Write-Host "=== Building Bo-dock Windows Online Installer (v$AppVersion) ===" -ForegroundColor Cyan
& $CSharpCompiler @CompilerArgs
if ($LASTEXITCODE -ne 0) {
  throw "Compilation failed for BoDockInstaller.cs"
}

# Create named convenience variants (filename selects default edition)
Copy-Item $OutExe (Join-Path $DistDir 'BoDock-Launcher-Setup.exe') -Force
Copy-Item $OutExe (Join-Path $DistDir 'BoDock-Tools-Setup.exe') -Force

Write-Host "=== Built successfully: $OutExe ===" -ForegroundColor Green
