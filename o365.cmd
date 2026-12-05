@echo off
rem OOBE-O365 launcher.
rem Runs o365.ps1 from the same folder (e.g. a USB stick) if it is there,
rem otherwise downloads the latest copy from GitHub and runs that.
rem Usage from the OOBE command prompt (Shift+F10):   D:\o365   [-Unattended ...]
setlocal
set "O365URL=https://raw.githubusercontent.com/gjhayes/oobe-o365/main/o365.ps1"
if exist "%~dp0o365.ps1" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0o365.ps1" %*
) else (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "irm %O365URL% | iex"
)
endlocal
