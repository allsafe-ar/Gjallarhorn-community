@echo off
setlocal
rem ==========================================================================
rem  AllSafe Security Solutions - Gjallarhorn
rem  Hardening de Windows: auditoria y endurecimiento con vuelta atras
rem  Version 1.0.0 - lanzador
rem
rem  Pide permisos de administrador y abre el menu del script.
rem  -ExecutionPolicy Bypass rige solo para este proceso de PowerShell
rem  (alcance Process): la politica de ejecucion del equipo no se cambia.
rem ==========================================================================

set "GH_PS1=%~dp0Gjallarhorn-Hardening.ps1"
set "GH_BAT=%~f0"
set "GH_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "GH_PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"

if not exist "%GH_PS1%" (
    echo No se encontro Gjallarhorn-Hardening.ps1 junto a este archivo.
    pause
    exit /b 1
)

if /i "%~1"=="/elevado" goto :ejecutar

fltmc >nul 2>&1
if %errorlevel% equ 0 goto :ejecutar

echo Pidiendo permisos de administrador...
"%GH_PS%" -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath $env:GH_BAT -ArgumentList '/elevado' -Verb RunAs"
exit /b 0

:ejecutar
"%GH_PS%" -NoProfile -ExecutionPolicy Bypass -File "%GH_PS1%"
set "GH_CODIGO=%errorlevel%"
if not "%GH_CODIGO%"=="0" (
    echo.
    echo El script termino con codigo %GH_CODIGO%.
    pause
)
exit /b %GH_CODIGO%
