# ==========================================
# AllSafe Security Solutions · Gjallarhorn
# Soporte técnico de Windows: diagnóstico, mantenimiento y reparación
# Core.psm1: funciones base, registro y menú principal
# ==========================================

$script:Producto  = "AllSafe · Gjallarhorn"
$script:Subtitulo = "Soporte técnico de Windows: diagnóstico, mantenimiento y reparación"
$script:Version   = "1.0.0"

function Clear-Screen {
    Clear-Host
}

function Show-Title {
    param([string]$Text)
    Clear-Screen
    Write-Host "============================================================" -ForegroundColor Blue
    Write-Host " $script:Producto" -ForegroundColor Cyan -NoNewline
    Write-Host "  |  Soporte técnico v$script:Version" -ForegroundColor Gray
    Write-Host "============================================================" -ForegroundColor Blue
    Write-Host " $Text" -ForegroundColor White
    Write-Host ""
}

# Pide confirmación antes de algo que borra o cambia el equipo. Devuelve $true solo con S.
function Confirm-Accion {
    param([string]$Detalle)
    Write-Host $Detalle -ForegroundColor Yellow
    $r = Read-Host "Desea continuar? (S/N)"
    if ($r -match '^[Ss]') { return $true }
    Write-Host "Operacion cancelada." -ForegroundColor Yellow
    return $false
}

# Carpeta de registros e informes: fuera de la carpeta del script, para que el registro de un
# equipo no viaje cuando se copia la herramienta a otro.
function Get-CarpetaRegistros {
    $base = if ($env:ProgramData) { $env:ProgramData } else { $env:TEMP }
    $dir = Join-Path $base "AllSafe\Gjallarhorn\soporte"
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    return $dir
}

function Pause {
    Write-Host ""
    Write-Host "Presione ENTER para continuar..." -ForegroundColor Gray -NoNewline
    $null = Read-Host
}

function Get-UserChoice {
    param([string]$Message = "Seleccione una opcion")
    Write-Host ""
    Write-Host "$Message : " -ForegroundColor Cyan -NoNewline
    $opc = Read-Host
    return $opc.Trim()
}

function Show-Welcome {
    Clear-Screen
    Write-Host ""
    Write-Host "   ============================================================" -ForegroundColor Blue
    Write-Host "     $script:Producto" -ForegroundColor Cyan
    Write-Host "     $script:Subtitulo" -ForegroundColor White
    Write-Host "     Version $script:Version" -ForegroundColor Gray
    Write-Host "   ============================================================" -ForegroundColor Blue
    Write-Host ""
    Write-Host "   Modulos: informacion, mantenimiento, reparacion, red y diagnostico." -ForegroundColor Gray
    Write-Host "   Registro de actividad: $(Get-CarpetaRegistros)" -ForegroundColor Gray
    Write-Host "   No descarga nada ni envia datos fuera del equipo." -ForegroundColor Gray
    Write-Host ""
    Write-Host "   Presione ENTER para ir al menu..." -ForegroundColor Gray -NoNewline
    $null = Read-Host
}

function Test-AdminPrivileges {
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Show-AdminWarning {
    if (-not (Test-AdminPrivileges)) {
        Write-Host "ADVERTENCIA: Algunas funciones requieren permisos de administrador" -ForegroundColor Yellow
        Write-Host "   Ejecute el script como administrador para acceso completo" -ForegroundColor Yellow
        Write-Host ""
    }
}

function Write-Log {
    param([string]$Message, [string]$Type = "INFO")
    
    $logPath = Join-Path (Get-CarpetaRegistros) "soporte.log"
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] [$Type] [$env:USERNAME] $Message"
    
    Add-Content -Path $logPath -Value $logEntry
    
    switch ($Type) {
        "ERROR" { Write-Host $Message -ForegroundColor Red }
        "WARNING" { Write-Host $Message -ForegroundColor Yellow }
        "SUCCESS" { Write-Host $Message -ForegroundColor Green }
        default { Write-Host $Message -ForegroundColor White }
    }
}

# ==========================================
# Menu Principal
# ==========================================

