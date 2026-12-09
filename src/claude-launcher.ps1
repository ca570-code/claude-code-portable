<#
  Claude Code launcher with health checks and fallbacks.

  Resolution order:
    1. Programs\Claude\claude.exe   (symlink -> ~\.local\bin\claude.exe)
    2. ~\.local\bin\claude.exe      (if the symlink is broken)
    3. newest ~\.local\share\claude\versions\<ver>
    4. ~\.local\bin\claude.exe.old.*  (kept on purpose as fail-back)

  Switches (launcher-only; everything else is passed to claude):
    -Terminal  Open in Windows Terminal "Claude Code" profile; falls back to this console.
    -Pause     Keep the window open on error (used by shortcuts).
    -Repair    Recreate the symlink (prompts for admin via UAC).
    -Check     Report what would be launched, then exit.
#>
param(
    [switch]$Terminal,
    [switch]$Pause,
    [switch]$Repair,
    [switch]$Check,
    [Parameter(ValueFromRemainingArguments = $true)] [string[]]$ClaudeArgs
)

$ErrorActionPreference = 'Stop'
$AppDir   = $PSScriptRoot
$Link     = Join-Path $AppDir 'claude.exe'
$BinDir   = Join-Path $env:USERPROFILE '.local\bin'
$Primary  = Join-Path $BinDir 'claude.exe'
$Versions = Join-Path $env:USERPROFILE '.local\share\claude\versions'
$LogFile  = Join-Path $AppDir 'launcher.log'

function Write-Log([string]$Level, [string]$Msg) {
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Level, $Msg
    try {
        if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 512KB) {
            Move-Item $LogFile "$LogFile.1" -Force
        }
        Add-Content -Path $LogFile -Value $line
    } catch { }   # logging must never block launching
    if ($Level -ne 'INFO') {
        $color = if ($Level -eq 'ERROR') { 'Red' } else { 'Yellow' }
        Write-Host "[claude-launcher] $Msg" -ForegroundColor $color
    }
}

function Exit-Launcher([int]$Code) {
    if ($Pause -and $Code -ne 0) { Read-Host 'Press Enter to close' | Out-Null }
    exit $Code
}

function Test-Exe([string]$Path) {
    # A valid candidate exists, is not truncated, and starts with the 'MZ' PE header.
    try {
        if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
        $item = Get-Item -LiteralPath $Path
        if ($item.LinkType -eq 'SymbolicLink') {
            $target = $item.Target | Select-Object -First 1
            if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { return $false }
            $item = Get-Item -LiteralPath $target
        }
        if ($item.Length -lt 64KB) { return $false }
        $fs = [IO.File]::OpenRead($item.FullName)
        try { $b = New-Object byte[] 2; [void]$fs.Read($b, 0, 2) } finally { $fs.Dispose() }
        return ($b[0] -eq 0x4D -and $b[1] -eq 0x5A)
    } catch { return $false }
}

function Get-Candidates {
    $list = [Collections.Generic.List[object]]::new()
    $list.Add([pscustomobject]@{ Name = 'symlink';  Path = $Link })
    $list.Add([pscustomobject]@{ Name = 'primary';  Path = $Primary })
    if (Test-Path $Versions) {
        Get-ChildItem $Versions -File -ErrorAction SilentlyContinue |
            Sort-Object { try { [version]$_.Name } catch { [version]'0.0' } } -Descending |
            ForEach-Object { $list.Add([pscustomobject]@{ Name = "version $($_.Name)"; Path = $_.FullName }) }
    }
    Get-ChildItem $BinDir -Filter 'claude.exe.old.*' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        ForEach-Object { $list.Add([pscustomobject]@{ Name = "fail-back $($_.Name)"; Path = $_.FullName }) }
    return $list
}

