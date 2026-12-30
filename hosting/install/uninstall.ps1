#Requires -Version 5.1
<#
.SYNOPSIS
    Bodock / Codock Studio Windows Uninstaller CLI (No Admin Required).
.DESCRIPTION
    Safely uninstalls Bodock and/or Codock Studio from %LOCALAPPDATA%\Programs.
    By default, user data is preserved. Pass -PurgeData to also remove user data
    and installer bridge configuration. Pass -DryRun to preview without modifying anything.
#>
param(
    [ValidateSet('bodock', 'codock', 'all')]
    [string]$App = 'all',
    [switch]$PurgeData = $false,
    [switch]$DryRun = $false,
    [switch]$Yes = $false,
    [switch]$Json = $false,
    [string]$RootOverride = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$UninstallerVersion = '1.0.0'

function Get-BaseLocalAppData {
    if (-not [string]::IsNullOrWhiteSpace($RootOverride)) {
        return (Join-Path $RootOverride 'LocalAppData')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:UNINSTALL_PS1_ROOT)) {
        return (Join-Path $env:UNINSTALL_PS1_ROOT 'LocalAppData')
    }
    return $env:LOCALAPPDATA
}

function Get-BaseAppData {
    if (-not [string]::IsNullOrWhiteSpace($RootOverride)) {
        return (Join-Path $RootOverride 'AppData')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:UNINSTALL_PS1_ROOT)) {
        return (Join-Path $env:UNINSTALL_PS1_ROOT 'AppData')
    }
    return $env:APPDATA
}

function Get-DesktopDir {
    if (-not [string]::IsNullOrWhiteSpace($RootOverride)) {
        return (Join-Path $RootOverride 'Desktop')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:UNINSTALL_PS1_ROOT)) {
        return (Join-Path $env:UNINSTALL_PS1_ROOT 'Desktop')
    }
    return [Environment]::GetFolderPath('DesktopDirectory')
}

function Get-StartMenuProgramsDir {
    if (-not [string]::IsNullOrWhiteSpace($RootOverride)) {
        return (Join-Path $RootOverride 'StartMenuPrograms')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:UNINSTALL_PS1_ROOT)) {
        return (Join-Path $env:UNINSTALL_PS1_ROOT 'StartMenuPrograms')
    }
    return (Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs')
}

function Get-UserHomeDir {
    if (-not [string]::IsNullOrWhiteSpace($RootOverride)) {
        return (Join-Path $RootOverride 'UserProfile')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:UNINSTALL_PS1_ROOT)) {
        return (Join-Path $env:UNINSTALL_PS1_ROOT 'UserProfile')
    }
    return $env:USERPROFILE
}

function Get-CodockCliBinDir {
    return (Join-Path (Get-UserHomeDir) '.codock\bin')
}

