<#
.SYNOPSIS
  Installs Claude Code as a "portable program" under %LOCALAPPDATA%\Programs\Claude.

.DESCRIPTION
  - Symlinks <InstallDir>\claude.exe to the native install (~\.local\bin\claude.exe),
    so Claude Code's own auto-updater keeps it current.
  - Copies the fail-back launcher (claude-launcher.ps1 + claude-safe.cmd).
  - Adds <InstallDir> to the user PATH.
  - Adds a "Claude Code" Windows Terminal profile (fragment) and Start Menu shortcut.

  Safe to re-run: every step checks current state first.
  Creating a symlink needs Developer Mode or admin; the script asks for UAC only if needed.

.EXAMPLE
  pwsh -File src\install.ps1
.EXAMPLE
  pwsh -File src\install.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\Claude'),
    [string]$Target     = (Join-Path $env:USERPROFILE '.local\bin\claude.exe'),
    [switch]$NoShortcut,
    [switch]$NoTerminalProfile,
    [switch]$NoPath,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$Src          = $PSScriptRoot
$Link         = Join-Path $InstallDir 'claude.exe'
$LauncherName = 'claude-launcher.ps1'
$FragmentDir  = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\ClaudeCode'
$Fragment     = Join-Path $FragmentDir 'claude-code.json'
$Shortcut     = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Claude Code.lnk'
$script:Failures = 0

function Step([string]$Name, [scriptblock]$Action) {
    try { & $Action; Write-Host "  [ok]   $Name" -ForegroundColor Green }
    catch { $script:Failures++; Write-Host "  [fail] ${Name}: $($_.Exception.Message)" -ForegroundColor Red }
}

function Get-PwshPath {
    $p = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    if ($p) { return $p.Source }
    return (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
}

function Get-UserPath { [Environment]::GetEnvironmentVariable('Path', 'User') }

# ------------------------------------------------------------------ uninstall
if ($Uninstall) {
    Write-Host "Uninstalling from $InstallDir"
    Step 'Remove Start Menu shortcut' { Remove-Item -LiteralPath $Shortcut -Force -ErrorAction SilentlyContinue }
    Step 'Remove Windows Terminal profile' {
        Remove-Item -LiteralPath $Fragment -Force -ErrorAction SilentlyContinue
        if ((Test-Path $FragmentDir) -and -not (Get-ChildItem $FragmentDir)) { Remove-Item -LiteralPath $FragmentDir }
    }
    Step 'Remove PATH entry' {
        $parts = (Get-UserPath) -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ne $InstallDir.TrimEnd('\') }
        [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
    }
    Step 'Remove installed files' {
        # Only files this script created; never a recursive delete. The symlink is
        # removed as a link: the real claude.exe it points to is untouched.
        foreach ($f in 'claude.exe', $LauncherName, 'claude-safe.cmd', 'launcher.log', 'launcher.log.1') {
            Remove-Item -LiteralPath (Join-Path $InstallDir $f) -Force -ErrorAction SilentlyContinue
        }
        if ((Test-Path $InstallDir) -and -not (Get-ChildItem $InstallDir -Force)) { Remove-Item -LiteralPath $InstallDir }
    }
    exit $script:Failures
}

# ------------------------------------------------------------------ preflight
if (-not (Test-Path -LiteralPath $Target -PathType Leaf)) {
    Write-Host "Claude Code was not found at $Target" -ForegroundColor Red
    Write-Host 'Install it first:  irm https://claude.ai/install.ps1 | iex' -ForegroundColor Yellow
    exit 1
}
foreach ($f in $LauncherName, 'claude-safe.cmd') {
    if (-not (Test-Path (Join-Path $Src $f))) { Write-Host "Missing $f next to install.ps1" -ForegroundColor Red; exit 1 }
}

Write-Host "Installing to $InstallDir"

Step 'Create install folder' { New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null }

Step 'Copy launcher' {
    Copy-Item (Join-Path $Src $LauncherName) $InstallDir -Force
    Copy-Item (Join-Path $Src 'claude-safe.cmd') $InstallDir -Force
}

Step "Symlink claude.exe -> $Target" {
    $existing = Get-Item -LiteralPath $Link -Force -ErrorAction SilentlyContinue
    if ($existing -and $existing.LinkType -eq 'SymbolicLink' -and ($existing.Target | Select-Object -First 1) -eq $Target) { return }
    if ($existing) { Remove-Item -LiteralPath $Link -Force }
    try {
        New-Item -ItemType SymbolicLink -Path $Link -Target $Target | Out-Null   # works with Developer Mode
    } catch {
        Write-Host '         Symlinks need admin here; approve the UAC prompt.' -ForegroundColor Yellow
        $cmd = "New-Item -ItemType SymbolicLink -Path '$Link' -Target '$Target' | Out-Null"
        Start-Process (Get-PwshPath) -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile', '-Command', $cmd
    }
    if (-not (Test-Path -LiteralPath $Link)) {
        throw "symlink not created; 'claude-safe' still works through its fallbacks. Retry with: claude-safe -Repair"
    }
}

if (-not $NoPath) { Step 'Add install folder to user PATH' {
    $current = Get-UserPath
    if (($current -split ';' | ForEach-Object { $_.TrimEnd('\') }) -notcontains $InstallDir.TrimEnd('\')) {
        [Environment]::SetEnvironmentVariable('Path', "$InstallDir;$current", 'User')
    }
} }

$launcherPath = Join-Path $InstallDir $LauncherName
$pwsh = Get-PwshPath

if (-not $NoTerminalProfile) {
    Step 'Windows Terminal profile "Claude Code"' {
        New-Item -ItemType Directory -Force -Path $FragmentDir | Out-Null
        @{ profiles = @(@{
            name              = 'Claude Code'
            commandline       = "`"$pwsh`" -NoProfile -ExecutionPolicy Bypass -File `"$launcherPath`" -Pause"
            startingDirectory = '%USERPROFILE%'
            icon              = $Target
            tabTitle          = 'Claude Code'
        }) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Fragment -Encoding utf8
    }
}

if (-not $NoShortcut) {
    Step 'Start Menu shortcut' {
        $s = (New-Object -ComObject WScript.Shell).CreateShortcut($Shortcut)
        $s.TargetPath       = $pwsh
        $s.Arguments        = "-NoProfile -ExecutionPolicy Bypass -File `"$launcherPath`" -Terminal"
        $s.WorkingDirectory = $env:USERPROFILE
        $s.IconLocation     = "$Target,0"
        $s.WindowStyle      = 7   # minimized: only visible if it falls back to a console
        $s.Description      = 'Claude Code'
        $s.Save()
    }
}

Step 'Verify' {
    $out = & (Join-Path $InstallDir 'claude-safe.cmd') -Check 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw $out.Trim() }
    Write-Host "         $($out.Trim())"
}

if ($script:Failures) { Write-Host "$($script:Failures) step(s) failed." -ForegroundColor Red }
else { Write-Host 'Done. Open a new terminal and run: claude' -ForegroundColor Green }
exit $script:Failures
