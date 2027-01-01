<#
.SYNOPSIS
  Idempotently downloads and extracts the pinned CEF Minimal Windows x64 SDK.

.DESCRIPTION
  Fetches the official Chromium Embedded Framework (CEF) Windows 64-bit Minimal
  distribution from cef-builds.spotifycdn.com (cefbuilds.com official CDN),
  verifies the SHA-1 checksum sidecar when available, and extracts it into
  OutDir (default: <repo>/third_party/cef/windows_x64).

  Safe to invoke repeatedly from CMake (-DBODOCK_CEF_AUTO_FETCH=ON) or GitHub
  Actions: skips download if the pinned version and required files already exist.
#>
[CmdletBinding()]
param(
  [string]$OutDir = "",
  [string]$CefVersion = "",
  [string]$ExpectedSha1 = "",
  [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Pinned CEF Minimal Windows x64 version (can be overridden via -CefVersion or $env:BODOCK_CEF_VERSION).
$DefaultCefVersion = "131.3.5+g573cec5+chromium-131.0.6778.205"

if ([string]::IsNullOrWhiteSpace($CefVersion)) {
  if (-not [string]::IsNullOrWhiteSpace($env:BODOCK_CEF_VERSION)) {
    $CefVersion = $env:BODOCK_CEF_VERSION.Trim()
  } else {
    $CefVersion = $DefaultCefVersion
  }
}

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if ([string]::IsNullOrWhiteSpace($OutDir)) {
  $OutDir = Join-Path $RepoRoot "third_party/cef/windows_x64"
}
$OutDir = [System.IO.Path]::GetFullPath($OutDir)

$MarkerFile = Join-Path $OutDir ".bodock_cef_version"
$RequiredPaths = @(
  "cmake/FindCEF.cmake",
  "Release/libcef.dll",
  "Release/libcef.lib",
  "Release/chrome_elf.dll",
  "Resources/icudtl.dat",
  "Resources/locales"
)

function Test-CefSdkReady {
  param([string]$RootDir, [string]$Version)
  foreach ($rel in $RequiredPaths) {
    if (-not (Test-Path -LiteralPath (Join-Path $RootDir $rel))) {
      return $false
    }
  }
  if (Test-Path -LiteralPath $MarkerFile) {
    $installed = (Get-Content -LiteralPath $MarkerFile -Raw).Trim()
    if ($installed -ne $Version) {
      return $false
    }
  }
  return $true
}

if (-not $Force -and (Test-CefSdkReady -RootDir $OutDir -Version $CefVersion)) {
  Write-Host "[fetch_cef_windows] CEF Minimal Windows x64 ($CefVersion) already present at '$OutDir'; skipping download."
  exit 0
}

# Enforce TLS 1.2 for PowerShell 5.1 / Windows Server compatibility.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$EncodedVersion = [Uri]::EscapeDataString($CefVersion)
$BaseName = "cef_binary_${CefVersion}_windows64_minimal"
$ArchiveName = "${BaseName}.tar.bz2"
$DownloadUrl = "https://cef-builds.spotifycdn.com/cef_binary_${EncodedVersion}_windows64_minimal.tar.bz2"
$Sha1Url = "${DownloadUrl}.sha1"

$TempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("bodock_cef_fetch_" + [Guid]::NewGuid().ToString("N"))
$ArchivePath = Join-Path $TempRoot $ArchiveName
$ExtractDir = Join-Path $TempRoot "extract"

try {
  New-Item -ItemType Directory -Force -Path $TempRoot | Out-Null
  New-Item -ItemType Directory -Force -Path $ExtractDir | Out-Null

  Write-Host "[fetch_cef_windows] Downloading CEF Minimal Windows x64 ($CefVersion)..."
  Write-Host "[fetch_cef_windows] URL: $DownloadUrl"

  $ProgressPreference = 'SilentlyContinue'
  $curlExe = Get-Command curl.exe -ErrorAction SilentlyContinue
  if ($curlExe) {
    & $curlExe.Source -fSL --retry 3 --retry-delay 5 --tlsv1.2 -o $ArchivePath $DownloadUrl
    if ($LASTEXITCODE -ne 0) {
      throw "curl.exe download failed with exit code $LASTEXITCODE."
    }
  } else {
    Invoke-WebRequest -Uri $DownloadUrl -OutFile $ArchivePath -UseBasicParsing
  }

  if (-not (Test-Path -LiteralPath $ArchivePath) -or (Get-Item -LiteralPath $ArchivePath).Length -lt 1048576) {
    throw "Downloaded CEF archive is missing or unexpectedly small: $ArchivePath"
  }

  # Resolve expected SHA-1 checksum from parameter or official .sha1 sidecar.
  $TargetSha1 = $ExpectedSha1.Trim().ToLowerInvariant()
  if ([string]::IsNullOrWhiteSpace($TargetSha1)) {
    try {
      $sha1Resp = Invoke-WebRequest -Uri $Sha1Url -UseBasicParsing
      $rawSha1 = if ($sha1Resp.Content -is [byte[]]) {
        [System.Text.Encoding]::UTF8.GetString($sha1Resp.Content)
      } else {
        [string]$sha1Resp.Content
      }
      if ($rawSha1 -match '([0-9a-fA-F]{40})') {
        $TargetSha1 = $Matches[1].ToLowerInvariant()
      }
    } catch {
      Write-Warning "[fetch_cef_windows] Could not fetch SHA-1 sidecar ($Sha1Url): $($_.Exception.Message)"
    }
  }

  if (-not [string]::IsNullOrWhiteSpace($TargetSha1)) {
    $actualSha1 = (Get-FileHash -LiteralPath $ArchivePath -Algorithm SHA1).Hash.ToLowerInvariant()
    if ($actualSha1 -ne $TargetSha1) {
      throw "SHA-1 mismatch for ${ArchiveName}: expected $TargetSha1, got $actualSha1"
    }
    Write-Host "[fetch_cef_windows] SHA-1 verified: $actualSha1"
  }

  Write-Host "[fetch_cef_windows] Extracting $ArchiveName..."
  $tarExe = Get-Command tar.exe -ErrorAction SilentlyContinue
  if ($tarExe) {
    & $tarExe.Source -xjf $ArchivePath -C $ExtractDir
    if ($LASTEXITCODE -ne 0) {
      throw "tar.exe extraction failed with exit code $LASTEXITCODE."
    }
  } else {
    $sevenZip = Get-Command 7z.exe -ErrorAction SilentlyContinue
    if (-not $sevenZip) {
      throw "Neither tar.exe nor 7z.exe was found on PATH to extract .tar.bz2 archive."
    }
    $tarIntermediate = Join-Path $TempRoot "${BaseName}.tar"
    & $sevenZip.Source x $ArchivePath "-o$TempRoot" -y | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "7z bzip2 decompression failed ($LASTEXITCODE)." }
    & $sevenZip.Source x $tarIntermediate "-o$ExtractDir" -y | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "7z tar extraction failed ($LASTEXITCODE)." }
  }

  $extractedDirs = @(Get-ChildItem -LiteralPath $ExtractDir -Directory)
  if ($extractedDirs.Count -ne 1) {
    throw "Expected a single top-level directory inside $ArchiveName, found $($extractedDirs.Count)."
  }
  $SourceSdkDir = $extractedDirs[0].FullName

  $OutParent = Split-Path -Parent $OutDir
  if (-not [string]::IsNullOrWhiteSpace($OutParent)) {
    New-Item -ItemType Directory -Force -Path $OutParent | Out-Null
  }

  if (Test-Path -LiteralPath $OutDir) {
    Write-Host "[fetch_cef_windows] Replacing existing directory '$OutDir'..."
    Remove-Item -LiteralPath $OutDir -Recurse -Force
  }

  Move-Item -LiteralPath $SourceSdkDir -Destination $OutDir
  Set-Content -LiteralPath $MarkerFile -Value $CefVersion -Encoding ASCII -NoNewline

  if (-not (Test-CefSdkReady -RootDir $OutDir -Version $CefVersion)) {
    throw "Extracted CEF SDK at '$OutDir' is missing required files: $($RequiredPaths -join ', ')"
  }

  Write-Host "[fetch_cef_windows] CEF Minimal Windows x64 ($CefVersion) ready at '$OutDir'."
  exit 0
} catch {
  Write-Error "[fetch_cef_windows] Failed: $($_.Exception.Message)"
  exit 1
} finally {
  if (Test-Path -LiteralPath $TempRoot) {
    Remove-Item -LiteralPath $TempRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}
