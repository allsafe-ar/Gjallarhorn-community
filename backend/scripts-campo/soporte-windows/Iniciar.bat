@echo off
rem AllSafe Security Solutions - Gjallarhorn
rem Soporte tecnico de Windows: diagnostico, mantenimiento y reparacion
rem Pide permisos de administrador y abre la herramienta. No cambia la politica de ejecucion del equipo.
net session >nul 2>&1
if %errorlevel% neq 0 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Gjallarhorn-Soporte.ps1"