function Repair-Link {
    $target = if (Test-Exe $Primary) { $Primary } else {
        (Get-Candidates | Where-Object { $_.Name -ne 'symlink' -and (Test-Exe $_.Path) } | Select-Object -First 1).Path
    }
    if (-not $target) { Write-Log 'ERROR' 'Repair failed: no working claude executable found to link to.'; return $false }
    Write-Log 'WARN' "Recreating symlink -> $target (UAC prompt)"
    $cmd = "Remove-Item -LiteralPath '$Link' -Force -ErrorAction SilentlyContinue; New-Item -ItemType SymbolicLink -Path '$Link' -Target '$target' | Out-Null"
    try {
        $pwsh = (Get-Process -Id $PID).Path
        Start-Process $pwsh -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile', '-Command', $cmd
    } catch {
        Write-Log 'ERROR' "Repair cancelled or failed: $($_.Exception.Message)"
        return $false
    }
    if (Test-Exe $Link) { Write-Log 'INFO' 'Symlink repaired.'; return $true }
    Write-Log 'ERROR' 'Symlink still not working after repair.'
    return $false
}

# --- Windows Terminal hand-off --------------------------------------------------
if ($Terminal) {
    $wt = Get-Command wt.exe -ErrorAction SilentlyContinue
    if ($wt) {
        try {
            Start-Process $wt.Source -ArgumentList '-p', '"Claude Code"' -ErrorAction Stop
            exit 0
        } catch {
            Write-Log 'WARN' "Windows Terminal failed to start ($($_.Exception.Message)); using this console."
        }
    } else {
        Write-Log 'WARN' 'Windows Terminal not found; using this console.'
    }
    $Pause = $true
}

# --- Repair mode -----------------------------------------------------------------
if ($Repair) { Exit-Launcher ([int](-not (Repair-Link))) }

# --- Resolve executable ----------------------------------------------------------
$chosen = $null
foreach ($c in Get-Candidates) {
    if (Test-Exe $c.Path) { $chosen = $c; break }
    if ($c.Name -eq 'symlink') {
        Write-Log 'WARN' "Symlink $Link is missing or broken. Run 'claude-safe -Repair' to fix it."
    }
}

if (-not $chosen) {
    Write-Log 'ERROR' 'No working Claude Code executable found.'
    Write-Host '  Reinstall with:  irm https://claude.ai/install.ps1 | iex' -ForegroundColor Yellow
    Write-Host "  Then run:        claude-safe -Repair" -ForegroundColor Yellow
    Exit-Launcher 2
}

if ($chosen.Name -like 'fail-back*') {
    Write-Log 'WARN' "Running fail-back copy: $($chosen.Path)"
} elseif ($chosen.Name -ne 'symlink') {
    Write-Log 'WARN' "Running $($chosen.Name): $($chosen.Path)"
}

if ($Check) {
    Write-Host "Would launch: $($chosen.Name) -> $($chosen.Path)"
    exit 0
}

# --- Launch ---------------------------------------------------------------------
# CreateProcess (UseShellExecute=false) runs any PE file regardless of extension,
# which is what lets the extension-less version files and .old fail-back work.
try {
    $psi = [Diagnostics.ProcessStartInfo]::new($chosen.Path)
    $psi.UseShellExecute = $false
    if ($null -ne $psi.PSObject.Properties['ArgumentList']) {
        foreach ($a in $ClaudeArgs) { $psi.ArgumentList.Add($a) }
    } else {
        # Windows PowerShell 5.1 (.NET Framework) has no ArgumentList: quote manually.
        $psi.Arguments = ($ClaudeArgs | ForEach-Object {
            if ($_ -match '[\s"]') { '"' + ($_ -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' } else { $_ }
        }) -join ' '
    }
    $p = [Diagnostics.Process]::Start($psi)
    $p.WaitForExit()
    $code = $p.ExitCode
} catch {
    Write-Log 'ERROR' "Failed to start $($chosen.Path): $($_.Exception.Message)"
    Exit-Launcher 3
}

if ($code -ne 0) { Write-Log 'INFO' "claude exited with code $code" }
Exit-Launcher $code
