# ==========================================
# AllSafe Security Solutions · Gjallarhorn
# Soporte técnico de Windows: diagnóstico, mantenimiento y reparación
# Gjallarhorn-Soporte.ps1: punto de entrada
#
# Version 1.0.0. Herramienta de soporte técnico de AllSafe para Gjallarhorn:
# sin borrado de registros de eventos ni de rastros forenses, confirmación antes de cada cambio
# y registro de actividad fuera de la carpeta de la herramienta.
# Uso: clic derecho en Iniciar.bat > Ejecutar como administrador, o
#      powershell -ExecutionPolicy Bypass -File .\Gjallarhorn-Soporte.ps1
# ==========================================

# Auto-elevacion a administrador
$IsAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $IsAdmin) {
    Write-Host "Reiniciando la herramienta con permisos de administrador..." -ForegroundColor Yellow
    try {
        Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -ErrorAction Stop
    } catch {
        Write-Host "No se otorgaron permisos de administrador." -ForegroundColor Red
    }
    exit
}

# La politica de ejecucion se salta solo para este proceso; la del equipo no cambia.
try { Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process -Force -ErrorAction Stop } catch { }

function Import-SupportModules {
    $modulePath = Join-Path $PSScriptRoot "Modulos"
    if (-not (Test-Path $modulePath)) {
        Write-Host "No se encuentra la carpeta Modulos junto a la herramienta." -ForegroundColor Red
        return $false
    }
    $ok = $true
    foreach ($module in @("Core", "Info", "Maintenance", "Repair", "Network", "Diagnostics")) {
        $ruta = Join-Path $modulePath "$module.psm1"
        try {
            Remove-Module -Name $module -ErrorAction SilentlyContinue
            Import-Module $ruta -Force -DisableNameChecking -ErrorAction Stop
            Write-Host "   OK     $module" -ForegroundColor Green
        } catch {
            Write-Host "   ERROR  $module - $($_.Exception.Message)" -ForegroundColor Red
            if ($module -eq "Core") { $ok = $false }
        }
    }
    return $ok
}

Clear-Host
Write-Host "AllSafe · Gjallarhorn | Soporte técnico de Windows" -ForegroundColor Cyan
Write-Host "Cargando modulos..." -ForegroundColor Gray
if (-not (Import-SupportModules)) {
    Write-Host "`nPresione ENTER para salir..." -ForegroundColor Yellow
    $null = Read-Host
    exit 1
}

try {
    Show-Welcome
    Write-Log "Herramienta de soporte iniciada (PowerShell $($PSVersionTable.PSVersion))" "SUCCESS"
    Show-MainMenu
} catch {
    Write-Host "Error critico: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Presione ENTER para salir..." -ForegroundColor Yellow
    $null = Read-Host
} finally {
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "Herramienta de soporte cerrada" "INFO" | Out-Null }
}
