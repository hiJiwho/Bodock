<#
.SYNOPSIS
  Behavioral regression test for tools/pack_standalone_app.ps1 (BDK-R7-03).
  Designed for Windows PowerShell 5.1 (where Push-Location updates $PWD
  without updating [Environment]::CurrentDirectory).
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$packScript = Join-Path $scriptDir "pack_standalone_app.ps1"

if (-not (Test-Path -LiteralPath $packScript -PathType Leaf)) {
  Write-Error "pack_standalone_app.ps1 not found: $packScript"
  exit 1
}

Write-Host ("PowerShell Edition/Version: {0} / {1}" -f $PSVersionTable.PSEdition, $PSVersionTable.PSVersion)

$tempBase = if ([string]::IsNullOrWhiteSpace($env:TEMP)) { [System.IO.Path]::GetTempPath() } else { $env:TEMP }
$tempRoot = Join-Path $tempBase ("bodock_pack_test_" + [Guid]::NewGuid().ToString("N"))
$pushed = $false
$exitCode = 0

try {
  $standaloneDir = Join-Path $tempRoot "standalone"
  $subDir = Join-Path $tempRoot "sub"
  $od1Dir = Join-Path $subDir "od1"

  New-Item -ItemType Directory -Path $standaloneDir -Force | Out-Null
  New-Item -ItemType Directory -Path $od1Dir -Force | Out-Null

  $sampleBdm = Join-Path $tempRoot "sample.BDM"
  $insideBdm = Join-Path $od1Dir "sample.BDM"
  $dummyExe = Join-Path $standaloneDir "bodock_standalone.exe"
  $dummyManifest = Join-Path $standaloneDir "standalone_bundle.json"

  $sampleBytes = [byte[]](0x50, 0x4B, 0x03, 0x04, 0x14, 0x00, 0x00, 0x00, 0x42, 0x44, 0x4D, 0x31)
  [System.IO.File]::WriteAllBytes($sampleBdm, $sampleBytes)
  [System.IO.File]::WriteAllBytes($insideBdm, $sampleBytes)
  [System.IO.File]::WriteAllBytes($dummyExe, [byte[]](0x4D, 0x5A, 0x90, 0x00))
  [System.IO.File]::WriteAllText($dummyManifest, '{"bdmFile":"dummy.BDM"}', [System.Text.UTF8Encoding]::new($false))

  $origProcCwd = [Environment]::CurrentDirectory
  Push-Location -LiteralPath $subDir
  $pushed = $true
  Write-Host ("Process CWD : {0}" -f $origProcCwd)
  Write-Host ("PowerShell PWD: {0}" -f $PWD.ProviderPath)

  # Test 1 (BDK-R7-03): BdmPath inside relative OutputDir after Push-Location must be blocked without deleting input.
  $blocked1 = $false
  try {
    & $packScript -BdmPath ".\od1\sample.BDM" -StandaloneDir "..\standalone" -OutputDir ".\od1" -Force
  } catch {
    $msg = $_.Exception.Message
    if ($msg -match "BdmPath must not be located inside OutputDir") {
      $blocked1 = $true
      Write-Host ("[PASS] Test 1 blocked BdmPath inside relative OutputDir: {0}" -f $msg)
    } else {
      throw "Test 1 threw unexpected error: $msg"
    }
  }
  if (-not $blocked1) {
    throw "Test 1 FAILED: expected BdmPath inside relative OutputDir to be blocked."
  }
  if (-not (Test-Path -LiteralPath ".\od1\sample.BDM" -PathType Leaf)) {
    throw "Test 1 FAILED: original .\od1\sample.BDM was deleted!"
  }
  if (-not (Test-Path -LiteralPath $sampleBdm -PathType Leaf)) {
    throw "Test 1 FAILED: original sample.BDM was deleted!"
  }

  # Test 2: OutputDir inside relative StandaloneDir after Push-Location must be blocked.
  $blocked2 = $false
  try {
    & $packScript -BdmPath "..\sample.BDM" -StandaloneDir "..\standalone" -OutputDir "..\standalone\nested_out" -Force
  } catch {
    $msg = $_.Exception.Message
    if ($msg -match "OutputDir must not be located inside StandaloneDir") {
      $blocked2 = $true
      Write-Host ("[PASS] Test 2 blocked OutputDir inside relative StandaloneDir: {0}" -f $msg)
    } else {
      throw "Test 2 threw unexpected error: $msg"
    }
  }
  if (-not $blocked2) {
    throw "Test 2 FAILED: expected OutputDir inside relative StandaloneDir to be blocked."
  }
  if (-not (Test-Path -LiteralPath "..\standalone\bodock_standalone.exe" -PathType Leaf)) {
    throw "Test 2 FAILED: standalone runner executable disappeared!"
  }

  # Test 3: OutputZip inside relative OutputDir after Push-Location must be blocked.
  $blocked3 = $false
  try {
    & $packScript -BdmPath "..\sample.BDM" -StandaloneDir "..\standalone" -OutputDir ".\out_zip" -OutputZip ".\out_zip\bundle.zip" -Force
  } catch {
    $msg = $_.Exception.Message
    if ($msg -match "OutputZip must not be located inside OutputDir") {
      $blocked3 = $true
      Write-Host ("[PASS] Test 3 blocked OutputZip inside relative OutputDir: {0}" -f $msg)
    } else {
      throw "Test 3 threw unexpected error: $msg"
    }
  }
  if (-not $blocked3) {
    throw "Test 3 FAILED: expected OutputZip inside relative OutputDir to be blocked."
  }

  # Test 4: Valid relative-path pack after Push-Location must succeed.
  & $packScript -BdmPath "..\sample.BDM" -StandaloneDir "..\standalone" -OutputDir ".\out" -Force
  $outExe = ".\out\bodock_standalone.exe"
  $outBdm = ".\out\sample.BDM"
  $outManifest = ".\out\standalone_bundle.json"

  if (-not (Test-Path -LiteralPath $outExe -PathType Leaf)) {
    throw "Test 4 FAILED: missing output exe: $outExe"
  }
  if (-not (Test-Path -LiteralPath $outBdm -PathType Leaf)) {
    throw "Test 4 FAILED: missing output BDM: $outBdm"
  }
  if (-not (Test-Path -LiteralPath $outManifest -PathType Leaf)) {
    throw "Test 4 FAILED: missing output manifest: $outManifest"
  }
  $manifestObj = Get-Content -LiteralPath $outManifest -Raw | ConvertFrom-Json
  if ($manifestObj.bdmFile -ne "sample.BDM") {
    throw ("Test 4 FAILED: unexpected bdmFile in manifest: {0}" -f $manifestObj.bdmFile)
  }
  if (-not (Test-Path -LiteralPath "..\sample.BDM" -PathType Leaf)) {
    throw "Test 4 FAILED: original ..\sample.BDM disappeared after packing!"
  }
  Write-Host "[PASS] Test 4 valid relative-path pack succeeded."
  Write-Host "ALL pack_standalone_app_test.ps1 tests passed."
} catch {
  Write-Host ("[FAIL] {0}" -f $_.Exception.Message)
  $exitCode = 1
} finally {
  if ($pushed) {
    Pop-Location
  }
  if (Test-Path -LiteralPath $tempRoot) {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}

exit $exitCode
