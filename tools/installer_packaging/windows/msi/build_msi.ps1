<#
.SYNOPSIS
  Bo-dock / Codock Studio per-user MSI builder (WiX Toolset v3.14).

.DESCRIPTION
  Takes a release ZIP (bodock-launcher-windows.zip or Codock.Studio-<ver>-win.zip),
  stages it, harvests the file tree with heat.exe, and links a per-user MSI
  (InstallScope=perUser -> %LOCALAPPDATA%\Programs\<App>, no admin/UAC).

.EXAMPLE
  .\build_msi.ps1 -App bodock -Version 0.9.8 -SourceZip ..\..\bodock-launcher-windows.zip
  .\build_msi.ps1 -App codock -Version 0.9.8 -SourceZip ..\..\Codock.Studio-0.9.8-win.zip `
                   -IconPath ..\..\codock.ico -OutDir ..\..\release

.NOTES
  Requires WiX Toolset v3.14 (candle.exe / light.exe / heat.exe).
  Install: choco install wixtoolset   (or unzip wix314-binaries.zip and pass -WixBin)
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][ValidateSet('bodock', 'codock')][string]$App,
  [Parameter(Mandatory = $true)][string]$Version,
  [Parameter(Mandatory = $true)][string]$SourceZip,
  [string]$OutDir = (Join-Path (Get-Location) 'release'),
  [string]$IconPath = '',
  [string]$WixBin = '',
  [switch]$KeepStage
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

function Find-WixTool([string]$name) {
  if ($WixBin) {
    $p = Join-Path $WixBin ($name + '.exe')
    if (Test-Path -LiteralPath $p) { return $p }
  }
  $cmd = Get-Command ($name + '.exe') -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  foreach ($c in @(
      "${env:ProgramFiles(x86)}\WiX Toolset v3.14\bin",
      "${env:ProgramFiles(x86)}\WiX Toolset v3.11\bin",
      "$env:ProgramFiles\WiX Toolset v3.14\bin")) {
    $p = Join-Path $c ($name + '.exe')
    if (Test-Path -LiteralPath $p) { return $p }
  }
  throw "WiX tool not found: $name.exe — install WiX Toolset v3.14 or pass -WixBin <bin dir>."
}

# 0.9.8 / v0.9.8-beta -> 0.9.8.0  (MSI needs 4 numeric fields)
$numeric = ($Version.TrimStart('v', 'V') -split '[^0-9.]')[0]
$seg = @($numeric.Split('.') | Where-Object { $_ -ne '' })
while ($seg.Count -lt 4) { $seg += '0' }
$ProductVersion = ($seg[0..3] -join '.')

if ($App -eq 'bodock') {
  $wxsName = 'Bo-dock.wxs'
  $msiName = "Bo-dock-$ProductVersion-x64.msi"
  $expectedExe = 'launcher3_app.exe'
  $defaultIcon = Join-Path $scriptDir '..\..\..\apps\bodock_class\windows\runner\resources\app_icon.ico'
} else {
  $wxsName = 'Codock.wxs'
  $msiName = "CodockStudio-$ProductVersion-x64.msi"
  $expectedExe = 'Codock Studio.exe'
  $defaultIcon = Join-Path $scriptDir 'codock.ico'
}

if (-not $IconPath) { $IconPath = $defaultIcon }
if (-not (Test-Path -LiteralPath $IconPath)) {
  Write-Warning "Icon not found: $IconPath — pass -IconPath <file.ico>."
  throw "Missing icon file for AppIcon.ico: $IconPath"
}
if (-not (Test-Path -LiteralPath $SourceZip)) { throw "SourceZip not found: $SourceZip" }

New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$work = Join-Path $OutDir ("_msi_work_$App")
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
$stage = Join-Path $work 'stage'
$objDir = Join-Path $work 'obj'
New-Item -ItemType Directory -Path $stage -Force | Out-Null
New-Item -ItemType Directory -Path $objDir -Force | Out-Null

Write-Host "[1/4] Expand-Archive $SourceZip -> $stage"
Expand-Archive -LiteralPath $SourceZip -DestinationPath $stage -Force

if (-not (Test-Path -LiteralPath (Join-Path $stage $expectedExe))) {
  throw "Expected executable '$expectedExe' not found at the root of the staged ZIP. Check the source zip layout."
}

$heat    = Find-WixTool 'heat'
$candle  = Find-WixTool 'candle'
$light   = Find-WixTool 'light'

$harvest = Join-Path $objDir 'Harvest.wxs'
Write-Host "[2/4] heat harvest -> $harvest"
& $heat dir $stage -gg -g1 -srd -sfrag -sreg -dr INSTALLDIR -cg AppFiles `
  -var var.SourceDir -arch x64 -out $harvest
if ($LASTEXITCODE -ne 0) { throw "heat failed ($LASTEXITCODE)" }

$productWxs = Join-Path $scriptDir $wxsName
$productWixObj = Join-Path $objDir 'Product.wixobj'
$harvestWixObj = Join-Path $objDir 'Harvest.wixobj'

Write-Host "[3/4] candle (ProductVersion=$ProductVersion)"
& $candle -arch x64 "-dSourceDir=$stage" "-dProductVersion=$ProductVersion" "-dIconPath=$IconPath" `
  -out $productWixObj $productWxs
if ($LASTEXITCODE -ne 0) { throw "candle (Product.wxs) failed ($LASTEXITCODE)" }

& $candle -arch x64 "-dSourceDir=$stage" -out $harvestWixObj $harvest
if ($LASTEXITCODE -ne 0) { throw "candle (Harvest.wxs) failed ($LASTEXITCODE)" }

$msiPath = Join-Path $OutDir $msiName
Write-Host "[4/4] light -> $msiPath"
& $light -out $msiPath $productWixObj $harvestWixObj
if ($LASTEXITCODE -ne 0) { throw "light failed ($LASTEXITCODE)" }

$hash = (Get-FileHash -LiteralPath $msiPath -Algorithm SHA256).Hash.ToLower()
$size = (Get-Item -LiteralPath $msiPath).Length
Write-Host ""
Write-Host "MSI  : $msiPath"
Write-Host "Size : $size bytes"
Write-Host "SHA256: $hash"
Write-Host ""
Write-Host "Install (no admin):  msiexec /i `"$msiPath`" /qn /l*v msi.log"
Write-Host "Uninstall        :  msiexec /x `"$msiPath`" /qn"

if (-not $KeepStage) { Remove-Item -LiteralPath $work -Recurse -Force }
