<#
  Dependency-free test suite for claude-launcher.ps1.

  Each case builds a sandbox "home" (USERPROFILE) and app folder, using copies of
  cmd.exe as stand-in claude executables, then runs the launcher under both
  PowerShell 7 (pwsh) and Windows PowerShell 5.1 when available.

  Run:  pwsh -NoProfile -File tests\run-tests.ps1
#>
$ErrorActionPreference = 'Stop'
$Root     = Split-Path $PSScriptRoot -Parent
$Launcher = Join-Path $Root 'src\claude-launcher.ps1'
$FakeExe  = Join-Path $env:SystemRoot 'System32\cmd.exe'
$Work     = Join-Path ([IO.Path]::GetTempPath()) ("ccp-tests-" + [guid]::NewGuid().ToString('N').Substring(0, 8))

$Shells = @()
if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { $Shells += 'pwsh.exe' }
if (Get-Command powershell.exe -ErrorAction SilentlyContinue) { $Shells += 'powershell.exe' }
if (-not $Shells) { throw 'No PowerShell found to run tests with.' }

$script:Passed = 0; $script:Failed = 0

function New-Sandbox([string]$Name) {
    $dir = Join-Path $Work $Name
    $app = Join-Path $dir 'app'
    $home_ = Join-Path $dir 'home'
    New-Item -ItemType Directory -Force -Path $app, (Join-Path $home_ '.local\bin') | Out-Null
    Copy-Item $Launcher $app
    [pscustomobject]@{ App = $app; Home = $home_; Bin = (Join-Path $home_ '.local\bin');
                       Versions = (Join-Path $home_ '.local\share\claude\versions') }
}

function Add-Fake([string]$Path) {
    New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
    Copy-Item $FakeExe $Path
}

function Invoke-Launcher($Box, [string]$Shell, [string[]]$Arguments) {
    $saved = $env:USERPROFILE
    try {
        $env:USERPROFILE = $Box.Home
        $out = & $Shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Box.App 'claude-launcher.ps1') @Arguments 2>&1 | Out-String
        [pscustomobject]@{ Output = $out; Code = $LASTEXITCODE }
    } finally { $env:USERPROFILE = $saved }
}

function Test-Case([string]$Name, [scriptblock]$Body) {
    foreach ($shell in $Shells) {
        $label = "$Name [$shell]"
        try { & $Body $shell; $script:Passed++; Write-Host "  PASS  $label" -ForegroundColor Green }
        catch { $script:Failed++; Write-Host "  FAIL  $label`n        $($_.Exception.Message)" -ForegroundColor Red }
    }
}

function Assert([bool]$Condition, [string]$Message) { if (-not $Condition) { throw $Message } }

Write-Host "Running launcher tests in $Work"
try {
    Test-Case 'uses primary when symlink is missing, and passes args through' {
        param($shell)
        $b = New-Sandbox "primary-$shell"; Add-Fake (Join-Path $b.Bin 'claude.exe')
        $r = Invoke-Launcher $b $shell @('/c', 'echo', 'fake-ok')
        Assert ($r.Code -eq 0) "exit code $($r.Code)"
        Assert ($r.Output -match 'fake-ok') "args not passed through: $($r.Output)"
        Assert ($r.Output -match 'missing or broken') 'no broken-symlink warning'
    }

    Test-Case 'propagates the exit code' {
        param($shell)
        $b = New-Sandbox "exit-$shell"; Add-Fake (Join-Path $b.Bin 'claude.exe')
        $r = Invoke-Launcher $b $shell @('/c', 'exit', '7')
        Assert ($r.Code -eq 7) "expected 7, got $($r.Code)"
    }

    Test-Case 'prefers the newest version by semantic order (2.0.10 > 2.0.9)' {
        param($shell)
        $b = New-Sandbox "versions-$shell"
        Add-Fake (Join-Path $b.Versions '2.0.9'); Add-Fake (Join-Path $b.Versions '2.0.10')
        $r = Invoke-Launcher $b $shell @('-Check')
        Assert ($r.Output -match 'version 2\.0\.10') "wrong pick: $($r.Output)"
    }

    Test-Case 'falls back to claude.exe.old.* when nothing else works' {
        param($shell)
        $b = New-Sandbox "failback-$shell"; Add-Fake (Join-Path $b.Bin 'claude.exe.old.123')
        $r = Invoke-Launcher $b $shell @('/c', 'echo', 'from-failback')
        Assert ($r.Code -eq 0) "exit code $($r.Code)"
        Assert ($r.Output -match 'from-failback') 'fail-back did not run'
        Assert ($r.Output -match 'Running fail-back copy') 'no fail-back warning'
    }

    Test-Case 'skips truncated or non-executable candidates' {
        param($shell)
        $b = New-Sandbox "corrupt-$shell"
        Set-Content (Join-Path $b.Bin 'claude.exe') 'not a program'
        Add-Fake (Join-Path $b.Bin 'claude.exe.old.1')
        $r = Invoke-Launcher $b $shell @('-Check')
        Assert ($r.Output -match 'fail-back claude\.exe\.old\.1') "corrupt file not skipped: $($r.Output)"
    }

    Test-Case 'reports a clear error and exits 2 when nothing is installed' {
        param($shell)
        $b = New-Sandbox "none-$shell"
        $r = Invoke-Launcher $b $shell @('--version')
        Assert ($r.Code -eq 2) "expected 2, got $($r.Code)"
        Assert ($r.Output -match 'install\.ps1') 'no reinstall hint'
    }

    Test-Case 'writes warnings to launcher.log' {
        param($shell)
        $b = New-Sandbox "log-$shell"; Add-Fake (Join-Path $b.Bin 'claude.exe.old.9')
        [void](Invoke-Launcher $b $shell @('-Check'))
        $log = Join-Path $b.App 'launcher.log'
        Assert (Test-Path $log) 'log not created'
        Assert ((Get-Content $log -Raw) -match '\[WARN\]') 'no WARN entry'
    }
}
finally {
    Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "$script:Passed passed, $script:Failed failed"
exit [int]($script:Failed -gt 0)
