<#
.SYNOPSIS
  Bo-dock / Codock Studio MSIX (.appx) packer + optional SignTool signing.

.DESCRIPTION
  1) Stages the release ZIP under pkg\<AppFolder>\
  2) Writes pkg\AppxManifest.xml from AppxManifest.<Bodock|Codock>.xml
     (version normalized to 4 parts, Publisher replaced with -Publisher)
  3) Generates tile assets (make_assets.py -> pkg\Assets\*.png)
  4) Packs with MakeAppx.exe  -> <Out>.msix  (or .appx)
  5) Optionally signs with signtool.exe /fd SHA256 /f <Pfx>

.EXAMPLE
  .\build_appx.ps1 -App bodock -Version 0.9.8 `
      -SourceZip ..\..\bodock-launcher-windows.zip `
      -IconPng ..\..\..\apps\bodock_class\web\icons\Icon-512.png `
      -Out ..\..\release\Bo-dock-0.9.8-x64.msix

.EXAMPLE
  # 서명 포함 (자체서명 인증서는 대상 PC의 신뢰된 사람 저장소에 인증서를 먼저 등록해야 함)
  .\build_appx.ps1 -App bodock -Version 0.9.8 -SourceZip … -IconPng … `
      -Out …\Bo-dock-0.9.8-x64.msix -Sign -Pfx cert.pfx -PfxPassword '…'

.NOTES
  Needs Windows SDK: MakeAppx.exe / SignTool.exe
  (usually C:\Program Files (x86)\Windows Kits\10\bin\<sdk version>\x64\)
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][ValidateSet('bodock', 'codock')][string]$App,
  [Parameter(Mandatory = $true)][string]$Version,
  [Parameter(Mandatory = $true)][string]$SourceZip,
  [Parameter(Mandatory = $true)][string]$IconPng,
  [Parameter(Mandatory = $true)][string]$Out,
  [string]$Publisher = 'CN=753210',
  [string]$MakeAppx = '',
  [string]$SignTool = '',
  [switch]$Sign,
  [string]$Pfx = '',
  [string]$PfxPassword = '',
  [switch]$KeepStage
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

function Find-SdkTool([string]$name) {
  if ($PSBoundParameters.ContainsKey('MakeAppx') -and $name -eq 'MakeAppx' -and $MakeAppx) { return $MakeAppx }
  if ($name -eq 'SignTool' -and $SignTool) { return $SignTool }
  $cmd = Get-Command ($name + '.exe') -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $roots = @(
    "${env:ProgramFiles(x86)}\Windows Kits\10\bin",
    "$env:ProgramFiles\Windows Kits\10\bin"
  ) | Where-Object { Test-Path -LiteralPath $_ }
  foreach ($r in $roots) {
    $cand = Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue |
      Sort-Object Name -Descending |
      ForEach-Object { Join-Path $_.FullName "x64\$name.exe" } |
      Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($cand) { return $cand }
  }
  throw "$name.exe not found — install the Windows 10/11 SDK or pass the path explicitly."
}

# 0.9.8 -> 0.9.8.0
$numeric = ($Version.TrimStart('v', 'V') -split '[^0-9.]')[0]
$seg = @($numeric.Split('.') | Where-Object { $_ -ne '' })
while ($seg.Count -lt 4) { $seg += '0' }
$pkgVersion = ($seg[0..3] -join '.')

if ($App -eq 'bodock') {
  $manifestTemplate = Join-Path $scriptDir 'AppxManifest.Bodock.xml'
  $appFolder = 'Bo-dock'
  $expectedExe = 'launcher3_app.exe'
} else {
  $manifestTemplate = Join-Path $scriptDir 'AppxManifest.Codock.xml'
  $appFolder = 'Codock Studio'
  $expectedExe = 'Codock Studio.exe'
}

if (-not (Test-Path -LiteralPath $SourceZip)) { throw "SourceZip not found: $SourceZip" }
if (-not (Test-Path -LiteralPath $IconPng)) { throw "IconPng not found: $IconPng" }
if (-not (Test-Path -LiteralPath $manifestTemplate)) { throw "Manifest template not found: $manifestTemplate" }

