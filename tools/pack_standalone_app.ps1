<#
.SYNOPSIS
  Bundles a single .BDM module with Bo-dock Standalone Windows Runner into a
  self-contained, double-clickable Windows app folder (and optional ZIP).

.EXAMPLE
  pwsh tools/pack_standalone_app.ps1 `
    -BdmPath .\my-tool.web.BDM `
    -StandaloneZip .\bodock-standalone-windows.zip `
    -OutputDir .\dist\my-tool-standalone `
    -Title "My Tool"

.EXAMPLE
  pwsh tools/pack_standalone_app.ps1 `
    -BdmPath .\my-tool.flutter.BDM `
    -StandaloneDir .\apps\bodock_standalone\build\windows\x64\runner\Release `
    -OutputDir .\dist\my-tool-standalone `
    -OutputZip .\dist\my-tool-standalone-windows.zip
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$BdmPath,

  [string]$StandaloneZip = "",
  [string]$StandaloneDir = "",

  [Parameter(Mandatory = $true)]
  [string]$OutputDir,

  [string]$OutputZip = "",
  [string]$Title = "",
  [string]$ModuleId = "",
  [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# 1. Validate .BDM input
if (-not (Test-Path -LiteralPath $BdmPath -PathType Leaf)) {
  throw "BDM file not found: $BdmPath"
}
$bdmItem = Get-Item -LiteralPath $BdmPath
if ($bdmItem.Length -le 0) {
  throw "BDM file is empty: $BdmPath"
}
$bdmFileName = $bdmItem.Name
if (-not $bdmFileName.ToLowerInvariant().EndsWith(".bdm")) {
  throw "Input file must end with .BDM: $bdmFileName"
}
if ($bdmFileName.Contains("/") -or $bdmFileName.Contains("\") -or $bdmFileName.Contains("..")) {
  throw "Unsafe BDM file name: $bdmFileName"
}

# 2. Validate standalone runner source
$hasZip = -not [string]::IsNullOrWhiteSpace($StandaloneZip)
$hasDir = -not [string]::IsNullOrWhiteSpace($StandaloneDir)
if ($hasZip -eq $hasDir) {
  throw "Specify exactly one of -StandaloneZip or -StandaloneDir."
}

# 3. Guard against overlapping input/output paths before creating/removing OutputDir
function Test-PathInsideDirectory {
  param(
    [Parameter(Mandatory = $true)][string]$CandidatePath,
    [Parameter(Mandatory = $true)][string]$DirectoryPath
  )
  $fullCandidate = [System.IO.Path]::GetFullPath($CandidatePath).TrimEnd('\', '/')
  $fullDir = [System.IO.Path]::GetFullPath($DirectoryPath).TrimEnd('\', '/')
  if ($fullCandidate.Equals($fullDir, [System.StringComparison]::OrdinalIgnoreCase)) {
    return $true
  }
  $prefix = $fullDir + [System.IO.Path]::DirectorySeparatorChar
  return $fullCandidate.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

if (Test-PathInsideDirectory -CandidatePath $bdmItem.FullName -DirectoryPath $OutputDir) {
  throw "BdmPath must not be located inside OutputDir: $BdmPath"
}
if ($hasZip -and (Test-PathInsideDirectory -CandidatePath $StandaloneZip -DirectoryPath $OutputDir)) {
  throw "StandaloneZip must not be located inside OutputDir: $StandaloneZip"
}
if ($hasDir -and (Test-PathInsideDirectory -CandidatePath $StandaloneDir -DirectoryPath $OutputDir)) {
  throw "StandaloneDir must not be located inside OutputDir: $StandaloneDir"
}
if (-not [string]::IsNullOrWhiteSpace($OutputZip) -and (Test-PathInsideDirectory -CandidatePath $OutputZip -DirectoryPath $OutputDir)) {
  throw "OutputZip must not be located inside OutputDir: $OutputZip"
}

# 4. Prepare output directory
if (Test-Path -LiteralPath $OutputDir) {
  if (-not $Force) {
    throw "OutputDir already exists: $OutputDir (pass -Force to overwrite)"
  }
  Remove-Item -LiteralPath $OutputDir -Recurse -Force
}
New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

# 4. Copy or extract runner files
if ($hasZip) {
  if (-not (Test-Path -LiteralPath $StandaloneZip -PathType Leaf)) {
    throw "StandaloneZip not found: $StandaloneZip"
  }
  Expand-Archive -LiteralPath $StandaloneZip -DestinationPath $OutputDir -Force
} else {
  if (-not (Test-Path -LiteralPath $StandaloneDir -PathType Container)) {
    throw "StandaloneDir not found: $StandaloneDir"
  }
  Copy-Item -Path (Join-Path $StandaloneDir "*") -Destination $OutputDir -Recurse -Force
}

$exePath = Join-Path $OutputDir "bodock_standalone.exe"
if (-not (Test-Path -LiteralPath $exePath -PathType Leaf) -or (Get-Item -LiteralPath $exePath).Length -le 0) {
  throw "Missing or empty bodock_standalone.exe in runner payload: $exePath"
}

# 5. Copy .BDM next to bodock_standalone.exe and write standalone_bundle.json
$destBdmPath = Join-Path $OutputDir $bdmFileName
Copy-Item -LiteralPath $bdmItem.FullName -Destination $destBdmPath -Force

$bundleMeta = [ordered]@{
  bdmFile = $bdmFileName
}
if (-not [string]::IsNullOrWhiteSpace($Title)) {
  $bundleMeta["title"] = $Title.Trim()
}
if (-not [string]::IsNullOrWhiteSpace($ModuleId)) {
  $bundleMeta["moduleId"] = $ModuleId.Trim()
}
$manifestPath = Join-Path $OutputDir "standalone_bundle.json"
$bundleJson = $bundleMeta | ConvertTo-Json -Depth 4
[System.IO.File]::WriteAllText($manifestPath, $bundleJson, [System.Text.UTF8Encoding]::new($false))

Write-Host "Packed standalone Windows app: $OutputDir"
Write-Host "  - Executable : $exePath"
Write-Host "  - BDM module : $destBdmPath ($($bdmItem.Length) bytes)"
Write-Host "  - Manifest   : $manifestPath"

# 6. Optional ZIP archive
if (-not [string]::IsNullOrWhiteSpace($OutputZip)) {
  $zipParent = Split-Path -Parent $OutputZip
  if (-not [string]::IsNullOrWhiteSpace($zipParent) -and -not (Test-Path -LiteralPath $zipParent)) {
    New-Item -ItemType Directory -Path $zipParent -Force | Out-Null
  }
  if (Test-Path -LiteralPath $OutputZip) {
    Remove-Item -LiteralPath $OutputZip -Force
  }
  Compress-Archive -Path (Join-Path $OutputDir "*") -DestinationPath $OutputZip -Force
  $zipItem = Get-Item -LiteralPath $OutputZip
  Write-Host ("  - Output ZIP : {0} ({1:N2} MB)" -f $zipItem.FullName, ($zipItem.Length / 1MB))
}
