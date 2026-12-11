<#
.SYNOPSIS
    Windows equivalent of GNU Stow + Startup registration for dotfiles.
    Creates native Windows junctions/symlinks from $HOME into this dotfiles clone
    (zero cross-OS WSL links) and optionally registers WezTerm to launch at logon.

    File links must be real symbolic links. Run from PowerShell 7 (pwsh) with
    Developer Mode on, or from an elevated shell. Windows PowerShell 5.1 cannot
    create unprivileged symlinks.

.EXAMPLE
    .\setup-windows.ps1
    .\setup-windows.ps1 -SkipStartupTask
    .\setup-windows.ps1 -UnregisterStartupTask
    .\setup-windows.ps1 -Check
#>
[CmdletBinding()]
param(
    [switch]$SkipStartupTask,
    [switch]$UnregisterStartupTask,
    [switch]$Check
)

$ErrorActionPreference = 'Stop'
$DotfilesRoot = $PSScriptRoot
$TaskName = 'Dotfiles-WezTerm-Workspace'

function Set-DotfileLink {
    param(
        [Parameter(Mandatory)][string]$LinkPath,
        [Parameter(Mandatory)][string]$TargetPath,
        [Parameter(Mandatory)][ValidateSet('Junction', 'FileLink')][string]$Kind
    )

    if (-not (Test-Path -LiteralPath $TargetPath)) {
        Write-Warning "Target does not exist, skipping: $TargetPath"
        return
    }

    $ParentDir = Split-Path -Parent $LinkPath
    if (-not (Test-Path -LiteralPath $ParentDir)) {
        New-Item -ItemType Directory -Path $ParentDir -Force | Out-Null
    }

    if (Test-Path -LiteralPath $LinkPath) {
        $existing = Get-Item -LiteralPath $LinkPath -Force
        if ($existing.LinkType) {
            $currentTarget = ($existing.Target | Select-Object -First 1)
            if ($currentTarget -and ((Resolve-Path -LiteralPath $currentTarget -ErrorAction SilentlyContinue).Path -eq (Resolve-Path -LiteralPath $TargetPath).Path)) {
                Write-Host "[OK] Already linked: $LinkPath -> $TargetPath" -ForegroundColor Green
                return
            }
            Remove-Item -LiteralPath $LinkPath -Force
        } else {
            $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
            $backupPath = "$LinkPath.backup-$timestamp"
            Write-Host "[BACKUP] Moving existing $LinkPath -> $backupPath" -ForegroundColor Yellow
            Move-Item -LiteralPath $LinkPath -Destination $backupPath -Force
        }
    }

    if ($Kind -eq 'Junction') {
        New-Item -ItemType Junction -Path $LinkPath -Target $TargetPath | Out-Null
        Write-Host "[LINKED] (Junction) $LinkPath -> $TargetPath" -ForegroundColor Cyan
    } else {
        # No hard-link fallback: a hard link silently stops tracking the repo
        # once git or an app replaces the file, so failing loudly is better.
        try {
            New-Item -ItemType SymbolicLink -Path $LinkPath -Target $TargetPath -ErrorAction Stop | Out-Null
        } catch {
            throw "Could not create symlink $LinkPath -> $TargetPath. Run from pwsh 7 with Developer Mode on, or from an elevated shell. ($_)"
        }
        Write-Host "[LINKED] (SymbolicLink) $LinkPath -> $TargetPath" -ForegroundColor Cyan
    }
}

function Test-DotfileLink {
    param(
        [Parameter(Mandatory)][string]$LinkPath,
        [Parameter(Mandatory)][string]$TargetPath
    )

    $existing = Get-Item -LiteralPath $LinkPath -Force -ErrorAction SilentlyContinue
    $currentTarget = if ($existing) { $existing.Target | Select-Object -First 1 }
    $resolved = if ($currentTarget) { (Resolve-Path -LiteralPath $currentTarget -ErrorAction SilentlyContinue).Path }

    if (-not $existing) {
        Write-Host "[MISSING] $LinkPath" -ForegroundColor Red
    } elseif (-not $existing.LinkType) {
        Write-Host "[DRIFT] $LinkPath is a regular $(if ($existing.PSIsContainer) { 'directory' } else { 'file' }), not a link" -ForegroundColor Red
    } elseif ($resolved -ne (Resolve-Path -LiteralPath $TargetPath).Path) {
        Write-Host "[WRONG TARGET] $LinkPath -> $currentTarget" -ForegroundColor Red
    } else {
        Write-Host "[OK] ($($existing.LinkType)) $LinkPath" -ForegroundColor Green
        return $true
    }
    return $false
}