function Show-MainMenu {
    while ($true) {
        Show-Title "MENU PRINCIPAL"
        Show-AdminWarning
        
        Write-Host "1) Informacion del sistema" -ForegroundColor White
        Write-Host "2) Limpieza y mantenimiento" -ForegroundColor White
        Write-Host "3) Reparacion del sistema" -ForegroundColor White
        Write-Host "4) Herramientas de red" -ForegroundColor White
        Write-Host "5) Diagnosticos avanzados" -ForegroundColor White
        Write-Host "6) Ver log de actividades" -ForegroundColor White
        Write-Host "0) Salir" -ForegroundColor Red
        Write-Host ""

        $opc = Get-UserChoice "Ingrese una opcion"

        switch ($opc) {
            "1" { 
                Write-Log "Usuario accedio a Informacion del sistema" "INFO"
                if (Get-Command -Name "Show-InfoMenu" -ErrorAction SilentlyContinue) {
                    Show-InfoMenu 
                } else {
                    Write-Host "Modulo de Informacion no disponible" -ForegroundColor Red
                    Pause
                }
            }
            "2" { 
                Write-Log "Usuario accedio a Limpieza y mantenimiento" "INFO"
                if (Get-Command -Name "Show-MaintenanceMenu" -ErrorAction SilentlyContinue) {
                    Show-MaintenanceMenu 
                } else {
                    Write-Host "Modulo de Mantenimiento no disponible" -ForegroundColor Red
                    Pause
                }
            }
            "3" { 
                Write-Log "Usuario accedio a Reparacion del sistema" "INFO"
                if (Get-Command -Name "Show-RepairMenu" -ErrorAction SilentlyContinue) {
                    Show-RepairMenu 
                } else {
                    Write-Host "Modulo de Reparacion no disponible" -ForegroundColor Red
                    Pause
                }
            }
            "4" { 
                Write-Log "Usuario accedio a Herramientas de red" "INFO"
                if (Get-Command -Name "Show-NetworkMenu" -ErrorAction SilentlyContinue) {
                    Show-NetworkMenu 
                } else {
                    Write-Host "Modulo de Red no disponible" -ForegroundColor Red
                    Pause
                }
            }
            "5" { 
                Write-Log "Usuario accedio a Diagnosticos avanzados" "INFO"
                if (Get-Command -Name "Show-DiagnosticsMenu" -ErrorAction SilentlyContinue) {
                    Show-DiagnosticsMenu 
                } else {
                    Write-Host "Modulo de Diagnosticos no disponible" -ForegroundColor Red
                    Pause
                }
            }
            "6" { 
                Show-ActivityLog 
            }
            "0" { 
                Write-Log "Usuario salio del sistema" "INFO"
                Show-Title "Saliendo del sistema de soporte..."
                Write-Host "Hasta pronto!" -ForegroundColor Green
                Start-Sleep -Seconds 2
                return
            }
            default {
                Write-Log "Opcion invalida seleccionada: $opc" "WARNING"
                Write-Host "Opcion invalida. Intente nuevamente." -ForegroundColor Red
                Start-Sleep -Seconds 2
            }
        }
    }
}

function Show-ActivityLog {
    Show-Title "LOG DE ACTIVIDADES"
    $logPath = Join-Path (Get-CarpetaRegistros) "soporte.log"
    
    if (Test-Path $logPath) {
        Write-Host "Ultimas actividades del sistema:" -ForegroundColor Cyan
        Write-Host ""
        Get-Content $logPath | ForEach-Object {
            if ($_ -match "ERROR") {
                Write-Host $_ -ForegroundColor Red
            } elseif ($_ -match "WARNING") {
                Write-Host $_ -ForegroundColor Yellow
            } elseif ($_ -match "SUCCESS") {
                Write-Host $_ -ForegroundColor Green
            } else {
                Write-Host $_ -ForegroundColor Gray
            }
        }
    } else {
        Write-Host "No hay registros de actividad aun." -ForegroundColor Yellow
    }
    Pause
}

Export-ModuleMember -Function Show-*, Get-*, Clear-*, Pause, Test-*, Write-Log, Confirm-Accion