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

# 0. Resolve paths relative to PowerShell's $PWD (not [Environment]::CurrentDirectory).
#    In Windows PowerShell 5.1, [System.IO.Path]::GetFullPath() ignores Set-Location/$PWD,
#    which allowed relative -OutputDir values like ".\od1" to bypass overlap guards and
#    delete original .BDM inputs when -Force was specified (BDK-R7-03).
function Resolve-NormalizedPath {
  param(
    [Parameter(Mandatory = $true)][string]$PathValue
  )
  $providerPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PathValue)
  return [System.IO.Path]::GetFullPath($providerPath)
}

$resolvedBdmPath = Resolve-NormalizedPath -PathValue $BdmPath
$resolvedOutputDir = Resolve-NormalizedPath -PathValue $OutputDir
$resolvedStandaloneZip = if ([string]::IsNullOrWhiteSpace($StandaloneZip)) { "" } else { Resolve-NormalizedPath -PathValue $StandaloneZip }
$resolvedStandaloneDir = if ([string]::IsNullOrWhiteSpace($StandaloneDir)) { "" } else { Resolve-NormalizedPath -PathValue $StandaloneDir }
$resolvedOutputZip = if ([string]::IsNullOrWhiteSpace($OutputZip)) { "" } else { Resolve-NormalizedPath -PathValue $OutputZip }

# 1. Validate .BDM input
if (-not (Test-Path -LiteralPath $resolvedBdmPath -PathType Leaf)) {
  throw "BDM file not found: $BdmPath"
}
$bdmItem = Get-Item -LiteralPath $resolvedBdmPath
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
$hasZip = -not [string]::IsNullOrWhiteSpace($resolvedStandaloneZip)
$hasDir = -not [string]::IsNullOrWhiteSpace($resolvedStandaloneDir)
if ($hasZip -eq $hasDir) {
  throw "Specify exactly one of -StandaloneZip or -StandaloneDir."
}

