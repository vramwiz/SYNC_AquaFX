@echo off
setlocal

rem Package the Release AUF2 that matches the latest catalog version.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0make_release_zip.ps1" %*
exit /b %errorlevel%
