#Requires -Version 5.1
param(
    [switch]$AllowLocalhostOrigins = $false,
    [switch]$NoConfirm = $false,
    [int]$IdleTimeoutSeconds = 300
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$AgentVersion = '1.0.0'
$ListenPrefix = 'http://127.0.0.1:54321/'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$MaxRequestBytes = 65536
$MaxDownloadBytes = 524288000
$MaxRedirects = 5

$OriginProdPattern = '\Ahttps://(([a-z0-9-]+\.)*install\.753210\.xyz|bodock-install\.web\.app)\z'
$OriginLocalPattern = '\Ahttp://(127\.0\.0\.1|localhost)(:[1-9][0-9]{0,4})?\z'
$HostHeaderPattern = '\A(127\.0\.0\.1|localhost):54321\z'

$AppCatalog = @{
    'bodock' = @{
        DisplayName = 'Bodock'
        InstallDir  = 'Bo-dock'
        ExeNames    = @('launcher3_app.exe', 'Bo-dock.exe', 'bodock.exe', 'bodock_class.exe')
    }
    'codock' = @{
        DisplayName = 'Codock Studio'
        InstallDir  = 'Codock Studio'
        ExeNames    = @('Codock Studio.exe', 'Codock.exe', 'codock.exe')
    }
}

$ProgressState = [hashtable]::Synchronized(@{
    phase     = 'idle'
    appId     = $null
    step      = $null
    percent   = 0
    message   = ''
    updatedAt = $null
})

$OperationState = [hashtable]::Synchronized(@{
    active     = $false
    shouldExit = $false
})

function Set-BridgeProgress {
    param(
        [Parameter(Mandatory)][string]$Phase,
        [string]$Message = '',
        [string]$AppId = $null,
        [string]$Step = $null,
        [int]$Percent = -1
    )
    $ProgressState['phase'] = $Phase
    if ($null -ne $AppId) { $ProgressState['appId'] = $AppId }
    if ($null -ne $Step) { $ProgressState['step'] = $Step }
    if ($Percent -ge 0) {
        $clamped = [Math]::Max(0, [Math]::Min(100, $Percent))
        $ProgressState['percent'] = $clamped
    }
    if (-not [string]::IsNullOrEmpty($Message)) {
        $ProgressState['message'] = $Message
    }
    $ProgressState['updatedAt'] = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
}

function Get-BridgeProgress {
    return @{
        phase     = $ProgressState['phase']
        appId     = $ProgressState['appId']
        step      = $ProgressState['step']
        percent   = $ProgressState['percent']
        message   = $ProgressState['message']
        updatedAt = $ProgressState['updatedAt']
    }
}

try {
    [Net.ServicePointManager]::SecurityProtocol = `
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
    Write-Host ("[WARN] Failed to set TLS 1.2: " + $_.Exception.Message) -ForegroundColor Yellow
}

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Write-AgentLog {
    param(
        [Parameter(Mandatory)][string]$Level,
        [Parameter(Mandatory)][string]$Message
    )
    $color = 'Gray'
    if ($Level -eq 'OK') { $color = 'Green' }
    elseif ($Level -eq 'WARN') { $color = 'Yellow' }
    elseif ($Level -eq 'ERROR') { $color = 'Red' }
    elseif ($Level -eq 'INFO') { $color = 'Cyan' }
    Write-Host ("[{0}] {1}" -f $Level, $Message) -ForegroundColor $color
}

function Test-AllowedHostHeader {
    param([string]$HostHeader)
    if ([string]::IsNullOrWhiteSpace($HostHeader)) { return $false }
    return ($HostHeader.Trim().ToLowerInvariant() -cmatch $HostHeaderPattern)
}


$TrustedOriginsPath = Join-Path (Join-Path $env:LOCALAPPDATA 'Bo-dock-Installer') 'trusted-origins.json'
$SessionConsentedOrigins = @{}

function Confirm-OriginConsent {
    param([string]$Origin)
    if ([string]::IsNullOrWhiteSpace($Origin)) { return $true }
    if ($NoConfirm -or $env:INSTALL_PS1_NO_CONFIRM -eq '1') { return $true }
    if ($SessionConsentedOrigins.ContainsKey($Origin)) {
        return [bool]$SessionConsentedOrigins[$Origin]
    }
    try {
        if (Test-Path $TrustedOriginsPath) {
            $saved = Get-Content -Path $TrustedOriginsPath -Raw | ConvertFrom-Json
            if ($saved -and ($saved -contains $Origin)) {
                $SessionConsentedOrigins[$Origin] = $true
                return $true
            }
        }
    } catch {
        Write-AgentLog -Level 'DEBUG' -Message ("Failed to read trusted origins: " + $_.Exception.Message)
    }

    $approved = $false
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $msg = "Allow installer web page (" + $Origin + ") to connect to local Bodock installer bridge?"
        $res = [System.Windows.Forms.MessageBox]::Show(
            $msg,
            'Bodock Local Installer Consent',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question
        )
        $approved = ($res -eq [System.Windows.Forms.DialogResult]::Yes)
    } catch {
        $approved = $false
    }

    $SessionConsentedOrigins[$Origin] = $approved
    if ($approved) {
        try {
            $dir = Split-Path -Parent $TrustedOriginsPath
            if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
            $list = @()
            if (Test-Path $TrustedOriginsPath) {
                $existing = Get-Content -Path $TrustedOriginsPath -Raw | ConvertFrom-Json
                if ($existing) { $list = @($existing) }
            }
            if ($list -notcontains $Origin) { $list += $Origin }
            $tmpTrust = $TrustedOriginsPath + '.tmp.' + [Guid]::NewGuid().ToString('N')
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($tmpTrust, (ConvertTo-Json -InputObject @($list)), $utf8NoBom)
            Move-Item -Path $tmpTrust -Destination $TrustedOriginsPath -Force
        } catch {
            Write-AgentLog -Level 'DEBUG' -Message ("Failed to persist trusted origins: " + $_.Exception.Message)
        }
    }
    return $approved
}

function Get-ValidatedOrigin {
    param([string]$Origin)
    if ([string]::IsNullOrWhiteSpace($Origin)) { return $null }
    $trimmed = $Origin.Trim()
    if ($trimmed -match '[\r\n]') { return $null }
    $lower = $trimmed.ToLowerInvariant()
    if ($lower -cmatch $OriginProdPattern) {
        return $lower
    }
    if ($AllowLocalhostOrigins -and ($lower -cmatch $OriginLocalPattern)) {
        $uri = $null
        if ([Uri]::TryCreate($lower, [UriKind]::Absolute, [ref]$uri)) {
            if ($uri.Port -ge 1 -and $uri.Port -le 65535) {
                return $lower
            }
        }
    }
    return $null
}

$MaxZipEntries = 25000
$MaxUnzippedBytes = 2147483648

function Test-AllowedDownloadUrl {
    param(
        [string]$Url,
        [switch]$IsRedirect
    )
    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    if ($Url -match '[\s\\]') { return $false }

    $trimmedUrl = $Url.Trim()
    $beforeQuery = ($trimmedUrl -split '[?#]', 2)[0]
    $rawPath = ''
    $schemeIdx = $beforeQuery.IndexOf('://')
    if ($schemeIdx -ge 0) {
        $slashIdx = $beforeQuery.IndexOf('/', $schemeIdx + 3)
        if ($slashIdx -ge 0) { $rawPath = $beforeQuery.Substring($slashIdx) }
    }
    if ($rawPath -match '(?i)%2e|%2f|%5c') { return $false }
    foreach ($rawSeg in ($rawPath -split '/')) {
        if ($rawSeg -eq '..' -or $rawSeg -eq '.') { return $false }
    }

    $uri = $null
    if (-not [Uri]::TryCreate($trimmedUrl, [UriKind]::Absolute, [ref]$uri)) {
        return $false
    }
    if ($uri.Scheme -ne 'https') { return $false }
    if ($uri.Port -ne 443) { return $false }
    if (-not [string]::IsNullOrEmpty($uri.UserInfo)) { return $false }

    foreach ($seg in $uri.Segments) {
        $cleanSeg = $seg.TrimEnd('/')
        if ($cleanSeg -eq '..' -or $cleanSeg -eq '.') { return $false }
    }

    $hostLower = $uri.Host.ToLowerInvariant()
    if ($hostLower -eq 'github.com') {
        $path = $uri.AbsolutePath
        return ($path -match '^/hiJiwho/(Bodock-releases|Bodock|Codock)/')
    }
    if ($hostLower -eq 'install.753210.xyz' -or
        $hostLower -eq 'bodock-install.web.app') {
        return $true
    }
    if ($IsRedirect -and (
        $hostLower -eq 'objects.githubusercontent.com' -or
        $hostLower -eq 'release-assets.githubusercontent.com')) {
        return $true
    }
    return $false
}

function Set-CorsHeaders {
    param(
        [Parameter(Mandatory)]$Response,
        [string]$AllowedOrigin
    )
    if (-not [string]::IsNullOrEmpty($AllowedOrigin)) {
        $Response.Headers['Access-Control-Allow-Origin'] = $AllowedOrigin
    }
    $Response.Headers['Vary'] = 'Origin'
    $Response.Headers['Access-Control-Allow-Methods'] = 'GET, POST, OPTIONS'
    $Response.Headers['Access-Control-Allow-Headers'] = 'Content-Type'
    $Response.Headers['Access-Control-Allow-Private-Network'] = 'true'
    $Response.Headers['Cache-Control'] = 'no-store'
}

function Send-JsonResponse {
    param(
        [Parameter(Mandatory)]$Response,
        [Parameter(Mandatory)][int]$StatusCode,
        [Parameter(Mandatory)]$Payload,
        [string]$AllowedOrigin = $null
    )
    try {
        Set-CorsHeaders -Response $Response -AllowedOrigin $AllowedOrigin
        $json = ConvertTo-Json -InputObject $Payload -Compress -Depth 6
        $bytes = $Utf8NoBom.GetBytes($json)
        $Response.StatusCode = $StatusCode
        $Response.ContentType = 'application/json; charset=utf-8'
        $Response.ContentLength64 = $bytes.Length
        $Response.OutputStream.Write($bytes, 0, $bytes.Length)
        $Response.OutputStream.Flush()
    } catch {
        Write-AgentLog -Level 'WARN' -Message ("Failed to write response: " + $_.Exception.Message)
    } finally {
        try { $Response.OutputStream.Close() } catch {
            Write-AgentLog -Level 'DEBUG' -Message ("Failed to close response output stream: " + $_.Exception.Message)
        }
        try { $Response.Close() } catch {
            Write-AgentLog -Level 'DEBUG' -Message ("Failed to close response: " + $_.Exception.Message)
        }
    }
}

function Send-NoContentResponse {
    param(
        [Parameter(Mandatory)]$Response,
        [Parameter(Mandatory)][int]$StatusCode,
        [string]$AllowedOrigin = $null
    )
    try {
        Set-CorsHeaders -Response $Response -AllowedOrigin $AllowedOrigin
        $Response.StatusCode = $StatusCode
        $Response.ContentLength64 = 0
    } catch {
        Write-AgentLog -Level 'WARN' -Message ("Failed to write empty response: " + $_.Exception.Message)
    } finally {
        try { $Response.Close() } catch {
            Write-AgentLog -Level 'DEBUG' -Message ("Failed to close empty response: " + $_.Exception.Message)
        }
    }
}

function Invoke-VerifiedDownload {
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$DestinationPath
    )
    $currentUrl = $Url
    for ($hop = 0; $hop -le $MaxRedirects; $hop++) {
        if (-not (Test-AllowedDownloadUrl -Url $currentUrl -IsRedirect:($hop -gt 0))) {
            throw ("Download URL blocked by allowlist: " + $currentUrl)
        }
        $req = [System.Net.HttpWebRequest]::Create($currentUrl)
        $req.Method = 'GET'
        $req.AllowAutoRedirect = $false
        $req.Timeout = 30000
        $req.ReadWriteTimeout = 120000
        $req.UserAgent = ("bodock-install-agent/{0}" -f $AgentVersion)

        $resp = $null
        try {
            $resp = [System.Net.HttpWebResponse]$req.GetResponse()
            $code = [int]$resp.StatusCode
            if ($code -eq 301 -or $code -eq 302 -or $code -eq 303 -or $code -eq 307 -or $code -eq 308) {
                $loc = $resp.Headers['Location']
                if ([string]::IsNullOrWhiteSpace($loc)) {
                    throw 'Redirect response missing Location header.'
                }
                $baseUri = [Uri]$currentUrl
                $nextUri = [Uri]::new($baseUri, $loc)
                $currentUrl = $nextUri.AbsoluteUri
                continue
            }
            if ($code -ne 200) {
                throw ("Download failed with HTTP {0}" -f $code)
            }

            $inStream = $resp.GetResponseStream()
            $outStream = [System.IO.File]::Open($DestinationPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write)
            try {
                $buffer = New-Object byte[] 65536
                $total = [long]0
                while (($read = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    $total += $read
                    if ($total -gt $MaxDownloadBytes) {
                        throw 'Downloaded file exceeds maximum allowed size.'
                    }
                    $outStream.Write($buffer, 0, $read)
                }
            } finally {
                $outStream.Dispose()
                $inStream.Dispose()
            }

            if ($total -eq 0) {
                throw 'Downloaded archive is empty.'
            }

            $magic = New-Object byte[] 2
            $fs = [System.IO.File]::OpenRead($DestinationPath)
            try {
                $n = $fs.Read($magic, 0, 2)
                if ($n -lt 2 -or $magic[0] -ne 0x50 -or $magic[1] -ne 0x4B) {
                    throw 'Downloaded file is not a valid ZIP archive.'
                }
            } finally {
                $fs.Dispose()
            }
            return
        } catch [System.Net.WebException] {
            if ($null -ne $_.Exception.Response) {
                $errResp = [System.Net.HttpWebResponse]$_.Exception.Response
                $code = [int]$errResp.StatusCode
                if ($code -eq 301 -or $code -eq 302 -or $code -eq 303 -or $code -eq 307 -or $code -eq 308) {
                    $loc = $errResp.Headers['Location']
                    $errResp.Dispose()
                    if ([string]::IsNullOrWhiteSpace($loc)) {
                        throw 'Redirect response missing Location header.'
                    }
                    $baseUri = [Uri]$currentUrl
                    $nextUri = [Uri]::new($baseUri, $loc)
                    $currentUrl = $nextUri.AbsoluteUri
                    continue
                }
                $errResp.Dispose()
            }
            throw
        } finally {
            if ($null -ne $resp) { $resp.Dispose() }
        }
    }
    throw 'Too many HTTP redirects while downloading package.'
}

function Expand-ZipSafe {
    param(
        [Parameter(Mandatory)][string]$ZipPath,
        [Parameter(Mandatory)][string]$TargetDir
    )
    if (-not (Test-Path -LiteralPath $TargetDir)) {
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    }
    $rootFull = [System.IO.Path]::GetFullPath($TargetDir)
    if (-not $rootFull.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $rootFull = $rootFull + [System.IO.Path]::DirectorySeparatorChar
    }

    $archive = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        if ($archive.Entries.Count -gt $MaxZipEntries) {
            throw ("Zip archive exceeds maximum entry count: " + $archive.Entries.Count)
        }
        [long]$totalUncompressed = 0
        $buffer = New-Object byte[] 81920
        foreach ($entry in $archive.Entries) {
            $name = $entry.FullName
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            if ([System.IO.Path]::IsPathRooted($name) -or ($name -match '^[a-zA-Z]:')) {
                throw ("Unsafe rooted ZIP entry rejected: " + $name)
            }
            $unixMode = (($entry.ExternalAttributes -shr 16) -band 0xF000)
            if ($unixMode -eq 0xA000) {
                throw ("Symlink ZIP entry rejected: " + $name)
            }

            $destFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootFull, $name))
            if (-not $destFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw ("Zip-slip path traversal rejected: " + $name)
            }

            if ($name.EndsWith('/') -or $name.EndsWith('\') -or [string]::IsNullOrEmpty($entry.Name)) {
                New-Item -ItemType Directory -Path $destFull -Force | Out-Null
                continue
            }

            $parentDir = Split-Path -Path $destFull -Parent
            if (-not (Test-Path -LiteralPath $parentDir)) {
                New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
            }
            $srcStream = $entry.Open()
            try {
                $dstStream = [System.IO.File]::Open($destFull, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
                try {
                    while (($read = $srcStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                        $totalUncompressed += $read
                        if ($totalUncompressed -gt $MaxUnzippedBytes) {
                            throw "Zip archive exceeds uncompressed size limit"
                        }
                        $dstStream.Write($buffer, 0, $read)
                    }
                } finally {
                    $dstStream.Dispose()
                }
            } finally {
                $srcStream.Dispose()
            }
        }
    } finally {
        $archive.Dispose()
    }
}

function Find-AppExecutable {
    param(
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string[]]$ExeNames
    )
    foreach ($candidate in $ExeNames) {
        $direct = Join-Path $InstallDir $candidate
        if (Test-Path -LiteralPath $direct) { return $direct }
    }
    $found = Get-ChildItem -LiteralPath $InstallDir -Filter '*.exe' -File -Recurse -ErrorAction SilentlyContinue
    foreach ($candidate in $ExeNames) {
        $match = $found | Where-Object { $_.Name -ieq $candidate } | Select-Object -First 1
        if ($null -ne $match) { return $match.FullName }
    }
    $first = $found | Select-Object -First 1
    if ($null -ne $first) { return $first.FullName }
    throw ("No executable found in " + $InstallDir)
}

function New-AppShortcut {
    param(
        [Parameter(Mandatory)][string]$ShortcutPath,
        [Parameter(Mandatory)][string]$TargetPath,
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [string]$Description = ''
    )
    $parent = Split-Path -Path $ShortcutPath -Parent
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $shell = $null
    try {
        $shell = New-Object -ComObject WScript.Shell
        $lnk = $shell.CreateShortcut($ShortcutPath)
        $lnk.TargetPath = $TargetPath
        $lnk.WorkingDirectory = $WorkingDirectory
        $lnk.Description = $Description
        $lnk.IconLocation = ($TargetPath + ',0')
        $lnk.Save()
    } finally {
        if ($null -ne $shell) {
            [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
        }
    }
}

function Get-NodeRuntimeInfo {
    $candidates = New-Object System.Collections.ArrayList
    $nodeCmd = Get-Command -Name 'node' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $nodeCmd -and -not [string]::IsNullOrWhiteSpace($nodeCmd.Source)) {
        [void]$candidates.Add($nodeCmd.Source)
    }
    if (-not [string]::IsNullOrWhiteSpace($env:ProgramFiles)) {
        [void]$candidates.Add((Join-Path $env:ProgramFiles 'nodejs\node.exe'))
    }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        [void]$candidates.Add((Join-Path $env:LOCALAPPDATA 'Programs\nodejs\node.exe'))
    }
    $requiredMajor = 22
    foreach ($cand in $candidates) {
        if ([string]::IsNullOrWhiteSpace($cand)) { continue }
        if (-not (Test-Path -LiteralPath $cand -PathType Leaf)) { continue }
        try {
            $verText = [string](& $cand --version 2>$null | Select-Object -First 1)
            $verMatch = [regex]::Match($verText.Trim(), '^v?(\d+)\.')
            if (-not $verMatch.Success) {
                Write-AgentLog -Level 'WARN' -Message ("codock CLI: unable to parse Node.js version from {0} ({1})" -f $cand, $verText)
                continue
            }
            $major = [int]$verMatch.Groups[1].Value
            return @{
                found         = $true
                ok            = ($major -ge $requiredMajor)
                path          = $cand
                version       = $verText.Trim()
                major         = $major
                requiredMajor = $requiredMajor
            }
        } catch {
            Write-AgentLog -Level 'WARN' -Message ("codock CLI: Node.js probe failed for {0}: {1}" -f $cand, $_.Exception.Message)
        }
    }
    return @{
        found         = $false
        ok            = $false
        path          = $null
        version       = $null
        major         = 0
        requiredMajor = $requiredMajor
    }
}

function Add-UserPathEntry {
    param([Parameter(Mandatory)][string]$Directory)
    $normTarget = ([Environment]::ExpandEnvironmentVariables($Directory)).TrimEnd('\')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($null -eq $userPath) { $userPath = '' }
    $entries = New-Object System.Collections.ArrayList
    $alreadyPresent = $false
    foreach ($rawEntry in ($userPath -split ';')) {
        $entryText = $rawEntry.Trim()
        if ($entryText -eq '') { continue }
        $expandedEntry = ([Environment]::ExpandEnvironmentVariables($entryText)).TrimEnd('\')
        if ($expandedEntry.Equals($normTarget, [System.StringComparison]::OrdinalIgnoreCase)) {
            $alreadyPresent = $true
        }
        [void]$entries.Add($entryText)
    }
    if ($alreadyPresent) { return $false }
    [void]$entries.Add($Directory)
    [Environment]::SetEnvironmentVariable('Path', ($entries -join ';'), 'User')
    return $true
}

function Register-CodockCliHook {
    $nodeInfo = Get-NodeRuntimeInfo
    if (-not $nodeInfo.ok) {
        $reason = if ($nodeInfo.found) { 'node_below_22' } else { 'node_missing' }
        Write-AgentLog -Level 'WARN' -Message ("codock CLI hook skipped ({0}). Install Node.js 22 or later, then re-run the Codock install." -f $reason)
        return @{
            status        = 'skipped'
            reason        = $reason
            nodeVersion   = $nodeInfo.version
            requiredMajor = $nodeInfo.requiredMajor
        }
    }

    $userHome = $env:USERPROFILE
    if ([string]::IsNullOrWhiteSpace($userHome)) {
        $userHome = [Environment]::GetFolderPath('UserProfile')
    }
    $binDir = Join-Path (Join-Path $userHome '.codock') 'bin'
    if (-not (Test-Path -LiteralPath $binDir)) {
        New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    }

    $cmdBody = @'
@echo off
rem codock-cli-wrapper (managed by Bodock installer) v1.0.0
setlocal EnableExtensions
set "CODOCK_CLI_JS_RESOLVED="
if defined CODOCK_CLI_JS if exist "%CODOCK_CLI_JS%" set "CODOCK_CLI_JS_RESOLVED=%CODOCK_CLI_JS%"
if not defined CODOCK_CLI_JS_RESOLVED if exist "%CD%\cli\codock-cli.mjs" set "CODOCK_CLI_JS_RESOLVED=%CD%\cli\codock-cli.mjs"
if not defined CODOCK_CLI_JS_RESOLVED if exist "%LOCALAPPDATA%\Programs\Codock Studio\resources\app.asar.unpacked\cli\codock-cli.mjs" set "CODOCK_CLI_JS_RESOLVED=%LOCALAPPDATA%\Programs\Codock Studio\resources\app.asar.unpacked\cli\codock-cli.mjs"
if not defined CODOCK_CLI_JS_RESOLVED if exist "%LOCALAPPDATA%\Programs\Codock Studio\resources\cli\codock-cli.mjs" set "CODOCK_CLI_JS_RESOLVED=%LOCALAPPDATA%\Programs\Codock Studio\resources\cli\codock-cli.mjs"
if not defined CODOCK_CLI_JS_RESOLVED if exist "%USERPROFILE%\.codock\cli\codock-cli.mjs" set "CODOCK_CLI_JS_RESOLVED=%USERPROFILE%\.codock\cli\codock-cli.mjs"
if not defined CODOCK_CLI_JS_RESOLVED (
  echo [codock] CLI entry cli\codock-cli.mjs not found. Set CODOCK_CLI_JS or install the latest Codock Studio. 1>&2
  exit /b 1
)
where node >nul 2>nul
if errorlevel 1 (
  echo [codock] Node.js 22+ is required. Install Node.js 22 or later and retry. 1>&2
  exit /b 1
)
node "%CODOCK_CLI_JS_RESOLVED%" %*
exit /b %ERRORLEVEL%
'@
    $ps1Body = @'
# codock-cli-wrapper (managed by Bodock installer) v1.0.0
$ErrorActionPreference = 'Stop'
$nodeCmd = Get-Command -Name 'node' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $nodeCmd) {
    [Console]::Error.WriteLine('[codock] Node.js 22+ is required. Install Node.js 22 or later and retry.')
    exit 1
}
$cliCandidates = New-Object System.Collections.ArrayList
if ($env:CODOCK_CLI_JS) { [void]$cliCandidates.Add($env:CODOCK_CLI_JS) }
[void]$cliCandidates.Add((Join-Path (Get-Location).Path 'cli\codock-cli.mjs'))
if ($env:LOCALAPPDATA) {
    [void]$cliCandidates.Add((Join-Path $env:LOCALAPPDATA 'Programs\Codock Studio\resources\app.asar.unpacked\cli\codock-cli.mjs'))
    [void]$cliCandidates.Add((Join-Path $env:LOCALAPPDATA 'Programs\Codock Studio\resources\cli\codock-cli.mjs'))
}
if ($env:USERPROFILE) {
    [void]$cliCandidates.Add((Join-Path $env:USERPROFILE '.codock\cli\codock-cli.mjs'))
}
$codockCliPath = $null
foreach ($candPath in $cliCandidates) {
    if ($candPath -and (Test-Path -LiteralPath $candPath -PathType Leaf)) { $codockCliPath = $candPath; break }
}
if ($null -eq $codockCliPath) {
    [Console]::Error.WriteLine('[codock] CLI entry cli\codock-cli.mjs not found. Set CODOCK_CLI_JS or install the latest Codock Studio.')
    exit 1
}
& $nodeCmd.Source $codockCliPath @args
exit $LASTEXITCODE
'@
    $cmdPath = Join-Path $binDir 'codock.cmd'
    $ps1Path = Join-Path $binDir 'codock.ps1'
    $asciiEncoding = New-Object System.Text.ASCIIEncoding
    $cmdContent = ($cmdBody -replace "`r?`n", "`r`n")
    $ps1Content = ($ps1Body -replace "`r?`n", "`r`n")
    [System.IO.File]::WriteAllText($cmdPath, $cmdContent, $asciiEncoding)
    [System.IO.File]::WriteAllText($ps1Path, $ps1Content, $asciiEncoding)

    $pathEntry = '%USERPROFILE%\.codock\bin'
    $pathAdded = Add-UserPathEntry -Directory $pathEntry
    if ($pathAdded) {
        Write-AgentLog -Level 'OK' -Message ("codock CLI: added {0} to the user PATH (HKCU)." -f $pathEntry)
    } else {
        Write-AgentLog -Level 'INFO' -Message ("codock CLI: {0} is already on the user PATH." -f $pathEntry)
    }
    Write-AgentLog -Level 'OK' -Message ("codock CLI wrapper installed: {0}" -f $cmdPath)
    return @{
        status      = 'registered'
        command     = 'codock'
        binDir      = $binDir
        wrapperCmd  = $cmdPath
        wrapperPs1  = $ps1Path
        pathEntry   = $pathEntry
        pathAdded   = [bool]$pathAdded
        nodePath    = $nodeInfo.path
        nodeVersion = $nodeInfo.version
    }
}

function Install-SingleApp {
    param(
        [Parameter(Mandatory)][string]$AppId,
        [Parameter(Mandatory)][string]$DownloadUrl,
        [Parameter(Mandatory)][bool]$CreateDesktopShortcut,
        [Parameter(Mandatory)][bool]$CreateStartMenuShortcut,
        [Parameter(Mandatory)][bool]$LaunchAfterInstall,
        [string]$ExpectedSha256 = ''
    )
    $meta = $AppCatalog[$AppId]
    $programsRoot = Join-Path $env:LOCALAPPDATA 'Programs'
    if (-not (Test-Path -LiteralPath $programsRoot)) {
        New-Item -ItemType Directory -Path $programsRoot -Force | Out-Null
    }
    $installDir = Join-Path $programsRoot $meta.InstallDir
    $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("bodock-install-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    try {
        $zipPath = Join-Path $tempRoot ($AppId + '.zip')
        Set-BridgeProgress -Phase 'installing' -Message ("{0}: Downloading..." -f $meta.DisplayName) -AppId $AppId -Step 'download' -Percent 10
        Write-AgentLog -Level 'INFO' -Message ("Downloading {0} from {1}" -f $meta.DisplayName, $DownloadUrl)
        Invoke-VerifiedDownload -Url $DownloadUrl -DestinationPath $zipPath
        Set-BridgeProgress -Phase 'installing' -Message ("{0}: Verifying archive..." -f $meta.DisplayName) -AppId $AppId -Step 'verify' -Percent 50
        if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
            $normExpected = $ExpectedSha256.Trim().ToLowerInvariant()
            if ($normExpected -notmatch '^[0-9a-f]{64}$') {
                throw 'Invalid expected SHA-256 digest format.'
            }
            $actualHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($actualHash -ne $normExpected) {
                throw ("SHA-256 checksum mismatch for {0} (expected {1}, got {2})" -f $meta.DisplayName, $normExpected, $actualHash)
            }
        }

        $installParent = Split-Path -Path $installDir -Parent
        if (-not (Test-Path -LiteralPath $installParent)) {
            New-Item -ItemType Directory -Path $installParent -Force | Out-Null
        }
        $stageDir = Join-Path $installParent ('.staging-' + [Guid]::NewGuid().ToString('N'))
        $backupDir = $installDir + '.bak.' + ([Guid]::NewGuid().ToString('N'))
        $hadExisting = Test-Path -LiteralPath $installDir
        try {
            Set-BridgeProgress -Phase 'installing' -Message ("{0}: Extracting archive..." -f $meta.DisplayName) -AppId $AppId -Step 'extract' -Percent 65
            Write-AgentLog -Level 'INFO' -Message ("Extracting {0} to staging dir before swapping into {1}" -f $meta.DisplayName, $installDir)
            Expand-ZipSafe -ZipPath $zipPath -TargetDir $stageDir
            Set-BridgeProgress -Phase 'installing' -Message ("{0}: Installing..." -f $meta.DisplayName) -AppId $AppId -Step 'install' -Percent 80
            # R44: Validate staged payload contains a valid executable BEFORE swapping/deleting backup.
            $null = Find-AppExecutable -InstallDir $stageDir -ExeNames $meta.ExeNames
            if ($hadExisting) {
                $normInstallRoot = ([System.IO.Path]::GetFullPath($installDir)).TrimEnd('\') + '\'
                foreach ($exeBase in ($meta.ExeNames | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) })) {
                    foreach ($proc in @(Get-Process -Name $exeBase -ErrorAction SilentlyContinue)) {
                        try {
                            $procPath = $proc.MainModule.FileName
                            if ($procPath -and $procPath.StartsWith($normInstallRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                                if ($proc.CloseMainWindow()) {
                                    $null = $proc.WaitForExit(2000)
                                }
                                if (-not $proc.HasExited) {
                                    Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                                    $null = $proc.WaitForExit(2000)
                                }
                            }
                        } catch {
                            Write-AgentLog -Level 'WARN' -Message ("Process stop skipped for {0}: {1}" -f $exeBase, $_.Exception.Message)
                        }
                    }
                }
                Move-Item -LiteralPath $installDir -Destination $backupDir -Force
            }
            Move-Item -LiteralPath $stageDir -Destination $installDir -Force
            if ($hadExisting -and (Test-Path -LiteralPath $backupDir)) {
                Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        } catch {
            if (-not (Test-Path -LiteralPath $installDir) -and $hadExisting -and (Test-Path -LiteralPath $backupDir)) {
                Move-Item -LiteralPath $backupDir -Destination $installDir -Force -ErrorAction SilentlyContinue
            }
            throw
        } finally {
            if (Test-Path -LiteralPath $stageDir) {
                Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        $exePath = Find-AppExecutable -InstallDir $installDir -ExeNames $meta.ExeNames
        $workDir = Split-Path -Path $exePath -Parent

        $desktopShortcut = $null
        if ($CreateDesktopShortcut) {
            $desktopDir = [Environment]::GetFolderPath('DesktopDirectory')
            $desktopShortcut = Join-Path $desktopDir ($meta.DisplayName + '.lnk')
            New-AppShortcut -ShortcutPath $desktopShortcut -TargetPath $exePath -WorkingDirectory $workDir -Description $meta.DisplayName
            Write-AgentLog -Level 'OK' -Message ("Desktop shortcut created: " + $desktopShortcut)
        }

        $startMenuShortcut = $null
        if ($CreateStartMenuShortcut) {
            $startDir = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs'
            $startMenuShortcut = Join-Path $startDir ($meta.DisplayName + '.lnk')
            New-AppShortcut -ShortcutPath $startMenuShortcut -TargetPath $exePath -WorkingDirectory $workDir -Description $meta.DisplayName
            Write-AgentLog -Level 'OK' -Message ("Start Menu shortcut created: " + $startMenuShortcut)
        }

        $codockCli = $null
        if ($AppId -eq 'codock') {
            try {
                $codockCli = Register-CodockCliHook
            } catch {
                Write-AgentLog -Level 'WARN' -Message ("codock CLI hook failed (install continues): " + $_.Exception.Message)
                $codockCli = @{ status = 'error'; error = $_.Exception.Message }
            }
        }

        $launched = $false
        if ($LaunchAfterInstall) {
            Write-AgentLog -Level 'INFO' -Message ("Launching " + $exePath)
            Start-Process -FilePath $exePath -WorkingDirectory $workDir
            $launched = $true
        }

        Set-BridgeProgress -Phase 'done' -Message ("{0}: Installed" -f $meta.DisplayName) -AppId $AppId -Step 'done' -Percent 100
        Write-AgentLog -Level 'OK' -Message ("Installed {0} successfully." -f $meta.DisplayName)
        return @{
            id                = $AppId
            status            = 'installed'
            installPath       = $installDir
            executablePath    = $exePath
            desktopShortcut   = $desktopShortcut
            startMenuShortcut = $startMenuShortcut
            launched          = $launched
            codockCli         = $codockCli
            error             = $null
        }
    } finally {
        if (Test-Path -LiteralPath $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}


function Uninstall-SingleApp {
    param(
        [Parameter(Mandatory)][string]$AppId,
        [bool]$PurgeData = $false,
        [bool]$DryRun = $false
    )
    $meta = $AppCatalog[$AppId]
    $programsRoot = Join-Path $env:LOCALAPPDATA 'Programs'
    $installDir = Join-Path $programsRoot $meta.InstallDir
    $desktopDir = [Environment]::GetFolderPath('DesktopDirectory')
    $startDir = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs'

    $procNames = if ($AppId -eq 'bodock') {
        @('launcher3_app', 'Bo-dock', 'bodock', 'bodock_class', 'bodock_cef_helper')
    } else {
        @('Codock Studio', 'Codock', 'codock')
    }
    $shortcutNames = if ($AppId -eq 'bodock') {
        @('Bodock.lnk', 'Bo-dock.lnk', 'Bo-dock (Legacy).lnk')
    } else {
        @('Codock Studio.lnk', 'Codock.lnk')
    }
    $dataDirs = if ($AppId -eq 'bodock') {
        @(
            (Join-Path $env:LOCALAPPDATA 'Bodock'),
            (Join-Path $env:LOCALAPPDATA 'Bo-dock'),
            (Join-Path $env:APPDATA 'Bo-dock'),
            (Join-Path $env:APPDATA 'bodock')
        )
    } else {
        @(
            (Join-Path $env:APPDATA 'Codock Studio'),
            (Join-Path $env:APPDATA 'codock-studio'),
            (Join-Path $env:LOCALAPPDATA 'Codock Studio')
        )
    }

    $processes = New-Object System.Collections.ArrayList
    $removed = New-Object System.Collections.ArrayList
    $skipped = New-Object System.Collections.ArrayList
    $failed = New-Object System.Collections.ArrayList

    Set-BridgeProgress -Phase 'uninstalling' -Message ("{0}: Stopping running processes..." -f $meta.DisplayName) -AppId $AppId -Step 'stopping' -Percent 15
    if (Test-Path -LiteralPath $installDir) {
        $normRoot = ([System.IO.Path]::GetFullPath($installDir)).TrimEnd('\') + '\'
        foreach ($pName in $procNames) {
            foreach ($proc in @(Get-Process -Name $pName -ErrorAction SilentlyContinue)) {
                try {
                    $exePath = $proc.MainModule.FileName
                    if ($exePath -and $exePath.StartsWith($normRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                        if ($DryRun) {
                            [void]$processes.Add(@{ id = $proc.Id; name = $proc.ProcessName; path = $exePath; action = 'dry-run'; status = 'would_stop' })
                        } else {
                            if (-not $proc.HasExited) {
                                try {
                                    if ($proc.CloseMainWindow()) { $null = $proc.WaitForExit(3000) }
                                } catch {
                                    Write-Verbose ("Uninstall-SingleApp: graceful close failed for {0} (PID {1}): {2}" -f $proc.ProcessName, $proc.Id, $_.Exception.Message)
                                }
                            }
                            if (-not $proc.HasExited) {
                                Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                                $null = $proc.WaitForExit(2000)
                            }
                            [void]$processes.Add(@{ id = $proc.Id; name = $proc.ProcessName; path = $exePath; action = 'stopped'; status = 'ok' })
                        }
                    }
                } catch {
                    Write-Verbose ("Uninstall-SingleApp: skipping process {0} (PID {1}) after inspection error: {2}" -f $proc.ProcessName, $proc.Id, $_.Exception.Message)
                }
            }
        }
    }

    $removeTarget = {
        param([string]$Category, [string]$TargetPath)
        if (-not (Test-Path -LiteralPath $TargetPath)) {
            [void]$skipped.Add(@{ category = $Category; path = $TargetPath; reason = 'not_found' })
            return
        }
        if ($DryRun) {
            [void]$removed.Add(@{ category = $Category; path = $TargetPath; action = 'dry-run' })
            return
        }
        try {
            Remove-Item -LiteralPath $TargetPath -Recurse -Force -ErrorAction Stop
            [void]$removed.Add(@{ category = $Category; path = $TargetPath; action = 'removed' })
        } catch {
            [void]$failed.Add(@{ category = $Category; path = $TargetPath; error = $_.Exception.Message })
        }
    }

    Set-BridgeProgress -Phase 'uninstalling' -Message ("{0}: Removing shortcuts..." -f $meta.DisplayName) -AppId $AppId -Step 'removing-shortcuts' -Percent 35
    foreach ($lnk in $shortcutNames) {
        & $removeTarget 'shortcut' (Join-Path $desktopDir $lnk)
        & $removeTarget 'shortcut' (Join-Path $startDir $lnk)
    }

    Set-BridgeProgress -Phase 'uninstalling' -Message ("{0}: Removing app directory..." -f $meta.DisplayName) -AppId $AppId -Step 'removing-app' -Percent 65
    & $removeTarget 'app' $installDir

    # Check HKCU Uninstall registry entries
    $regRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
    if (Test-Path -LiteralPath $regRoot) {
        $regPatterns = if ($AppId -eq 'bodock') { @('Bo-dock', 'Bodock') } else { @('Codock Studio', 'Codock') }
        foreach ($sub in @(Get-ChildItem -LiteralPath $regRoot -ErrorAction SilentlyContinue)) {
            try {
                $props = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
                $disp = if ($null -ne $props -and $null -ne $props.PSObject.Properties['DisplayName']) { [string]$props.DisplayName } else { '' }
                foreach ($pat in $regPatterns) {
                    if (($disp -and $disp.IndexOf($pat, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) -or
                        ($sub.PSChildName -and $sub.PSChildName.IndexOf($pat, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)) {
                        & $removeTarget 'registry' $sub.PSPath
                        break
                    }
                }
            } catch {
                Write-Verbose ("Uninstall-SingleApp: skipping registry key {0} after read error: {1}" -f $sub.PSPath, $_.Exception.Message)
            }
        }
    }

    # Codock CLI hook: remove only the managed wrappers in ~/.codock/bin and the HKCU user PATH entry.
    # NOTE: Uninstall-SingleApp is re-created inside the background runspace by ScriptBlock text, so this
    # block uses cmdlets/.NET only and must not call script-scope helper functions.
    if ($AppId -eq 'codock') {
        $cliMarker = 'codock-cli-wrapper (managed by Bodock installer)'
        $cliBinDir = Join-Path (Join-Path $env:USERPROFILE '.codock') 'bin'
        foreach ($wrapperName in @('codock.cmd', 'codock.ps1')) {
            $wrapperPath = Join-Path $cliBinDir $wrapperName
            if (-not (Test-Path -LiteralPath $wrapperPath)) {
                [void]$skipped.Add(@{ category = 'cli-wrapper'; path = $wrapperPath; reason = 'not_found' })
                continue
            }
            $isManaged = $false
            try {
                $wrapperText = [System.IO.File]::ReadAllText($wrapperPath)
                $isManaged = ($wrapperText.IndexOf($cliMarker, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
            } catch {
                [void]$failed.Add(@{ category = 'cli-wrapper'; path = $wrapperPath; error = $_.Exception.Message })
                continue
            }
            if (-not $isManaged) {
                [void]$skipped.Add(@{ category = 'cli-wrapper'; path = $wrapperPath; reason = 'not_managed_by_installer' })
                continue
            }
            if ($DryRun) {
                [void]$removed.Add(@{ category = 'cli-wrapper'; path = $wrapperPath; action = 'dry-run' })
                continue
            }
            try {
                Remove-Item -LiteralPath $wrapperPath -Force -ErrorAction Stop
                [void]$removed.Add(@{ category = 'cli-wrapper'; path = $wrapperPath; action = 'removed' })
            } catch {
                [void]$failed.Add(@{ category = 'cli-wrapper'; path = $wrapperPath; error = $_.Exception.Message })
            }
        }
        if (-not $DryRun -and (Test-Path -LiteralPath $cliBinDir)) {
            $remainingCli = @(Get-ChildItem -LiteralPath $cliBinDir -Force -ErrorAction SilentlyContinue)
            if ($remainingCli.Count -eq 0) {
                Remove-Item -LiteralPath $cliBinDir -Force -ErrorAction SilentlyContinue
            }
        }
        $cliNormTarget = ([Environment]::ExpandEnvironmentVariables($cliBinDir)).TrimEnd('\')
        $userPathValue = [Environment]::GetEnvironmentVariable('Path', 'User')
        if ([string]::IsNullOrEmpty($userPathValue)) {
            [void]$skipped.Add(@{ category = 'cli-path'; path = 'HKCU:\Environment\Path'; reason = 'not_found' })
        } else {
            $keptEntries = New-Object System.Collections.ArrayList
            $matchedEntries = New-Object System.Collections.ArrayList
            foreach ($rawEntry in ($userPathValue -split ';')) {
                $entryText = $rawEntry.Trim()
                if ($entryText -eq '') { continue }
                $expandedEntry = ([Environment]::ExpandEnvironmentVariables($entryText)).TrimEnd('\')
                if ($expandedEntry.Equals($cliNormTarget, [System.StringComparison]::OrdinalIgnoreCase)) {
                    [void]$matchedEntries.Add($entryText)
                } else {
                    [void]$keptEntries.Add($entryText)
                }
            }
            if ($matchedEntries.Count -eq 0) {
                [void]$skipped.Add(@{ category = 'cli-path'; path = 'HKCU:\Environment\Path'; reason = 'not_found' })
            } elseif ($DryRun) {
                [void]$removed.Add(@{ category = 'cli-path'; path = 'HKCU:\Environment\Path'; entries = @($matchedEntries); action = 'dry-run' })
            } else {
                try {
                    [Environment]::SetEnvironmentVariable('Path', ($keptEntries -join ';'), 'User')
                    [void]$removed.Add(@{ category = 'cli-path'; path = 'HKCU:\Environment\Path'; entries = @($matchedEntries); action = 'removed' })
                } catch {
                    [void]$failed.Add(@{ category = 'cli-path'; path = 'HKCU:\Environment\Path'; error = $_.Exception.Message })
                }
            }
        }
    }

    Set-BridgeProgress -Phase 'uninstalling' -Message ($(if ($PurgeData) { "{0}: Removing user data..." } else { "{0}: Preserving user data" }) -f $meta.DisplayName) -AppId $AppId -Step 'removing-data' -Percent 85
    if ($PurgeData) {
        foreach ($d in $dataDirs) {
            & $removeTarget 'data' $d
        }
        & $removeTarget 'bridge-config' (Join-Path $env:LOCALAPPDATA 'Bo-dock-Installer')
    }

    $statusStr = if ($failed.Count -gt 0) { 'partial_error' } elseif ($DryRun) { 'dry-run' } else { 'uninstalled' }
    return @{
        id        = $AppId
        status    = $statusStr
        purgeData = [bool]$PurgeData
        dryRun    = [bool]$DryRun
        processes = @($processes)
        removed   = @($removed)
        skipped   = @($skipped)
        failed    = @($failed)
    }
}

$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add($ListenPrefix)

try {
    $listener.Start()
} catch [System.Net.HttpListenerException] {
    Write-AgentLog -Level 'ERROR' -Message ("Failed to bind {0}: {1}" -f $ListenPrefix, $_.Exception.Message)
    exit 1
}

Write-AgentLog -Level 'OK' -Message ("Windows local installer agent v{0} listening on {1}" -f $AgentVersion, $ListenPrefix)
Write-AgentLog -Level 'INFO' -Message 'Return to https://install.753210.xyz in your browser to continue.'

$shouldExit = $false
$deadline = [DateTime]::UtcNow.AddSeconds($IdleTimeoutSeconds)
$async = $null

try {
    while (-not $shouldExit -and $listener.IsListening) {
        if ($OperationState['shouldExit']) { $shouldExit = $true; break }
        if ([DateTime]::UtcNow -gt $deadline) {
            Write-AgentLog -Level 'WARN' -Message 'Idle timeout reached. Exiting cleanly.'
            break
        }

        if ($null -eq $async) {
            $async = $listener.BeginGetContext($null, $null)
        }
        if (-not $async.AsyncWaitHandle.WaitOne(1000)) {
            continue
        }

        $context = $null
        try {
            $context = $listener.EndGetContext($async)
            $async = $null
        } catch {
            $async = $null
            if (-not $listener.IsListening) { break }
            continue
        }

        $request = $context.Request
        $response = $context.Response
        $method = $request.HttpMethod.ToUpperInvariant()
        $path = $request.Url.AbsolutePath
        $hostHeader = $request.Headers['Host']
        $rawOrigin = $request.Headers['Origin']
        $allowedOrigin = Get-ValidatedOrigin -Origin $rawOrigin

        if (-not (Test-AllowedHostHeader -HostHeader $hostHeader)) {
            Send-JsonResponse -Response $response -StatusCode 403 -Payload @{
                status  = 'error'
                error   = 'forbidden_host'
                message = 'Invalid Host header.'
            }
            continue
        }

        if (-not [string]::IsNullOrWhiteSpace($rawOrigin) -and [string]::IsNullOrEmpty($allowedOrigin)) {
            Send-JsonResponse -Response $response -StatusCode 403 -Payload @{
                status  = 'error'
                error   = 'forbidden_origin'
                message = 'Origin is not allowed.'
            }
            continue
        }

        if ($method -eq 'OPTIONS') {
            Send-NoContentResponse -Response $response -StatusCode 204 -AllowedOrigin $allowedOrigin
            continue
        }

        if ($method -eq 'GET' -and $path -eq '/ping') {
            if (-not [string]::IsNullOrEmpty($allowedOrigin) -and (-not (Confirm-OriginConsent -Origin $allowedOrigin))) {
                Send-JsonResponse -Response $response -StatusCode 403 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'origin_denied'
                    message = 'User denied local installer bridge consent for this origin.'
                }
                continue
            }
            $deadline = [DateTime]::UtcNow.AddSeconds($IdleTimeoutSeconds)
            Send-JsonResponse -Response $response -StatusCode 200 -AllowedOrigin $allowedOrigin -Payload @{
                status  = 'ready'
                os      = 'windows'
                version = $AgentVersion
                consent = 'granted'
            }
            continue
        }

        if ($method -eq 'GET' -and $path -eq '/progress') {
            $deadline = [DateTime]::UtcNow.AddSeconds($IdleTimeoutSeconds)
            Send-JsonResponse -Response $response -StatusCode 200 -AllowedOrigin $allowedOrigin -Payload @{
                status   = 'ok'
                os       = 'windows'
                version  = $AgentVersion
                progress = (Get-BridgeProgress)
            }
            continue
        }

        if ($method -eq 'POST' -and $path -eq '/uninstall') {
            if ([string]::IsNullOrEmpty($allowedOrigin) -and (-not [string]::IsNullOrWhiteSpace($rawOrigin))) {
                Send-JsonResponse -Response $response -StatusCode 403 -Payload @{
                    status  = 'error'
                    error   = 'forbidden_origin'
                    message = 'Origin is not allowed.'
                }
                continue
            }
            if (-not [string]::IsNullOrEmpty($allowedOrigin) -and (-not (Confirm-OriginConsent -Origin $allowedOrigin))) {
                Send-JsonResponse -Response $response -StatusCode 403 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'origin_denied'
                    message = 'User denied local installer bridge consent for this origin.'
                }
                continue
            }
            if ($request.ContentLength64 -le 0 -or $request.ContentLength64 -gt $MaxRequestBytes) {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'invalid_request'
                    message = 'Request body size is out of bounds.'
                }
                continue
            }

            $rawBody = ''
            $reader = [System.IO.StreamReader]::new($request.InputStream, $Utf8NoBom, $false)
            try { $rawBody = $reader.ReadToEnd() } finally { $reader.Dispose() }

            $payload = $null
            try {
                $payload = ConvertFrom-Json -InputObject $rawBody
            } catch {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'invalid_json'
                    message = 'Failed to parse JSON body.'
                }
                continue
            }

            if ($null -eq $payload -or $null -eq $payload.PSObject.Properties['apps']) {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'validation_failed'
                    message = 'Missing apps array in request body.'
                }
                continue
            }

            $appsRaw = @($payload.apps)
            if ($appsRaw.Count -eq 0) {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'validation_failed'
                    message = 'At least one app must be selected.'
                }
                continue
            }

            $purgeData = $false
            if ($null -ne $payload.PSObject.Properties['purgeData']) {
                $purgeData = [bool]$payload.purgeData
            }
            $dryRun = $false
            if ($null -ne $payload.PSObject.Properties['dryRun']) {
                $dryRun = [bool]$payload.dryRun
            }

            $validatedIds = New-Object System.Collections.ArrayList
            $seenIds = @{}
            $validationError = $null
            foreach ($item in $appsRaw) {
                $rawId = ''
                if ($item -is [string]) {
                    $rawId = $item
                } elseif ($null -ne $item -and $null -ne $item.PSObject.Properties['id']) {
                    $rawId = [string]$item.id
                } elseif ($null -ne $item -and $null -ne $item.PSObject.Properties['app']) {
                    $rawId = [string]$item.app
                } else {
                    $validationError = 'Each app entry must be a string or an object with id.'
                    break
                }
                $appId = $rawId.Trim().ToLowerInvariant()
                if (-not $AppCatalog.ContainsKey($appId)) {
                    $validationError = ("Unsupported app id: " + $appId)
                    break
                }
                if ($seenIds.ContainsKey($appId)) {
                    $validationError = ("Duplicate app id: " + $appId)
                    break
                }
                $seenIds[$appId] = $true
                [void]$validatedIds.Add($appId)
            }

            if ($null -ne $validationError) {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'validation_failed'
                    message = $validationError
                }
                continue
            }

            if ($OperationState['active']) {
                Send-JsonResponse -Response $response -StatusCode 409 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'operation_in_progress'
                    message = 'Another install/uninstall operation is already running.'
                }
                continue
            }

            $OperationState['active'] = $true
            $deadline = [DateTime]::UtcNow.AddSeconds($IdleTimeoutSeconds)
            Set-BridgeProgress -Phase 'uninstalling' -Message 'Preparing uninstall...' -AppId $validatedIds[0] -Step 'stopping' -Percent 5

            # Execute uninstall in a background PowerShell runspace so GET /progress stays responsive
            $worker = [PowerShell]::Create()
            $uninstallScriptText = (Get-Command Uninstall-SingleApp).ScriptBlock.ToString()
            $setProgScriptText = (Get-Command Set-BridgeProgress).ScriptBlock.ToString()
            $sendJsonScriptText = (Get-Command Send-JsonResponse).ScriptBlock.ToString()
            $setCorsScriptText = (Get-Command Set-CorsHeaders).ScriptBlock.ToString()
            $writeLogScriptText = (Get-Command Write-AgentLog).ScriptBlock.ToString()
            [void]$worker.AddScript({
                param($AppIds, $PurgeDataFlag, $DryRunFlag, $Resp, $Origin, $Ver, $Catalog, $ProgState, $OpState, $Encoding, $FnUninstall, $FnSetProg, $FnSendJson, $FnSetCors, $FnLog)
                $ProgressState = $ProgState
                $OperationState = $OpState
                $AppCatalog = $Catalog
                $Utf8NoBom = $Encoding
                Invoke-Expression ("function Write-AgentLog { " + $FnLog + " }")
                Invoke-Expression ("function Set-CorsHeaders { " + $FnSetCors + " }")
                Invoke-Expression ("function Send-JsonResponse { " + $FnSendJson + " }")
                Invoke-Expression ("function Set-BridgeProgress { " + $FnSetProg + " }")
                Invoke-Expression ("function Uninstall-SingleApp { " + $FnUninstall + " }")

                $results = New-Object System.Collections.ArrayList
                $hasFailure = $false
                try {
                    foreach ($aid in $AppIds) {
                        $resItem = Uninstall-SingleApp -AppId $aid -PurgeData $PurgeDataFlag -DryRun $DryRunFlag
                        if ($resItem.failed.Count -gt 0) { $hasFailure = $true }
                        [void]$results.Add($resItem)
                    }
                    Set-BridgeProgress -Phase 'done' -Message $(if ($DryRunFlag) { 'Uninstall dry-run complete' } else { 'Uninstall complete' }) -AppId $AppIds[-1] -Step 'done' -Percent 100
                    $code = if ($hasFailure) { 500 } else { 200 }
                    Send-JsonResponse -Response $Resp -StatusCode $code -AllowedOrigin $Origin -Payload @{
                        status    = if ($hasFailure) { 'partial_error' } else { 'ok' }
                        os        = 'windows'
                        version   = $Ver
                        purgeData = [bool]$PurgeDataFlag
                        dryRun    = [bool]$DryRunFlag
                        results   = @($results)
                    }
                    if (-not $DryRunFlag -and -not $hasFailure) {
                        $OpState['shouldExit'] = $true
                    }
                } catch {
                    Set-BridgeProgress -Phase 'error' -Message $_.Exception.Message -Step 'error'
                    Send-JsonResponse -Response $Resp -StatusCode 500 -AllowedOrigin $Origin -Payload @{
                        status  = 'error'
                        os      = 'windows'
                        version = $Ver
                        error   = 'uninstall_failed'
                        message = $_.Exception.Message
                        results = @($results)
                    }
                } finally {
                    $OpState['active'] = $false
                }
            }).AddArgument(@($validatedIds)).AddArgument($purgeData).AddArgument($dryRun).AddArgument($response).AddArgument($allowedOrigin).AddArgument($AgentVersion).AddArgument($AppCatalog).AddArgument($ProgressState).AddArgument($OperationState).AddArgument($Utf8NoBom).AddArgument($uninstallScriptText).AddArgument($setProgScriptText).AddArgument($sendJsonScriptText).AddArgument($setCorsScriptText).AddArgument($writeLogScriptText)
            $null = $worker.BeginInvoke()
            continue
        }

        if ($method -eq 'POST' -and $path -eq '/install') {
            if ([string]::IsNullOrEmpty($allowedOrigin) -and (-not [string]::IsNullOrWhiteSpace($rawOrigin))) {
                Send-JsonResponse -Response $response -StatusCode 403 -Payload @{
                    status  = 'error'
                    error   = 'forbidden_origin'
                    message = 'Origin is not allowed.'
                }
                continue
            }
            if (-not [string]::IsNullOrEmpty($allowedOrigin) -and (-not (Confirm-OriginConsent -Origin $allowedOrigin))) {
                Send-JsonResponse -Response $response -StatusCode 403 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'origin_denied'
                    message = 'User denied local installer bridge consent for this origin.'
                }
                continue
            }

            if ($request.ContentLength64 -le 0 -or $request.ContentLength64 -gt $MaxRequestBytes) {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'invalid_request'
                    message = 'Request body size is out of bounds.'
                }
                continue
            }

            $rawBody = ''
            $reader = [System.IO.StreamReader]::new($request.InputStream, $Utf8NoBom, $false)
            try {
                $rawBody = $reader.ReadToEnd()
            } finally {
                $reader.Dispose()
            }

            $payload = $null
            try {
                $payload = ConvertFrom-Json -InputObject $rawBody
            } catch {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'invalid_json'
                    message = 'Failed to parse JSON body.'
                }
                continue
            }

            if ($null -eq $payload -or $null -eq $payload.PSObject.Properties['apps']) {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'validation_failed'
                    message = 'Missing apps array in request body.'
                }
                continue
            }

            $apps = @($payload.apps)
            if ($apps.Count -eq 0) {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'validation_failed'
                    message = 'At least one app must be selected.'
                }
                continue
            }

            $validatedApps = New-Object System.Collections.ArrayList
            $seenIds = @{}
            $validationError = $null

            foreach ($item in $apps) {
                if ($null -eq $item -or $null -eq $item.PSObject.Properties['id'] -or $null -eq $item.PSObject.Properties['downloadUrl']) {
                    $validationError = 'Each app entry must include id and downloadUrl.'
                    break
                }
                $appId = ([string]$item.id).Trim().ToLowerInvariant()
                $dlUrl = ([string]$item.downloadUrl).Trim()
                if (-not $AppCatalog.ContainsKey($appId)) {
                    $validationError = ("Unsupported app id: " + $appId)
                    break
                }
                if ($seenIds.ContainsKey($appId)) {
                    $validationError = ("Duplicate app id: " + $appId)
                    break
                }
                if (-not (Test-AllowedDownloadUrl -Url $dlUrl)) {
                    $validationError = ("Disallowed download URL for " + $appId)
                    break
                }
                $sha256Val = ''
                if ($null -ne $item.PSObject.Properties['sha256'] -and -not [string]::IsNullOrWhiteSpace([string]$item.sha256)) {
                    $sha256Val = ([string]$item.sha256).Trim().ToLowerInvariant()
                    if ($sha256Val -notmatch '^[0-9a-f]{64}$') {
                        $validationError = ("Invalid sha256 digest for " + $appId)
                        break
                    }
                }
                $seenIds[$appId] = $true
                [void]$validatedApps.Add(@{ id = $appId; downloadUrl = $dlUrl; sha256 = $sha256Val })
            }

            if ($null -ne $validationError) {
                Send-JsonResponse -Response $response -StatusCode 400 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    error   = 'validation_failed'
                    message = $validationError
                }
                continue
            }

            $createDesktop = $true
            $createStartMenu = $true
            $launchAfter = $true
            if ($null -ne $payload.PSObject.Properties['options'] -and $null -ne $payload.options) {
                $opts = $payload.options
                if ($null -ne $opts.PSObject.Properties['createDesktopShortcut']) {
                    $createDesktop = [bool]$opts.createDesktopShortcut
                }
                if ($null -ne $opts.PSObject.Properties['createStartMenuShortcut']) {
                    $createStartMenu = [bool]$opts.createStartMenuShortcut
                }
                if ($null -ne $opts.PSObject.Properties['launchAfterInstall']) {
                    $launchAfter = [bool]$opts.launchAfterInstall
                }
            }

            $results = New-Object System.Collections.ArrayList
            $hasFailure = $false
            foreach ($entry in $validatedApps) {
                try {
                    $resItem = Install-SingleApp `
                        -AppId $entry.id `
                        -DownloadUrl $entry.downloadUrl `
                        -CreateDesktopShortcut $createDesktop `
                        -CreateStartMenuShortcut $createStartMenu `
                        -LaunchAfterInstall $launchAfter `
                        -ExpectedSha256 $entry.sha256
                    [void]$results.Add($resItem)
                } catch {
                    $hasFailure = $true
                    Write-AgentLog -Level 'ERROR' -Message ("Install failed for {0}: {1}" -f $entry.id, $_.Exception.Message)
                    [void]$results.Add(@{
                        id     = $entry.id
                        status = 'failed'
                        error  = $_.Exception.Message
                    })
                }
            }

            if ($hasFailure) {
                Send-JsonResponse -Response $response -StatusCode 500 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'error'
                    os      = 'windows'
                    version = $AgentVersion
                    error   = 'install_failed'
                    message = 'One or more apps failed to install.'
                    results = @($results)
                }
            } else {
                Send-JsonResponse -Response $response -StatusCode 200 -AllowedOrigin $allowedOrigin -Payload @{
                    status  = 'ok'
                    os      = 'windows'
                    version = $AgentVersion
                    results = @($results)
                }
                $shouldExit = $true
            }
            continue
        }

        Send-JsonResponse -Response $response -StatusCode 404 -AllowedOrigin $allowedOrigin -Payload @{
            status  = 'error'
            error   = 'not_found'
            message = 'Endpoint not found.'
        }
    }
} finally {
    if ($shouldExit) {
        Start-Sleep -Milliseconds 250
        Write-AgentLog -Level 'INFO' -Message 'Installation finished. Local agent exiting cleanly.'
    }
    try {
        if ($listener.IsListening) { $listener.Stop() }
    } catch {
        Write-AgentLog -Level 'DEBUG' -Message ("Failed to stop HTTP listener: " + $_.Exception.Message)
    }
    try { $listener.Close() } catch {
        Write-AgentLog -Level 'DEBUG' -Message ("Failed to close HTTP listener: " + $_.Exception.Message)
    }
    try { ([IDisposable]$listener).Dispose() } catch {
        Write-AgentLog -Level 'DEBUG' -Message ("Failed to dispose HTTP listener: " + $_.Exception.Message)
    }
}
