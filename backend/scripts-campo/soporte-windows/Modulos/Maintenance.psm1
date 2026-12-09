# ==========================================
# AllSafe Security Solutions · Gjallarhorn
# Soporte técnico de Windows: diagnóstico, mantenimiento y reparación
# Maintenance.psm1: Limpieza y Mantenimiento
# ==========================================

function Show-MaintenanceMenu {
    while ($true) {
        Show-Title "MENU - LIMPIEZA Y MANTENIMIENTO"
        
        if (-not (Test-AdminPrivileges)) {
            Write-Host "Algunas funciones requieren permisos de administrador" -ForegroundColor Yellow
            Write-Host ""
        }

        Write-Host "1) Limpiar Temp del sistema" -ForegroundColor White
        Write-Host "2) Limpiar %temp% del usuario" -ForegroundColor White
                Write-Host "3) Limpiar caches de miniaturas e iconos" -ForegroundColor White
                Write-Host "4) Vaciar la Papelera de Reciclaje" -ForegroundColor White
        Write-Host "5) Limpiar cache de los navegadores" -ForegroundColor White
        Write-Host "6) Optimizar unidades (TRIM en SSD, desfragmentar en HDD)" -ForegroundColor White
        Write-Host "7) Abrir el liberador de espacio de Windows" -ForegroundColor White
        Write-Host "8) Limpieza rapida (temporales y cache DNS)" -ForegroundColor White
        Write-Host "0) Volver al menu principal" -ForegroundColor Gray
        Write-Host ""

        $opc = Get-UserChoice "Ingrese una opcion"

        switch ($opc) {
            "1" { Clean-Temp }
            "2" { Clean-UserTemp }
            "3" { Clean-Cache }
            "4" { Clean-RecycleBin }
            "5" { Clean-BrowserCache }
            "6" { Defrag-Drive }
            "7" { Run-DiskCleanup }
            "8" { Optimize-SystemQuick }
            "0" { return }
            default {
                Write-Host "Opcion invalida." -ForegroundColor Red
                Start-Sleep -Seconds 1
            }
        }
        Pause
    }
}

function Clean-Temp {
    Show-Title "LIMPIAR TEMP DEL SISTEMA"
    if (-not (Confirm-Accion "Se borraran los temporales de Windows (C:\Windows\Temp y C:\Temp).")) { return }
    
    $paths = @("C:\Windows\Temp", "C:\Temp")
    $totalFreed = 0
    
    foreach ($path in $paths) {
        if (Test-Path $path) {
            Write-Host "Limpiando: $path" -ForegroundColor Cyan
            try {
                $items = Get-ChildItem $path -Recurse -ErrorAction SilentlyContinue
                $before = ($items | Measure-Object -Property Length -Sum).Sum / 1MB
                
                $items | Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
                
                $afterItems = Get-ChildItem $path -Recurse -ErrorAction SilentlyContinue
                $after = ($afterItems | Measure-Object -Property Length -Sum).Sum / 1MB
                
                $freed = [math]::Round(($before - $after), 2)
                $totalFreed += $freed
                
                Write-Host "Liberados: $freed MB" -ForegroundColor Green
            } catch {
                Write-Host "No se pudo limpiar completamente $path" -ForegroundColor Yellow
            }
        } else {
            Write-Host "Ruta no encontrada: $path" -ForegroundColor Gray
        }
    }
    
    Write-Log "Limpieza de Temp del sistema completada. Liberados: $totalFreed MB" "SUCCESS"
}

function Clean-UserTemp {
    Show-Title "LIMPIAR %TEMP% DEL USUARIO"
    if (-not (Confirm-Accion "Se borraran los temporales del usuario actual.")) { return }
    
    $paths = @($env:TEMP, "$env:LOCALAPPDATA\Temp")
    $totalFreed = 0
    
    foreach ($path in $paths) {
        if (Test-Path $path) {
            Write-Host "Limpiando: $path" -ForegroundColor Cyan
            try {
                $items = Get-ChildItem $path -Recurse -ErrorAction SilentlyContinue
                $before = ($items | Measure-Object -Property Length -Sum).Sum / 1MB
                
                $items | Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
                
                $afterItems = Get-ChildItem $path -Recurse -ErrorAction SilentlyContinue
                $after = ($afterItems | Measure-Object -Property Length -Sum).Sum / 1MB
                
                $freed = [math]::Round(($before - $after), 2)
                $totalFreed += $freed
                
                Write-Host "Liberados: $freed MB" -ForegroundColor Green
            } catch {
                Write-Host "Algunos archivos estaban en uso" -ForegroundColor Yellow
            }
        }
    }
    
    Write-Log "Limpieza de Temp de usuario completada. Liberados: $totalFreed MB" "SUCCESS"
}