# 3. Guard against overlapping input/output paths before creating/removing OutputDir
function Test-PathInsideDirectory {
  param(
    [Parameter(Mandatory = $true)][string]$CandidatePath,
    [Parameter(Mandatory = $true)][string]$DirectoryPath
  )
  $fullCandidate = (Resolve-NormalizedPath -PathValue $CandidatePath).TrimEnd('\', '/')
  $fullDir = (Resolve-NormalizedPath -PathValue $DirectoryPath).TrimEnd('\', '/')
  if ($fullCandidate.Equals($fullDir, [System.StringComparison]::OrdinalIgnoreCase)) {
    return $true
  }
  $prefix = $fullDir + [System.IO.Path]::DirectorySeparatorChar
  return $fullCandidate.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

if (Test-PathInsideDirectory -CandidatePath $bdmItem.FullName -DirectoryPath $resolvedOutputDir) {
  throw "BdmPath must not be located inside OutputDir: $BdmPath"
}
if ($hasZip -and (Test-PathInsideDirectory -CandidatePath $resolvedStandaloneZip -DirectoryPath $resolvedOutputDir)) {
  throw "StandaloneZip must not be located inside OutputDir: $StandaloneZip"
}
if ($hasDir -and (Test-PathInsideDirectory -CandidatePath $resolvedStandaloneDir -DirectoryPath $resolvedOutputDir)) {
  throw "StandaloneDir must not be located inside OutputDir: $StandaloneDir"
}
if ($hasDir -and (Test-PathInsideDirectory -CandidatePath $resolvedOutputDir -DirectoryPath $resolvedStandaloneDir)) {
  throw "OutputDir must not be located inside StandaloneDir: $OutputDir"
}
if (-not [string]::IsNullOrWhiteSpace($resolvedOutputZip)) {
  if (Test-PathInsideDirectory -CandidatePath $resolvedOutputZip -DirectoryPath $resolvedOutputDir) {
    throw "OutputZip must not be located inside OutputDir: $OutputZip"
  }
  if ($resolvedOutputZip.Equals($bdmItem.FullName, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "OutputZip must not overwrite BdmPath: $OutputZip"
  }
  if ($hasZip -and $resolvedOutputZip.Equals($resolvedStandaloneZip, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "OutputZip must not overwrite StandaloneZip: $OutputZip"
  }
  if ($hasDir -and (Test-PathInsideDirectory -CandidatePath $resolvedOutputZip -DirectoryPath $resolvedStandaloneDir)) {
    throw "OutputZip must not be located inside StandaloneDir: $OutputZip"
  }
}
if ([System.IO.Path]::GetPathRoot($resolvedOutputDir) -eq $resolvedOutputDir) {
  throw "OutputDir must not be a filesystem root: $OutputDir"
}

# 4. Prepare output directory
if (Test-Path -LiteralPath $resolvedOutputDir) {
  if (-not $Force) {
    throw "OutputDir already exists: $OutputDir (pass -Force to overwrite)"
  }
  Remove-Item -LiteralPath $resolvedOutputDir -Recurse -Force
}
New-Item -ItemType Directory -Path $resolvedOutputDir -Force | Out-Null

# 5. Copy or extract runner files
if ($hasZip) {
  if (-not (Test-Path -LiteralPath $resolvedStandaloneZip -PathType Leaf)) {
    throw "StandaloneZip not found: $StandaloneZip"
  }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $fullDest = $resolvedOutputDir.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
  $maxZipEntries = 4096
  $maxUncompressedBytes = 524288000L
  $totalUncompressedBytes = 0L
  $zip = [System.IO.Compression.ZipFile]::OpenRead($resolvedStandaloneZip)
  try {
    if ($zip.Entries.Count -gt $maxZipEntries) {
      throw "StandaloneZip exceeds maximum allowed entry count ($maxZipEntries)"
    }
    foreach ($entry in $zip.Entries) {
      if ((($entry.ExternalAttributes -shr 16) -band 0xF000) -eq 0xA000) {
        throw "Symlink entry rejected in StandaloneZip: $($entry.FullName)"
      }
      $totalUncompressedBytes += [int64]$entry.Length
      if ($totalUncompressedBytes -gt $maxUncompressedBytes) {
        throw "StandaloneZip exceeds maximum allowed uncompressed size ($maxUncompressedBytes bytes)"
      }
      $targetPath = [System.IO.Path]::GetFullPath((Join-Path $resolvedOutputDir $entry.FullName))
      if (-not $targetPath.StartsWith($fullDest, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Unsafe ZIP entry path: $($entry.FullName)"
      }
      if ([string]::IsNullOrEmpty($entry.Name)) {
        New-Item -ItemType Directory -Path $targetPath -Force | Out-Null
      } else {
        $parent = Split-Path -Parent $targetPath
        if (-not (Test-Path -LiteralPath $parent)) {
          New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        $inStream = $entry.Open()
        $outStream = [System.IO.File]::Open($targetPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try {
          $buf = New-Object byte[] 65536
          $entryActualBytes = [int64]0
          while (($read = $inStream.Read($buf, 0, $buf.Length)) -gt 0) {
            $entryActualBytes += $read
            if (($totalUncompressedBytes - [int64]$entry.Length + $entryActualBytes) -gt $maxUncompressedBytes) {
              throw "StandaloneZip actual decompressed size exceeds limit ($maxUncompressedBytes bytes)"
            }
            $outStream.Write($buf, 0, $read)
          }
          if ($entryActualBytes -gt [int64]$entry.Length) {
            $totalUncompressedBytes += ($entryActualBytes - [int64]$entry.Length)
          }
        } finally {
          $outStream.Dispose()
          $inStream.Dispose()
        }
      }
    }
  } finally {
    $zip.Dispose()
  }
} else {
  if (-not (Test-Path -LiteralPath $resolvedStandaloneDir -PathType Container)) {
    throw "StandaloneDir not found: $StandaloneDir"
  }
  Copy-Item -Path (Join-Path $resolvedStandaloneDir "*") -Destination $resolvedOutputDir -Recurse -Force
}

$exePath = Join-Path $resolvedOutputDir "bodock_standalone.exe"
if (-not (Test-Path -LiteralPath $exePath -PathType Leaf) -or (Get-Item -LiteralPath $exePath).Length -le 0) {
  throw "Missing or empty bodock_standalone.exe in runner payload: $exePath"
}

# 6. Copy .BDM next to bodock_standalone.exe and write standalone_bundle.json
$destBdmPath = Join-Path $resolvedOutputDir $bdmFileName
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
$manifestPath = Join-Path $resolvedOutputDir "standalone_bundle.json"
$bundleJson = $bundleMeta | ConvertTo-Json -Depth 4
$tmpManifestPath = $manifestPath + ".tmp." + ([Guid]::NewGuid().ToString("N"))
[System.IO.File]::WriteAllText($tmpManifestPath, $bundleJson, [System.Text.UTF8Encoding]::new($false))
Move-Item -LiteralPath $tmpManifestPath -Destination $manifestPath -Force

Write-Host "Packed standalone Windows app: $resolvedOutputDir"
Write-Host "  - Executable : $exePath"
Write-Host "  - BDM module : $destBdmPath ($($bdmItem.Length) bytes)"
Write-Host "  - Manifest   : $manifestPath"

# 7. Optional ZIP archive
if (-not [string]::IsNullOrWhiteSpace($resolvedOutputZip)) {
  $zipParent = Split-Path -Parent $resolvedOutputZip
  if (-not [string]::IsNullOrWhiteSpace($zipParent) -and -not (Test-Path -LiteralPath $zipParent)) {
    New-Item -ItemType Directory -Path $zipParent -Force | Out-Null
  }
  if (Test-Path -LiteralPath $resolvedOutputZip) {
    Remove-Item -LiteralPath $resolvedOutputZip -Force
  }
  Compress-Archive -Path (Join-Path $resolvedOutputDir "*") -DestinationPath $resolvedOutputZip -Force
  $zipItem = Get-Item -LiteralPath $resolvedOutputZip
  Write-Host ("  - Output ZIP : {0} ({1:N2} MB)" -f $zipItem.FullName, ($zipItem.Length / 1MB))
}
