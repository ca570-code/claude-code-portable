@echo off
setlocal
where pwsh >nul 2>&1 && (set "PS=pwsh") || (set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0claude-launcher.ps1" %*
exit /b %ERRORLEVEL%