function Clean-Cache {
    Show-Title "LIMPIEZA DE CACHES DE MINIATURAS E ICONOS"
    
    # Solo las caches de miniaturas e iconos. No se tocan Recientes, Historial ni WebCache:
    # son el uso del usuario y, en un incidente, evidencia (AllSafe · Gjallarhorn).
    $cachePaths = @(
        "$env:LOCALAPPDATA\Microsoft\Windows\Explorer"
    )
    
    $totalFreed = 0
    
    foreach ($path in $cachePaths) {
        if (Test-Path $path) {
            Write-Host "Limpiando: $(Split-Path $path -Leaf)" -ForegroundColor Cyan
            try {
                # Obtener solo archivos con propiedad Length (evitar errores)
                $items = Get-ChildItem $path -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer -eq $false -and $_.Length -gt 0 }
                
                if ($items) {
                    $before = ($items | Measure-Object -Property Length -Sum).Sum / 1MB
                    
                    # Eliminar archivos de forma segura
                    $items | Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
                    
                    # Calcular espacio liberado
                    $afterItems = Get-ChildItem $path -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer -eq $false -and $_.Length -gt 0 }
                    $after = if ($afterItems) { ($afterItems | Measure-Object -Property Length -Sum).Sum / 1MB } else { 0 }
                    
                    $freed = [math]::Round(($before - $after), 2)
                    $totalFreed += $freed
                    
                    Write-Host "Liberados: $freed MB" -ForegroundColor Green
                } else {
                    Write-Host "No se encontraron archivos para limpiar" -ForegroundColor Gray
                }
            } catch {
                Write-Host "No se pudo limpiar completamente" -ForegroundColor Yellow
            }
        } else {
            Write-Host "Ruta no encontrada: $(Split-Path $path -Leaf)" -ForegroundColor Gray
        }
    }
    
    Write-Log "Limpieza de caches completada. Liberados: $totalFreed MB" "SUCCESS"
}

function Clean-RecycleBin {
    Show-Title "LIMPIAR PAPELERA DE RECICLAJE"
    if (-not (Confirm-Accion "Se vaciara la Papelera de todas las unidades. No se puede deshacer.")) { return }
    
    Write-Host "Vaciando papelera de reciclaje..." -ForegroundColor Cyan
    try {
        $result = Clear-RecycleBin -Force -ErrorAction SilentlyContinue
        Write-Host "Papelera vaciada correctamente" -ForegroundColor Green
        Write-Log "Papelera de reciclaje vaciada" "SUCCESS"
    } catch {
        Write-Host "Error al vaciar la papelera" -ForegroundColor Red
        Write-Log "Error al vaciar papelera: $($_.Exception.Message)" "ERROR"
    }
}

function Clean-BrowserCache {
    Show-Title "LIMPIAR CACHE DEL NAVEGADOR"
    if (-not (Confirm-Accion "Se borrara la cache de Chrome, Edge y Firefox. Conviene cerrar los navegadores antes.")) { return }
    
    $browserPaths = @(
        "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Cache",
        "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Cache",
        "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Code Cache",
        "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Code Cache"
    )
    # Firefox: solo la carpeta cache2 de cada perfil local, nunca el perfil.
    $browserPaths += @(Get-ChildItem "$env:LOCALAPPDATA\Mozilla\Firefox\Profiles" -Directory -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName "cache2" }
    )
    
    $totalFreed = 0
    
    foreach ($path in $browserPaths) {
        if (Test-Path $path) {
            Write-Host "Limpiando: $(Split-Path $path -Leaf)" -ForegroundColor Cyan
            try {
                $items = Get-ChildItem $path -Recurse -ErrorAction SilentlyContinue
                $before = ($items | Measure-Object -Property Length -Sum).Sum / 1MB
                
                $items | Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
                
                $afterItems = Get-ChildItem $path -Recurse -ErrorAction SilentlyContinue
                $after = ($afterItems | Measure-Object -Property Length -Sum).Sum / 1MB
                
                $freed = [math]::Round(($before - $after), 2)
                $totalFreed += $freed
                
                Write-Host "Liberados: $freed MB" -ForegroundColor Green
            } catch {
                Write-Host "No se pudo limpiar completamente" -ForegroundColor Yellow
            }
        }
    }
    
    if ($totalFreed -gt 0) {
        Write-Log "Limpieza de cache de navegadores completada. Liberados: $totalFreed MB" "SUCCESS"
    } else {
        Write-Host "No se encontraron caches de navegadores para limpiar" -ForegroundColor Yellow
    }
}

