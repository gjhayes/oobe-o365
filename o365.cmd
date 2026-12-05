@echo off
rem OOBE-O365 launcher.
rem Runs o365.ps1 from the same folder (e.g. a USB stick) if it is there,
rem otherwise downloads the latest copy and runs that.
rem Usage from the OOBE command prompt (Shift+F10):   D:\o365   [-Unattended ...]
setlocal
set "O365URL=https://gjhayes.github.io/oobe-o365/o365.ps1"
set "PS1=%~dp0o365.ps1"
rem No local copy: download it to a file and run that. (Microsoft Defender
rem blocks command lines that pipe a download straight into iex.)
if not exist "%PS1%" (
    set "PS1=%TEMP%\o365.ps1"
    curl.exe -fsSL --retry 3 -o "%TEMP%\o365.ps1" "%O365URL%" || (
        echo Could not download %O365URL%
        exit /b 1
    )
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
endlocal