$Links = @(
    # Directory junctions (no admin privileges required)
    @{ LinkPath = "$HOME\.config\wezterm";            Target = 'wezterm\.config\wezterm';         Kind = 'Junction' }
    @{ LinkPath = "$env:LOCALAPPDATA\nvim";           Target = 'nvim\.config\nvim';               Kind = 'Junction' }
    @{ LinkPath = "$HOME\.copilot\skills";            Target = 'copilot\.copilot\skills';         Kind = 'Junction' }
    @{ LinkPath = "$HOME\.copilot\hooks";             Target = 'copilot\.copilot\hooks';          Kind = 'Junction' }
    # File symlinks
    @{ LinkPath = "$HOME\.tmux.conf";                 Target = 'tmux\.tmux.conf';                 Kind = 'FileLink' }
    @{ LinkPath = "$HOME\.gitconfig";                 Target = 'git\.gitconfig';                  Kind = 'FileLink' }
    @{ LinkPath = "$HOME\.copilot\mcp-config.json";   Target = 'copilot\.copilot\mcp-config.json'; Kind = 'FileLink' }
    @{ LinkPath = "$HOME\.copilot\settings.json";     Target = 'copilot\.copilot\settings.json';  Kind = 'FileLink' }
)

# Profiles live under Documents, which OneDrive may sync, so they get a loader line
# instead of a symlink. One shared script serves both Windows PowerShell 5.1 and pwsh 7.
$SharedProfile = Join-Path $DotfilesRoot 'powershell\profile.ps1'
$ProfileLoader = "if (Test-Path -LiteralPath '$SharedProfile') { . '$SharedProfile' }"
$Documents = [Environment]::GetFolderPath('MyDocuments')
$HostProfiles = @(
    (Join-Path $Documents 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1')
    (Join-Path $Documents 'PowerShell\Microsoft.PowerShell_profile.ps1')
)

function Test-ProfileLoader {
    param([Parameter(Mandatory)][string]$ProfilePath)
    (Test-Path -LiteralPath $ProfilePath) -and
        (Select-String -LiteralPath $ProfilePath -SimpleMatch $SharedProfile -Quiet)
}

if ($Check) {
    Write-Host "=== Checking Windows Dotfile links against $DotfilesRoot ===" -ForegroundColor Magenta
    $healthy = $true
    foreach ($link in $Links) {
        if (-not (Test-DotfileLink -LinkPath $link.LinkPath -TargetPath (Join-Path $DotfilesRoot $link.Target))) {
            $healthy = $false
        }
    }
    foreach ($hostProfile in $HostProfiles) {
        if (Test-ProfileLoader -ProfilePath $hostProfile) {
            Write-Host "[OK] (Loader) $hostProfile" -ForegroundColor Green
        } else {
            Write-Host "[MISSING LOADER] $hostProfile does not load $SharedProfile" -ForegroundColor Red
            $healthy = $false
        }
    }
    if (-not $healthy) {
        Write-Host "Merge any changes from drifted files into the dotfiles copy, then rerun .\setup-windows.ps1" -ForegroundColor Yellow
        exit 1
    }
    return
}

Write-Host "=== Linking Windows Dotfiles from $DotfilesRoot ===" -ForegroundColor Magenta

foreach ($link in $Links) {
    Set-DotfileLink -LinkPath $link.LinkPath `
                    -TargetPath (Join-Path $DotfilesRoot $link.Target) `
                    -Kind $link.Kind
}

foreach ($hostProfile in $HostProfiles) {
    if (Test-ProfileLoader -ProfilePath $hostProfile) {
        Write-Host "[OK] Profile already loads dotfiles: $hostProfile" -ForegroundColor Green
        continue
    }
    $profileDir = Split-Path -Parent $hostProfile
    if (-not (Test-Path -LiteralPath $profileDir)) {
        New-Item -ItemType Directory -Path $profileDir -Force | Out-Null
    }
    Add-Content -LiteralPath $hostProfile -Value $ProfileLoader
    Write-Host "[PROFILE] Added dotfiles loader to $hostProfile" -ForegroundColor Cyan
}

# Startup Task (Task Scheduler OnLogon -> WezTerm Workspace)
if ($UnregisterStartupTask) {
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Host "[REMOVED] Scheduled Task '$TaskName'" -ForegroundColor Yellow
    } else {
        Write-Host "[INFO] Scheduled Task '$TaskName' is not registered." -ForegroundColor Gray
    }
    return
}

if (-not $SkipStartupTask) {
    $WezTermGui = 'C:\Program Files\WezTerm\wezterm-gui.exe'
    if (-not (Test-Path -LiteralPath $WezTermGui)) {
        $cmd = Get-Command wezterm-gui.exe -ErrorAction SilentlyContinue
        if ($cmd) { $WezTermGui = $cmd.Source }
    }

    if (Test-Path -LiteralPath $WezTermGui) {
        $Action = New-ScheduledTaskAction -Execute $WezTermGui -WorkingDirectory $HOME
        $Trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
        $Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
                                                 -DontStopIfGoingOnBatteries `
                                                 -ExecutionTimeLimit ([TimeSpan]::Zero)
        Register-ScheduledTask -TaskName $TaskName `
                               -Action $Action `
                               -Trigger $Trigger `
                               -Settings $Settings `
                               -Description 'Launches WezTerm multi-OS development workspace defined in dotfiles/wezterm/.config/wezterm/workspaces.json' `
                               -Force | Out-Null
        Write-Host "[TASK] Registered logon task '$TaskName' -> $WezTermGui" -ForegroundColor Green
    } else {
        Write-Warning "wezterm-gui.exe not found; skipped logon task registration."
    }
}

Write-Host "=== Setup Complete ===" -ForegroundColor Magenta