function Defrag-Drive {
    Show-Title "OPTIMIZAR UNIDADES"
    Write-Host "Windows elige solo: TRIM en discos SSD y desfragmentacion en discos mecanicos." -ForegroundColor Gray
    
    if (-not (Test-AdminPrivileges)) {
        Write-Host "Se requieren permisos de administrador" -ForegroundColor Red
        return
    }
    
    Write-Host "Unidades disponibles:" -ForegroundColor Yellow
    Get-PSDrive -PSProvider FileSystem | ForEach-Object {
        Write-Host "  $($_.Name): $([math]::Round($_.Used / 1GB, 2)) GB usados" -ForegroundColor Cyan
    }
    
    Write-Host ""
    $drive = Read-Host "Ingrese la letra de la unidad a desfragmentar (ej: C) o Enter para todas"
    
    try {
        if ($drive -eq "") {
            Write-Host "Iniciando desfragmentacion de todas las unidades..." -ForegroundColor Cyan
            Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' } | ForEach-Object {
                if ($_.DriveLetter) {
                    Write-Host "Desfragmentando unidad $($_.DriveLetter)..." -ForegroundColor Gray
                    Optimize-Volume -DriveLetter $_.DriveLetter -Verbose
                }
            }
            Write-Host "Desfragmentacion completada" -ForegroundColor Green
        } else {
            Write-Host "Desfragmentando unidad $drive..." -ForegroundColor Cyan
            Optimize-Volume -DriveLetter $drive -Verbose
            Write-Host "Unidad $drive desfragmentada" -ForegroundColor Green
        }
        Write-Log "Desfragmentacion completada" "SUCCESS"
    } catch {
        Write-Host "Error en desfragmentacion: $($_.Exception.Message)" -ForegroundColor Red
        Write-Log "Error en desfragmentacion: $($_.Exception.Message)" "ERROR"
    }
}

function Run-DiskCleanup {
    Show-Title "LIBERADOR DE ESPACIO EN DISCO"
    
    Write-Host "Iniciando Liberador de Espacio de Windows..." -ForegroundColor Cyan
    try {
        Start-Process cleanmgr.exe
        Write-Host "Liberador de espacio ejecutado correctamente" -ForegroundColor Green
        Write-Log "Liberador de espacio (cleanmgr) ejecutado" "SUCCESS"
    } catch {
        Write-Host "Error al ejecutar cleanmgr" -ForegroundColor Red
        Write-Log "Error al ejecutar cleanmgr: $($_.Exception.Message)" "ERROR"
    }
}

function Optimize-SystemQuick {
    Show-Title "LIMPIEZA RAPIDA"
    
    if (-not (Test-AdminPrivileges)) {
        Write-Host "Se requieren permisos de administrador" -ForegroundColor Red
        return
    }
    
    Write-Host "Ejecutando optimizacion rapida..." -ForegroundColor Cyan
    
    try {
        Write-Host "1. Limpiando archivos temporales..." -ForegroundColor Gray
        Clean-UserTemp
        
        Write-Host "2. Limpiando cache DNS..." -ForegroundColor Gray
        ipconfig /flushdns 2>$null
        
        Write-Host "Optimizacion rapida completada" -ForegroundColor Green
        Write-Log "Optimizacion rapida del sistema completada" "SUCCESS"
    } catch {
        Write-Host "Error en optimizacion: $($_.Exception.Message)" -ForegroundColor Red
        Write-Log "Error en optimizacion rapida: $($_.Exception.Message)" "ERROR"
    }
}

Export-ModuleMember -Function Show-MaintenanceMenu, Clean-*, Defrag-*, Run-*, Optimize-*