function Test-CodockManagedWrapper {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $text = [System.IO.File]::ReadAllText($Path)
        return ($text.IndexOf('codock-cli-wrapper (managed by Bodock installer)', [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
    } catch {
        return $false
    }
}

$LocalAppDataDir = Get-BaseLocalAppData
$AppDataDir = Get-BaseAppData
$DesktopDir = Get-DesktopDir
$StartMenuDir = Get-StartMenuProgramsDir
$ProgramsDir = Join-Path $LocalAppDataDir 'Programs'
$BridgeConfigDir = Join-Path $LocalAppDataDir 'Bo-dock-Installer'

# Catalog matches install.ps1 $AppCatalog.InstallDir
$AppSpecs = @{
    'bodock' = @{
        Id                = 'bodock'
        DisplayName       = 'Bodock'
        InstallDir        = (Join-Path $ProgramsDir 'Bo-dock')
        ShortcutNames     = @('Bodock.lnk', 'Bo-dock.lnk', 'Bo-dock (Legacy).lnk')
        ProcessNames      = @('launcher3_app', 'Bo-dock', 'bodock', 'bodock_class', 'bodock_cef_helper')
        RegistryPatterns  = @('Bo-dock', 'Bodock')
        # Verified in code:
        #   %LOCALAPPDATA%\Bodock (remote_wallpaper_service.dart, desktop_system_apps_service.dart)
        #   %LOCALAPPDATA%\Bo-dock-Installer (install.ps1 trusted-origins.json)
        # Candidate / needs verification:
        #   %APPDATA%\Bo-dock, %APPDATA%\bodock, %LOCALAPPDATA%\Bo-dock
        DataDirs          = @(
            (Join-Path $LocalAppDataDir 'Bodock'),
            (Join-Path $LocalAppDataDir 'Bo-dock'),
            (Join-Path $AppDataDir 'Bo-dock'),
            (Join-Path $AppDataDir 'bodock')
        )
    }
    'codock' = @{
        Id                = 'codock'
        DisplayName       = 'Codock Studio'
        InstallDir        = (Join-Path $ProgramsDir 'Codock Studio')
        ShortcutNames     = @('Codock Studio.lnk', 'Codock.lnk')
        ProcessNames      = @('Codock Studio', 'Codock', 'codock')
        RegistryPatterns  = @('Codock Studio', 'Codock')
        # Candidate Electron/Chromium userData dirs (needs verification in Codock repo)
        DataDirs          = @(
            (Join-Path $AppDataDir 'Codock Studio'),
            (Join-Path $AppDataDir 'codock-studio'),
            (Join-Path $LocalAppDataDir 'Codock Studio')
        )
    }
}

function Write-UiLog {
    param(
        [Parameter(Mandatory)][string]$Level,
        [Parameter(Mandatory)][string]$Message
    )
    if ($Json) { return }
    $color = 'Gray'
    if ($Level -eq 'OK') { $color = 'Green' }
    elseif ($Level -eq 'WARN') { $color = 'Yellow' }
    elseif ($Level -eq 'ERROR') { $color = 'Red' }
    elseif ($Level -eq 'INFO') { $color = 'Cyan' }
    elseif ($Level -eq 'DRY-RUN') { $color = 'Magenta' }
    Write-Host ("[{0}] {1}" -f $Level, $Message) -ForegroundColor $color
}

function Format-ByteSize {
    param([long]$Bytes)
    if ($Bytes -ge 1GB) { return ("{0:N2} GB" -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ("{0:N2} MB" -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ("{0:N1} KB" -f ($Bytes / 1KB)) }
    return ("{0} B" -f $Bytes)
}

function Get-PathSizeBytes {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [long]0 }
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if (-not $item.PSIsContainer) {
            return [long]$item.Length
        }
        $sum = [long]0
        foreach ($f in @(Get-ChildItem -LiteralPath $Path -File -Recurse -Force -ErrorAction SilentlyContinue)) {
            $sum += [long]$f.Length
        }
        return $sum
    } catch {
        return [long]0
    }
}

function Find-TargetProcesses {
    param(
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string[]]$ProcessNames
    )
    $found = New-Object System.Collections.ArrayList
    if (-not (Test-Path -LiteralPath $InstallDir)) {
        return @()
    }
    $normRoot = ([System.IO.Path]::GetFullPath($InstallDir)).TrimEnd('\') + '\'
    foreach ($procName in $ProcessNames) {
        foreach ($proc in @(Get-Process -Name $procName -ErrorAction SilentlyContinue)) {
            try {
                $exePath = $proc.MainModule.FileName
                if ($exePath -and $exePath.StartsWith($normRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                    [void]$found.Add(@{
                        id      = $proc.Id
                        name    = $proc.ProcessName
                        path    = $exePath
                        process = $proc
                    })
                }
            } catch {
                # Access denied or process already exited; skip safely.
            }
        }
    }
    return @($found)
}

function Stop-TargetProcesses {
    param(
        [Parameter(Mandatory)][array]$Processes,
        [bool]$IsDryRun
    )
    $out = New-Object System.Collections.ArrayList
    foreach ($entry in $Processes) {
        if ($IsDryRun) {
            Write-UiLog -Level 'DRY-RUN' -Message ("Would stop process {0} (PID {1}) -> {2}" -f $entry.name, $entry.id, $entry.path)
            [void]$out.Add(@{
                id     = $entry.id
                name   = $entry.name
                path   = $entry.path
                action = 'dry-run'
                status = 'would_stop'
                error  = $null
            })
            continue
        }
        $proc = $entry.process
        try {
            Write-UiLog -Level 'INFO' -Message ("Stopping process {0} (PID {1})..." -f $entry.name, $entry.id)
            if (-not $proc.HasExited) {
                try {
                    if ($proc.CloseMainWindow()) {
                        $null = $proc.WaitForExit(3000)
                    }
                } catch {
                    Write-Verbose ("Stop-TargetProcesses: graceful close failed for {0} (PID {1}): {2}" -f $entry.name, $entry.id, $_.Exception.Message)
                }
            }
            if (-not $proc.HasExited) {
                Stop-Process -Id $proc.Id -Force -ErrorAction Stop
                $null = $proc.WaitForExit(2000)
            }
            [void]$out.Add(@{
                id     = $entry.id
                name   = $entry.name
                path   = $entry.path
                action = 'stopped'
                status = 'ok'
                error  = $null
            })
        } catch {
            Write-UiLog -Level 'WARN' -Message ("Failed to stop process {0} (PID {1}): {2}" -f $entry.name, $entry.id, $_.Exception.Message)
            [void]$out.Add(@{
                id     = $entry.id
                name   = $entry.name
                path   = $entry.path
                action = 'stop_failed'
                status = 'failed'
                error  = $_.Exception.Message
            })
        }
    }
    return @($out)
}

function Find-HkcuUninstallKeys {
    param([Parameter(Mandatory)][string[]]$Patterns)
    if (-not [string]::IsNullOrWhiteSpace($RootOverride) -or -not [string]::IsNullOrWhiteSpace($env:UNINSTALL_PS1_ROOT)) {
        return @()
    }
    $regRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
    if (-not (Test-Path -LiteralPath $regRoot)) { return @() }
    $matches = New-Object System.Collections.ArrayList
    foreach ($sub in @(Get-ChildItem -LiteralPath $regRoot -ErrorAction SilentlyContinue)) {
        try {
            $props = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
            $disp = ''
            if ($null -ne $props -and $null -ne $props.PSObject.Properties['DisplayName']) {
                $disp = [string]$props.DisplayName
            }
            $keyName = $sub.PSChildName
            foreach ($pat in $Patterns) {
                if (($disp -and $disp.IndexOf($pat, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) -or
                    ($keyName -and $keyName.IndexOf($pat, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)) {
                    [void]$matches.Add($sub.PSPath)
                    break
                }
            }
        } catch {
            Write-Verbose ("Find-HkcuUninstallKeys: skipping registry key {0} after read error: {1}" -f $sub.PSPath, $_.Exception.Message)
        }
    }
    return @($matches)
}

function Test-IsInteractiveTty {
    try {
        return ([Environment]::UserInteractive -and (-not [Console]::IsInputRedirected))
    } catch {
        return $false
    }
}

$targetIds = if ($App -eq 'all') { @('bodock', 'codock') } else { @($App) }

# Build complete removal plan up front
$planItems = New-Object System.Collections.ArrayList
$seenPaths = @{}

function Add-PlanItem {
    param(
        [string]$AppId,
        [string]$Category,
        [string]$Path,
        [string]$Kind = 'fs'
    )
    $normKey = ($Kind + '|' + $Path.ToLowerInvariant())
    if ($seenPaths.ContainsKey($normKey)) { return }
    $seenPaths[$normKey] = $true

    $exists = if ($Kind -eq 'registry') { Test-Path -LiteralPath $Path } else { Test-Path -LiteralPath $Path }
    $sizeBytes = if ($Kind -eq 'fs' -and $exists) { Get-PathSizeBytes -Path $Path } else { [long]0 }
    [void]$planItems.Add(@{
        appId     = $AppId
        category  = $Category
        kind      = $Kind
        path      = $Path
        exists    = $exists
        sizeBytes = $sizeBytes
    })
}

$plannedProcs = @{}
$cliUnmanagedWrappers = New-Object System.Collections.ArrayList
foreach ($id in $targetIds) {
    $spec = $AppSpecs[$id]
    $plannedProcs[$id] = @(Find-TargetProcesses -InstallDir $spec.InstallDir -ProcessNames $spec.ProcessNames)

    # Shortcuts
    foreach ($lnk in $spec.ShortcutNames) {
        Add-PlanItem -AppId $id -Category 'shortcut' -Path (Join-Path $DesktopDir $lnk)
        Add-PlanItem -AppId $id -Category 'shortcut' -Path (Join-Path $StartMenuDir $lnk)
    }

    # App directory
    Add-PlanItem -AppId $id -Category 'app' -Path $spec.InstallDir

    # Codock CLI hook: only wrappers generated by the Bodock installer (~/.codock/bin/codock.cmd, codock.ps1)
    if ($id -eq 'codock') {
        $cliBinDir = Get-CodockCliBinDir
        foreach ($wrapperName in @('codock.cmd', 'codock.ps1')) {
            $wrapperPath = Join-Path $cliBinDir $wrapperName
            if (-not (Test-Path -LiteralPath $wrapperPath)) {
                Add-PlanItem -AppId $id -Category 'cli-wrapper' -Path $wrapperPath
                continue
            }
            if (Test-CodockManagedWrapper -Path $wrapperPath) {
                Add-PlanItem -AppId $id -Category 'cli-wrapper' -Path $wrapperPath
            } else {
                Write-UiLog -Level 'WARN' -Message ("Skipping unrecognized file, not installed by the Bodock installer: " + $wrapperPath)
                [void]$cliUnmanagedWrappers.Add($wrapperPath)
            }
        }
    }

    # HKCU Uninstall registry entries (if any)
    foreach ($regPath in @(Find-HkcuUninstallKeys -Patterns $spec.RegistryPatterns)) {
        Add-PlanItem -AppId $id -Category 'registry' -Path $regPath -Kind 'registry'
    }

    # User data (only when -PurgeData is explicitly passed)
    if ($PurgeData) {
        foreach ($d in $spec.DataDirs) {
            Add-PlanItem -AppId $id -Category 'data' -Path $d
        }
    }
}

# Bridge config (%LOCALAPPDATA%\Bo-dock-Installer) -- remove on -App all or -PurgeData
if ($App -eq 'all' -or $PurgeData) {
    Add-PlanItem -AppId 'shared' -Category 'bridge-config' -Path $BridgeConfigDir
}

# Show summary & prompt when interactive
$existingItems = @($planItems | Where-Object { $_.exists })
$totalBytes = [long]0
foreach ($it in $existingItems) { $totalBytes += [long]$it.sizeBytes }

if (-not $DryRun -and -not $Yes) {
    if (-not (Test-IsInteractiveTty)) {
        $errMsg = 'Non-interactive mode requires -Yes (or use -DryRun to preview).'
        if ($Json) {
            Write-Output (ConvertTo-Json -InputObject @{
                status  = 'error'
                error   = 'confirmation_required'
                message = $errMsg
            } -Compress)
        } else {
            Write-UiLog -Level 'ERROR' -Message $errMsg
        }
        exit 1
    }

    Write-UiLog -Level 'INFO' -Message ("Apps selected: {0} | Purge user data: {1}" -f ($targetIds -join ', '), $PurgeData)
    Write-UiLog -Level 'INFO' -Message ("Found {0} existing target(s), total size {1}." -f $existingItems.Count, (Format-ByteSize -Bytes $totalBytes))
    foreach ($it in $existingItems) {
        Write-Host ("  - [{0}] {1} ({2})" -f $it.category, $it.path, (Format-ByteSize -Bytes $it.sizeBytes))
    }
    if (-not $PurgeData) {
        Write-UiLog -Level 'INFO' -Message 'User data will be PRESERVED. Pass -PurgeData to delete user data as well.'
    } else {
        Write-UiLog -Level 'WARN' -Message 'WARNING: -PurgeData is enabled. User data directories will be permanently deleted.'
    }
    $answer = Read-Host 'Proceed with uninstall? [y/N]'
    if ($answer -notin @('y', 'Y', 'yes', 'YES')) {
        Write-UiLog -Level 'WARN' -Message 'Uninstall cancelled by user.'
        exit 1
    }
}

# Execute (or DryRun)
$processResults = New-Object System.Collections.ArrayList
foreach ($id in $targetIds) {
    $resProcs = @(Stop-TargetProcesses -Processes $plannedProcs[$id] -IsDryRun:$DryRun)
    foreach ($rp in $resProcs) { [void]$processResults.Add($rp) }
}

$removed = New-Object System.Collections.ArrayList
$skipped = New-Object System.Collections.ArrayList
$failed = New-Object System.Collections.ArrayList

# Files in ~/.codock/bin that do not carry the installer marker are reported, never deleted.
foreach ($unmanagedPath in $cliUnmanagedWrappers) {
    [void]$skipped.Add(@{
        appId    = 'codock'
        category = 'cli-wrapper'
        path     = $unmanagedPath
        reason   = 'not_managed_by_installer'
    })
}

foreach ($item in $planItems) {
    if (-not $item.exists) {
        [void]$skipped.Add(@{
            appId    = $item.appId
            category = $item.category
            path     = $item.path
            reason   = 'not_found'
        })
        continue
    }

    if ($DryRun) {
        $sizeLabel = Format-ByteSize -Bytes $item.sizeBytes
        Write-UiLog -Level 'DRY-RUN' -Message ("[{0}] {1} ({2})" -f $item.category, $item.path, $sizeLabel)
        [void]$removed.Add(@{
            appId     = $item.appId
            category  = $item.category
            path      = $item.path
            sizeBytes = $item.sizeBytes
            action    = 'dry-run'
        })
        continue
    }

    try {
        if ($item.kind -eq 'registry') {
            Remove-Item -LiteralPath $item.path -Recurse -Force -ErrorAction Stop
        } else {
            Remove-Item -LiteralPath $item.path -Recurse -Force -ErrorAction Stop
        }
        Write-UiLog -Level 'OK' -Message ("Removed [{0}] {1}" -f $item.category, $item.path)
        [void]$removed.Add(@{
            appId     = $item.appId
            category  = $item.category
            path      = $item.path
            sizeBytes = $item.sizeBytes
            action    = 'removed'
        })
    } catch {
        Write-UiLog -Level 'ERROR' -Message ("Failed to remove [{0}] {1}: {2}" -f $item.category, $item.path, $_.Exception.Message)
        [void]$failed.Add(@{
            appId    = $item.appId
            category = $item.category
            path     = $item.path
            error    = $_.Exception.Message
        })
    }
}

# Codock CLI hook: remove only the HKCU user PATH entry that resolves to ~/.codock/bin
if ($targetIds -contains 'codock') {
    $cliBinDir = Get-CodockCliBinDir
    $isolatedRoot = (-not [string]::IsNullOrWhiteSpace($RootOverride)) -or (-not [string]::IsNullOrWhiteSpace($env:UNINSTALL_PS1_ROOT))
    if ($isolatedRoot) {
        [void]$skipped.Add(@{
            appId    = 'codock'
            category = 'cli-path'
            path     = 'HKCU:\Environment\Path'
            reason   = 'isolated_root'
        })
    } else {
        $cliNormTarget = ([Environment]::ExpandEnvironmentVariables($cliBinDir)).TrimEnd('\')
        $userPathValue = [Environment]::GetEnvironmentVariable('Path', 'User')
        if ([string]::IsNullOrEmpty($userPathValue)) {
            [void]$skipped.Add(@{
                appId    = 'codock'
                category = 'cli-path'
                path     = 'HKCU:\Environment\Path'
                reason   = 'not_found'
            })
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
                [void]$skipped.Add(@{
                    appId    = 'codock'
                    category = 'cli-path'
                    path     = 'HKCU:\Environment\Path'
                    reason   = 'not_found'
                })
            } elseif ($DryRun) {
                Write-UiLog -Level 'DRY-RUN' -Message ("[cli-path] HKCU:\Environment\Path entry: {0}" -f ($matchedEntries -join ', '))
                [void]$removed.Add(@{
                    appId    = 'codock'
                    category = 'cli-path'
                    path     = 'HKCU:\Environment\Path'
                    entries  = @($matchedEntries)
                    action   = 'dry-run'
                })
            } else {
                try {
                    [Environment]::SetEnvironmentVariable('Path', ($keptEntries -join ';'), 'User')
                    Write-UiLog -Level 'OK' -Message ("Removed [cli-path] HKCU:\Environment\Path entry: {0}" -f ($matchedEntries -join ', '))
                    [void]$removed.Add(@{
                        appId    = 'codock'
                        category = 'cli-path'
                        path     = 'HKCU:\Environment\Path'
                        entries  = @($matchedEntries)
                        action   = 'removed'
                    })
                } catch {
                    Write-UiLog -Level 'ERROR' -Message ("Failed to remove [cli-path] HKCU:\Environment\Path: {0}" -f $_.Exception.Message)
                    [void]$failed.Add(@{
                        appId    = 'codock'
                        category = 'cli-path'
                        path     = 'HKCU:\Environment\Path'
                        error    = $_.Exception.Message
                    })
                }
            }
        }
    }
    # Remove the wrapper bin directory only when it became empty; ~/.codock itself is never removed.
    if (-not $DryRun -and (Test-Path -LiteralPath $cliBinDir)) {
        $remainingCli = @(Get-ChildItem -LiteralPath $cliBinDir -Force -ErrorAction SilentlyContinue)
        if ($remainingCli.Count -eq 0) {
            try {
                Remove-Item -LiteralPath $cliBinDir -Force -ErrorAction Stop
            } catch {
                Write-UiLog -Level 'WARN' -Message ("Could not remove empty codock CLI bin directory: {0}" -f $_.Exception.Message)
            }
        }
    }
}

$hasFailure = ($failed.Count -gt 0)
$summaryPayload = @{
    status      = if ($hasFailure) { 'partial_error' } else { 'ok' }
    os          = 'windows'
    version     = $UninstallerVersion
    apps        = @($targetIds)
    purgeData   = [bool]$PurgeData
    dryRun      = [bool]$DryRun
    totalBytes  = $totalBytes
    processes   = @($processResults)
    removed     = @($removed)
    skipped     = @($skipped)
    failed      = @($failed)
}

if ($Json) {
    Write-Output (ConvertTo-Json -InputObject $summaryPayload -Depth 6)
} else {
    $modeLabel = if ($DryRun) { 'DRY-RUN complete (no changes made)' } else { 'Uninstall complete' }
    Write-UiLog -Level (if ($hasFailure) { 'WARN' } else { 'OK' }) -Message (
        "{0}: {1} target(s) {2}, {3} skipped, {4} failed (total {5})." -f `
            $modeLabel,
            $removed.Count,
            (if ($DryRun) { 'planned' } else { 'removed' }),
            $skipped.Count,
            $failed.Count,
            (Format-ByteSize -Bytes $totalBytes)
    )
}

if ($hasFailure) {
    exit 1
}
exit 0
