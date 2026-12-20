@echo off
rem OOBE-Adobe launcher.
rem Runs adobe.ps1 from the same folder (e.g. a USB stick) if it is there,
rem otherwise downloads the latest copy and runs that.
rem Usage from the OOBE command prompt (Shift+F10):   D:\adobe   [-App Lightroom ...]
setlocal
set "ADOBEURL=https://gjhayes.github.io/oobe-o365/adobe.ps1"
set "PS1=%~dp0adobe.ps1"
rem No local copy: download it to a file and run that. (Microsoft Defender
rem blocks command lines that pipe a download straight into iex.)
if not exist "%PS1%" (
    set "PS1=%TEMP%\adobe.ps1"
    curl.exe -fsSL --retry 3 -o "%TEMP%\adobe.ps1" "%ADOBEURL%" || (
        echo Could not download %ADOBEURL%
        exit /b 1
    )
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
endlocal