$outPath = [System.IO.Path]::GetFullPath($Out)
$outDir = Split-Path -Parent $outPath
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

$work = Join-Path $outDir ("_msix_work_$App")
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
$pkg = Join-Path $work 'pkg'
$stage = Join-Path $pkg $appFolder
New-Item -ItemType Directory -Path $stage -Force | Out-Null

Write-Host "[1/5] Expand-Archive $SourceZip -> $stage"
Expand-Archive -LiteralPath $SourceZip -DestinationPath $stage -Force
if (-not (Test-Path -LiteralPath (Join-Path $stage $expectedExe))) {
  throw "Expected executable '$expectedExe' not found at the root of the staged ZIP."
}

Write-Host "[2/5] AppxManifest.xml (Version=$pkgVersion, Publisher=$Publisher)"
$manifestXml = Get-Content -LiteralPath $manifestTemplate -Raw -Encoding UTF8
# <Identity ... /> 블록 안의 두 속성만 교체
$manifestXml = [regex]::Replace($manifestXml, '(?s)(<Identity\b[^>]*?Version=")[^"]*(")', '${1}' + $pkgVersion + '${2}')
$manifestXml = [regex]::Replace($manifestXml, '(?s)(<Identity\b[^>]*?Publisher=")[^"]*(")', '${1}' + $Publisher + '${2}')
Set-Content -LiteralPath (Join-Path $pkg 'AppxManifest.xml') -Value $manifestXml -Encoding UTF8

Write-Host "[3/5] Assets (make_assets.py)"
$assets = Join-Path $pkg 'Assets'
$py = Get-Command python -ErrorAction SilentlyContinue
if (-not $py) { $py = Get-Command python3 -ErrorAction SilentlyContinue }
if (-not $py) { throw "python not found (needed for make_assets.py / Pillow)." }
& $py.Source (Join-Path $scriptDir 'make_assets.py') $IconPng $assets
if ($LASTEXITCODE -ne 0) { throw "make_assets.py failed ($LASTEXITCODE)" }

Write-Host "[4/5] MakeAppx pack -> $outPath"
$makeAppxCandidates = @($MakeAppx, $env:MAKEAPPX_PATH) | Where-Object { $_ }
if ($makeAppxCandidates.Count -gt 0) {
  $make = $makeAppxCandidates[0]
} else {
  $make = Find-SdkTool 'MakeAppx'
}
if (Test-Path -LiteralPath $outPath) { Remove-Item -LiteralPath $outPath -Force }
& $make pack /d $pkg /p $outPath /o
if ($LASTEXITCODE -ne 0) { throw "MakeAppx failed ($LASTEXITCODE)" }

if ($Sign) {
  if (-not $Pfx) { throw "-Sign requires -Pfx <cert.pfx> (and -PfxPassword)." }
  if (-not (Test-Path -LiteralPath $Pfx)) { throw "Pfx not found: $Pfx" }
  Write-Host "[5/5] SignTool sign (SHA-256)"
  $st = if ($SignTool) { $SignTool } else { Find-SdkTool 'SignTool' }
  & $st sign /fd SHA256 /f $Pfx /p $PfxPassword /v $outPath
  if ($LASTEXITCODE -ne 0) { throw "SignTool failed ($LASTEXITCODE)" }
} else {
  Write-Host "[5/5] Skipping signing (-Sign not set). Unsigned MSIX cannot be installed on Windows."
}

$hash = (Get-FileHash -LiteralPath $outPath -Algorithm SHA256).Hash.ToLower()
$size = (Get-Item -LiteralPath $outPath).Length
Write-Host ""
Write-Host "MSIX  : $outPath"
Write-Host "Size  : $size bytes"
Write-Host "SHA256: $hash"
Write-Host "Install: Add-AppxPackage -Path `"$outPath`""
Write-Host "Remove : Get-AppxPackage 753210.$([string]::Concat($App.Substring(0,1).ToUpper(), $App.Substring(1))) | Remove-AppxPackage"

if (-not $KeepStage) { Remove-Item -LiteralPath $work -Recurse -Force }
