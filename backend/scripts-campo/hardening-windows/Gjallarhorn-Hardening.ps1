<#
==============================================================================
  AllSafe Security Solutions · Gjallarhorn
  Hardening de Windows: auditoría y endurecimiento con vuelta atrás
  Versión 1.0.0
==============================================================================

.SYNOPSIS
    Audita la configuración de seguridad de Windows y, si se pide, la endurece
    guardando antes cada valor para poder volver atrás.

.DESCRIPTION
    Cada control tiene un Id (WH-01, WH-02...), el valor esperado, el riesgo
    de compatibilidad y si se puede revertir solo. Nada se aplica sin
    confirmación y los controles de riesgo Medio o Alto se aplican de a uno.

    Cada corrida deja su carpeta en
    %ProgramData%\AllSafe\Gjallarhorn\hardening\<aaaa-mm-dd_hhmmss>\ con
    registro.log, respaldo.json (solo al aplicar), informe.csv e informe.html.

    No descarga nada, no sale a internet y no envía telemetría.

.PARAMETER Modo
    Auditar (por defecto, no cambia nada), Simular (muestra qué cambiaría),
    Aplicar o Restaurar.

.PARAMETER Controles
    Ids de los controles a usar. Acepta WH-01,WH-06 o 1,6.

.PARAMETER Respaldo
    Para Restaurar: carpeta de una corrida anterior o su respaldo.json.

.PARAMETER Salida
    Carpeta base donde se crean las corridas.
    Por defecto %ProgramData%\AllSafe\Gjallarhorn\hardening.

.EXAMPLE
    .\Gjallarhorn-Hardening.ps1
    Abre el menú interactivo.

.EXAMPLE
    .\Gjallarhorn-Hardening.ps1 -Modo Simular

.EXAMPLE
    .\Gjallarhorn-Hardening.ps1 -Modo Aplicar -Controles WH-04,WH-06

.EXAMPLE
    .\Gjallarhorn-Hardening.ps1 -Modo Restaurar -Respaldo "C:\ProgramData\AllSafe\Gjallarhorn\hardening\2026-12-07_101500"

.NOTES
    Requiere Windows PowerShell 5.1 y permisos de administrador.
    Valores recomendados tomados de líneas base públicas de seguridad de la industria.
#>

[CmdletBinding()]
param(
    [ValidateSet('Auditar', 'Simular', 'Aplicar', 'Restaurar')]
    [string]$Modo,

    [string[]]$Controles,

    [string]$Respaldo,

    [string]$Salida
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Constantes
# ---------------------------------------------------------------------------

$script:Version   = '1.0.0'
$script:Marca     = 'AllSafe Security Solutions · Gjallarhorn'
$script:Titulo    = 'AllSafe · Gjallarhorn'
$script:Subtitulo = 'Hardening de Windows: auditoría y endurecimiento con vuelta atrás'

$script:RutaLsa            = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'
$script:RutaWDigest        = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest'
$script:RutaLanmanServer   = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters'
$script:RutaLanmanWksParam = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters'
$script:RutaLanmanWks      = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation'
$script:RutaNetBT          = 'HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces'
$script:RutaTS             = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
$script:RutaRdpTcp         = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
$script:RutaTSPol          = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$script:RutaDnsPol         = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient'
$script:RutaSistemaPol     = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$script:RutaAuditPol       = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit'
$script:RutaExplorerPol    = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'
$script:RutaExplorerPol2   = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'
$script:RutaPsPol          = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell'
$script:RutaDefenderPol    = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'

# Rutas de registro que Restaurar acepta tocar (un respaldo.json alterado no
# puede escribir en cualquier lado).
$script:RutasPermitidas = @(
    '^HKLM:\\SYSTEM\\CurrentControlSet\\Services\\(LanmanServer|LanmanWorkstation)\\Parameters$',
    '^HKLM:\\SYSTEM\\CurrentControlSet\\Services\\LanmanWorkstation$',
    '^HKLM:\\SYSTEM\\CurrentControlSet\\Services\\NetBT\\Parameters\\Interfaces\\Tcpip_\{[0-9A-Fa-f\-]+\}$',
    '^HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Lsa$',
    '^HKLM:\\SYSTEM\\CurrentControlSet\\Control\\SecurityProviders\\WDigest$',
    '^HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Terminal Server\\WinStations\\RDP-Tcp$',
    '^HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows NT\\(DNSClient|Terminal Services)$',
    '^HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\PowerShell\\(ScriptBlockLogging|ModuleLogging|ModuleLogging\\ModuleNames)$',
    '^HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\Explorer$',
    '^HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\(System|System\\Audit|Explorer)$'
)
$script:ServiciosPermitidos      = @('RemoteRegistry', 'Spooler', 'mrxsmb10')
$script:CaracteristicasPermitidas = @('MicrosoftWindowsPowerShellV2Root', 'MicrosoftWindowsPowerShellV2')
$script:DefenderPermitidas       = @('DisableRealtimeMonitoring', 'PUAProtection')

# Subcategorías de auditoría avanzada (GUID fijos, no dependen del idioma).
# Valor: 1 = aciertos, 2 = errores, 3 = aciertos y errores.
$script:AuditoriaObjetivo = @(
    @{ Guid = '0CCE923F-69AE-11D9-BED3-505054503030'; Nombre = 'Validación de credenciales';              Valor = 3 },
    @{ Guid = '0CCE9215-69AE-11D9-BED3-505054503030'; Nombre = 'Inicio de sesión';                        Valor = 3 },
    @{ Guid = '0CCE9216-69AE-11D9-BED3-505054503030'; Nombre = 'Cierre de sesión';                        Valor = 1 },
    @{ Guid = '0CCE9217-69AE-11D9-BED3-505054503030'; Nombre = 'Bloqueo de cuenta';                       Valor = 2 },
    @{ Guid = '0CCE921B-69AE-11D9-BED3-505054503030'; Nombre = 'Inicio de sesión especial';               Valor = 1 },
    @{ Guid = '0CCE9235-69AE-11D9-BED3-505054503030'; Nombre = 'Administración de cuentas de usuario';    Valor = 3 },
    @{ Guid = '0CCE9237-69AE-11D9-BED3-505054503030'; Nombre = 'Administración de grupos de seguridad';   Valor = 1 },
    @{ Guid = '0CCE922F-69AE-11D9-BED3-505054503030'; Nombre = 'Cambio en la directiva de auditoría';     Valor = 1 },
    @{ Guid = '0CCE9230-69AE-11D9-BED3-505054503030'; Nombre = 'Cambio en la directiva de autenticación'; Valor = 1 },
    @{ Guid = '0CCE9228-69AE-11D9-BED3-505054503030'; Nombre = 'Uso de privilegios confidenciales';       Valor = 3 },
    @{ Guid = '0CCE922B-69AE-11D9-BED3-505054503030'; Nombre = 'Creación de procesos';                    Valor = 1 }
)

# Tamaño mínimo de los registros de eventos (solo se agrandan, nunca se vacían).
$script:LogsMinimos = @(
    @{ Nombre = 'Security';                                 Etiqueta = 'Seguridad';              Bytes = 201326592 },
    @{ Nombre = 'Microsoft-Windows-PowerShell/Operational'; Etiqueta = 'PowerShell (operativo)'; Bytes = 67108864 },
    @{ Nombre = 'Windows PowerShell';                       Etiqueta = 'Windows PowerShell';     Bytes = 33554432 },
    @{ Nombre = 'System';                                   Etiqueta = 'Sistema';                Bytes = 33554432 },
    @{ Nombre = 'Application';                              Etiqueta = 'Aplicación';             Bytes = 33554432 }
)

# Política de contraseñas y bloqueo para cuentas locales.
$script:PoliticaObjetivo = @{
    MinimumPasswordLength = 12
    PasswordHistorySize   = 24
    LockoutBadCount       = 10
    LockoutDuration       = 15
    ResetLockoutCount     = 15
}

# Estado de la corrida
$script:LogPath           = $null
$script:CarpetaCorrida    = $null
$script:RespaldoArchivo   = $null
$script:RespaldoEntradas  = New-Object System.Collections.ArrayList
$script:ClavesRespaldadas = @{}
$script:InicioCorrida     = $null
$script:Entorno           = $null
$script:TodosLosControles = @()

# ---------------------------------------------------------------------------
# Utilidades generales
# ---------------------------------------------------------------------------

function Escribir {
    param([string]$Texto, [string]$Nivel = 'INFO', [string]$Color)
    $linea = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Nivel, $Texto
    if ($script:LogPath) {
        try { Add-Content -LiteralPath $script:LogPath -Value $linea -Encoding UTF8 } catch { }
    }
    if (-not $Color) {
        switch ($Nivel) {
            'OK'     { $Color = 'Green' }
            'ERROR'  { $Color = 'Red' }
            'AVISO'  { $Color = 'Yellow' }
            'CAMBIO' { $Color = 'Cyan' }
            default  { $Color = 'Gray' }
        }
    }
    Write-Host $Texto -ForegroundColor $Color
}

function Ruta-Sistema([string]$Programa) {
    return (Join-Path $env:SystemRoot ('System32\' + $Programa))
}

function Invocar-Nativo {
    param([string]$Programa, [string[]]$Argumentos)
    $anterior = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $salida = @()
    $codigo = -1
    try {
        $salida = @(& $Programa @Argumentos 2>&1 | ForEach-Object { [string]$_ })
        $codigo = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $anterior
    }
    return [pscustomobject]@{ Codigo = $codigo; Salida = (($salida | Where-Object { $_ }) -join ' ') }
}

function Resultado([string]$Estado, [string]$Actual, [string]$Detalle) {
    return @{ Estado = $Estado; Actual = $Actual; Detalle = $Detalle }
}

function Formatear-Valor($Valor) {
    if ($null -eq $Valor) { return '(sin valor)' }
    if ($Valor -is [array]) {
        if ($Valor.Count -eq 0) { return '(lista vacía)' }
        return (($Valor | ForEach-Object { [string]$_ }) -join ', ')
    }
    return [string]$Valor
}

function Texto-SiNo([bool]$Valor) {
    if ($Valor) { return 'Sí' }
    return 'No'
}

function Preguntar-SiNo([string]$Pregunta) {
    while ($true) {
        $r = Read-Host ($Pregunta + ' [S/N]')
        if ($r -match '^\s*[sS]') { return $true }
        if ($r -match '^\s*[nN]') { return $false }
        Write-Host 'Respondé S o N.' -ForegroundColor Yellow
    }
}

function Es-Administrador {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Mostrar-Encabezado {
    $linea = '=' * 70
    Write-Host ''
    Write-Host $linea -ForegroundColor Blue
    Write-Host ('  ' + $script:Titulo) -ForegroundColor Cyan
    Write-Host ('  ' + $script:Subtitulo) -ForegroundColor White
    Write-Host ('  Versión ' + $script:Version) -ForegroundColor DarkCyan
    Write-Host $linea -ForegroundColor Blue
    Write-Host ''
}

# ---------------------------------------------------------------------------
# Registro de Windows (vista de 64 bits, sin redirección)
# ---------------------------------------------------------------------------

function Partir-Ruta([string]$Ruta) {
    if ($Ruta -notmatch '^HKLM:\\(.+)$') { throw ('Ruta de registro no soportada: ' + $Ruta) }
    return $Matches[1]
}

function Abrir-HKLM {
    return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
}

function Leer-Reg([string]$Ruta, [string]$Nombre) {
    $r = @{ ClaveExiste = $false; Existe = $false; Tipo = $null; Valor = $null }
    $base = Abrir-HKLM
    try {
        $k = $base.OpenSubKey((Partir-Ruta $Ruta), $false)
        if ($null -ne $k) {
            $r.ClaveExiste = $true
            try {
                if ($k.GetValueNames() -contains $Nombre) {
                    $r.Existe = $true
                    $r.Tipo = $k.GetValueKind($Nombre).ToString()
                    $r.Valor = $k.GetValue($Nombre, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                }
            } finally { $k.Close() }
        }
    } finally { $base.Close() }
    return $r
}

function Valor-ParaJson([string]$Tipo, $Valor) {
    if ($null -eq $Valor) { return $null }
    switch ($Tipo) {
        'Binary'      { return [Convert]::ToBase64String([byte[]]$Valor) }
        'MultiString' { return , ([string[]]@($Valor)) }
        'DWord'       { return [int]$Valor }
        'QWord'       { return [long]$Valor }
        default       { return [string]$Valor }
    }
}

function Escribir-RegCrudo([string]$Ruta, [string]$Nombre, $Valor, [string]$Tipo) {
    $tipoReg = [Microsoft.Win32.RegistryValueKind]$Tipo
    $dato = $null
    switch ($Tipo) {
        'DWord'       { $dato = [int]$Valor }
        'QWord'       { $dato = [long]$Valor }
        'MultiString' { $dato = [string[]]@($Valor | Where-Object { $null -ne $_ }) }
        'Binary'      {
            if ($Valor -is [string]) { $dato = [Convert]::FromBase64String($Valor) } else { $dato = [byte[]]$Valor }
        }
        default       { $dato = [string]$Valor }
    }
    $base = Abrir-HKLM
    try {
        $k = $base.CreateSubKey((Partir-Ruta $Ruta))
        try { $k.SetValue($Nombre, $dato, $tipoReg) } finally { $k.Close() }
    } finally { $base.Close() }
}

function Borrar-ValorReg([string]$Ruta, [string]$Nombre) {
    $base = Abrir-HKLM
    try {
        $k = $base.OpenSubKey((Partir-Ruta $Ruta), $true)
        if ($null -ne $k) {
            try { $k.DeleteValue($Nombre, $false) } finally { $k.Close() }
        }
    } finally { $base.Close() }
}

function Primera-ClaveFaltante([string]$Ruta) {
    $partes = (Partir-Ruta $Ruta).Split('\')
    $base = Abrir-HKLM
    try {
        $actual = ''
        foreach ($p in $partes) {
            if ($actual) { $actual = $actual + '\' + $p } else { $actual = $p }
            $k = $base.OpenSubKey($actual, $false)
            if ($null -eq $k) { return ('HKLM:\' + $actual) }
            $k.Close()
        }
    } finally { $base.Close() }
    return $null
}

# Borra, desde la clave hacia arriba y hasta la primera clave que creó el
# script, solo las claves que quedaron vacías.
function Borrar-ClavesVacias([string]$Ruta, [string]$Hasta) {
    $sub = Partir-Ruta $Ruta
    $tope = Partir-Ruta $Hasta
    $base = Abrir-HKLM
    try {
        while ($sub.Length -ge $tope.Length) {
            $k = $base.OpenSubKey($sub, $false)
            if ($null -ne $k) {
                $vacia = (($k.ValueCount -eq 0) -and ($k.SubKeyCount -eq 0))
                $k.Close()
                if (-not $vacia) { break }
                $base.DeleteSubKey($sub, $false)
            }
            if ($sub -ieq $tope) { break }
            $i = $sub.LastIndexOf('\')
            if ($i -lt 0) { break }
            $sub = $sub.Substring(0, $i)
        }
    } finally { $base.Close() }
}

function Nombre-Corto([string]$Ruta, [string]$Nombre) {
    $seg = ($Ruta -split '\\')[-1]
    return ($seg + '\' + $Nombre)
}

# ---------------------------------------------------------------------------
# Respaldo
# ---------------------------------------------------------------------------

function Guardar-Respaldo {
    if (-not $script:RespaldoArchivo) { return }
    $doc = [ordered]@{
        Producto = $script:Marca
        Version  = $script:Version
        Equipo   = $env:COMPUTERNAME
        Creado   = $script:InicioCorrida
        Entradas = @($script:RespaldoEntradas.ToArray())
    }
    $json = ConvertTo-Json -InputObject $doc -Depth 8
    [IO.File]::WriteAllText($script:RespaldoArchivo, $json, (New-Object System.Text.UTF8Encoding($true)))
}

# Agrega una entrada y la guarda en disco antes de que se haga el cambio.
# Si no se puede guardar, lanza el error y el cambio no se hace.
function Agregar-Respaldo($Entrada) {
    if (-not $script:RespaldoArchivo) { throw 'No hay archivo de respaldo abierto: no se aplica ningún cambio.' }
    $Entrada['Fecha'] = (Get-Date).ToString('s')
    [void]$script:RespaldoEntradas.Add($Entrada)
    Guardar-Respaldo
}

function Respaldar-Reg([string]$ControlId, [string]$Ruta, [string]$Nombre) {
    $clave = ('REG|' + $Ruta + '|' + $Nombre).ToLowerInvariant()
    if ($script:ClavesRespaldadas.ContainsKey($clave)) { return }
    $antes = Leer-Reg $Ruta $Nombre
    $creada = $null
    if (-not $antes.ClaveExiste) { $creada = Primera-ClaveFaltante $Ruta }
    $entrada = [ordered]@{
        Tipo         = 'Registro'
        Control      = $ControlId
        Ruta         = $Ruta
        Nombre       = $Nombre
        ClaveExistia = [bool]$antes.ClaveExiste
        ValorExistia = [bool]$antes.Existe
        TipoValor    = $antes.Tipo
        Valor        = (Valor-ParaJson $antes.Tipo $antes.Valor)
        ClaveCreada  = $creada
    }
    Agregar-Respaldo $entrada
    $script:ClavesRespaldadas[$clave] = $true
}

function Fijar-Reg {
    param([string]$ControlId, [string]$Ruta, [string]$Nombre, $Valor, [string]$Tipo = 'DWord')
    Respaldar-Reg $ControlId $Ruta $Nombre
    Escribir-RegCrudo $Ruta $Nombre $Valor $Tipo
    Escribir ('    Registro: {0}\{1} = {2} ({3})' -f $Ruta, $Nombre, (Formatear-Valor $Valor), $Tipo) 'CAMBIO'
}

# ---------------------------------------------------------------------------
# Servicios
# ---------------------------------------------------------------------------

function Texto-Inicio($Start, [bool]$Demorado) {
    switch ([string]$Start) {
        '0' { return 'Arranque' }
        '1' { return 'Sistema' }
        '2' { if ($Demorado) { return 'Automático (demorado)' } return 'Automático' }
        '3' { return 'Manual' }
        '4' { return 'Deshabilitado' }
        default { return 'Desconocido' }
    }
}

function Leer-Servicio([string]$Nombre) {
    $ruta = 'HKLM:\SYSTEM\CurrentControlSet\Services\' + $Nombre
    $st = Leer-Reg $ruta 'Start'
    if (-not $st.Existe) { return $null }
    $del = Leer-Reg $ruta 'DelayedAutostart'
    $demorado = ($del.Existe -and ([int]$del.Valor -eq 1))
    $svc = Get-Service -Name $Nombre -ErrorAction SilentlyContinue
    $estado = 'Desconocido'
    $corriendo = $false
    if ($svc) {
        $corriendo = ($svc.Status -eq 'Running')
        if ($corriendo) { $estado = 'En ejecución' } else { $estado = 'Detenido' }
    }
    return [pscustomobject]@{
        Nombre    = $Nombre
        Start     = [int]$st.Valor
        Demorado  = $demorado
        Corriendo = $corriendo
        Texto     = ('Inicio: {0}. Estado: {1}.' -f (Texto-Inicio ([int]$st.Valor) $demorado), $estado)
    }
}

function Deshabilitar-Servicio {
    param([string]$ControlId, [string]$Nombre, [switch]$SinDetener)
    $s = Leer-Servicio $Nombre
    if ($null -eq $s) { throw ('El servicio ' + $Nombre + ' no existe.') }
    Agregar-Respaldo ([ordered]@{
        Tipo      = 'Servicio'
        Control   = $ControlId
        Nombre    = $Nombre
        Start     = $s.Start
        Demorado  = $s.Demorado
        Corriendo = $s.Corriendo
    })
    $r = Invocar-Nativo (Ruta-Sistema 'sc.exe') @('config', $Nombre, 'start=', 'disabled')
    if ($r.Codigo -ne 0) { throw ('sc.exe config {0} falló (código {1}): {2}' -f $Nombre, $r.Codigo, $r.Salida) }
    Escribir ('    Servicio {0}: inicio deshabilitado.' -f $Nombre) 'CAMBIO'
    if ($s.Corriendo -and -not $SinDetener) {
        Stop-Service -Name $Nombre -Force -ErrorAction Stop
        Escribir ('    Servicio {0}: detenido.' -f $Nombre) 'CAMBIO'
    }
}

# ---------------------------------------------------------------------------
# Entorno: tipo de equipo, dominio y acceso remoto en uso
# ---------------------------------------------------------------------------

function Obtener-AccesoRemoto {
    $puerto = 3389
    try {
        $v = Leer-Reg $script:RutaRdpTcp 'PortNumber'
        if ($v.Existe) { $puerto = [int]$v.Valor }
    } catch { }
    $rdp = $false
    if ($env:SESSIONNAME -like 'RDP-*') { $rdp = $true }
    try {
        $con = @(Get-NetTCPConnection -LocalPort $puerto -State Established -ErrorAction Stop)
        if ($con.Count -gt 0) { $rdp = $true }
    } catch { }
    $winrm = $false
    if ($null -ne $PSSenderInfo) { $winrm = $true }
    try {
        $con2 = @(Get-NetTCPConnection -LocalPort 5985, 5986 -State Established -ErrorAction Stop)
        if ($con2.Count -gt 0) { $winrm = $true }
    } catch { }
    return @{ RdpEnUso = $rdp; RdpPuerto = $puerto; WinRmEnUso = $winrm }
}

function Obtener-Entorno {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem
    $sb = $null
    try { $sb = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch { $sb = $null }
    $acceso = Obtener-AccesoRemoto
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return [pscustomobject]@{
        Equipo        = $env:COMPUTERNAME
        Sistema       = [string]$os.Caption
        Version       = [string]$os.Version
        Build         = [int]$os.BuildNumber
        EsServidor    = ([int]$os.ProductType -ne 1)
        EsDC          = ([int]$os.ProductType -eq 2)
        EnDominio     = [bool]$cs.PartOfDomain
        Dominio       = [string]$cs.Domain
        SecureBoot    = $sb
        RdpEnUso      = $acceso.RdpEnUso
        RdpPuerto     = $acceso.RdpPuerto
        WinRmEnUso    = $acceso.WinRmEnUso
        UsuarioNombre = $id.Name
        UsuarioSid    = $id.User.Value
    }
}

function Texto-TipoEquipo {
    $E = $script:Entorno
    if ($E.EsDC) { return 'Windows Server (controlador de dominio)' }
    if ($E.EsServidor) { return 'Windows Server' }
    return 'Windows cliente'
}

function Mostrar-Entorno {
    $E = $script:Entorno
    Escribir ('Equipo: {0}' -f $E.Equipo)
    Escribir ('Sistema: {0} (versión {1}, compilación {2})' -f $E.Sistema, $E.Version, $E.Build)
    Escribir ('Tipo: {0}' -f (Texto-TipoEquipo))
    Escribir ('Usuario: {0}' -f $E.UsuarioNombre)
    if ($E.EnDominio) {
        Escribir ('Unido al dominio {0}. Una GPO de dominio puede pisar la configuración local en el próximo refresco de directivas: lo que se corrija acá conviene llevarlo también a la GPO.' -f $E.Dominio) 'AVISO'
    } else {
        Escribir 'No está unido a un dominio (grupo de trabajo).'
    }
    if ($E.EsDC) {
        Escribir 'Es un controlador de dominio: los cambios de autenticación afectan a toda la red. Aplicar solo con plan y ventana de mantenimiento.' 'AVISO'
    }
    if ($E.RdpEnUso) {
        Escribir ('Hay una sesión de Escritorio remoto en uso (puerto {0}). Ningún control la corta: RDP no se apaga y el firewall solo se activa si hay una regla que la permite.' -f $E.RdpPuerto) 'AVISO'
    }
    if ($E.WinRmEnUso) {
        Escribir 'Hay una sesión de PowerShell remoto (WinRM) en uso. El firewall solo se activa si hay una regla que la permite.' 'AVISO'
    }
    Write-Host ''
}

# ---------------------------------------------------------------------------
# Controles de registro genéricos
# ---------------------------------------------------------------------------

function Evaluar-ItemReg($Item) {
    $r = Leer-Reg $Item.Ruta $Item.Nombre
    $efectivo = $null
    $texto = ''
    if ($r.Existe) {
        $efectivo = $r.Valor
        $texto = Formatear-Valor $r.Valor
    } elseif ($null -ne $Item.PorDefecto) {
        $efectivo = $Item.PorDefecto
        $texto = 'sin definir (por defecto ' + (Formatear-Valor $Item.PorDefecto) + ')'
    } else {
        $texto = 'sin definir'
    }
    $ok = $false
    if ($null -ne $efectivo) {
        if ($null -ne $Item.Aceptados) {
            $ok = (@($Item.Aceptados | ForEach-Object { [string]$_ }) -contains [string]$efectivo)
        } elseif ($null -ne $Item.Minimo) {
            $ok = ([int64]$efectivo -ge [int64]$Item.Minimo)
        } else {
            $ok = ((Formatear-Valor $efectivo) -eq (Formatear-Valor $Item.Valor))
        }
    }
    return @{ Ok = $ok; Texto = $texto; Corto = (Nombre-Corto $Item.Ruta $Item.Nombre) }
}

function Texto-EsperadoRegistro($Items) {
    $partes = @()
    foreach ($it in @($Items)) {
        $corto = Nombre-Corto $it.Ruta $it.Nombre
        if ($null -ne $it.Aceptados) {
            $partes += ('{0} = {1}' -f $corto, ((@($it.Aceptados) | ForEach-Object { [string]$_ }) -join ' o '))
        } elseif ($null -ne $it.Minimo) {
            $partes += ('{0} >= {1}' -f $corto, $it.Minimo)
        } else {
            $partes += ('{0} = {1}' -f $corto, (Formatear-Valor $it.Valor))
        }
    }
    return ($partes -join '; ')
}

function Evaluar-Registro($c) {
    $partes = @()
    $todo = $true
    foreach ($it in @($c.Registro)) {
        $ev = Evaluar-ItemReg $it
        if (-not $ev.Ok) { $todo = $false }
        $partes += ('{0} = {1}' -f $ev.Corto, $ev.Texto)
    }
    $estado = 'No cumple'
    if ($todo) { $estado = 'Cumple' }
    return (Resultado $estado ($partes -join '; ') '')
}

function Aplicar-Registro($c) {
    foreach ($it in @($c.Registro)) {
        $ev = Evaluar-ItemReg $it
        if (-not $ev.Ok) {
            $tipo = 'DWord'
            if ($it.Tipo) { $tipo = $it.Tipo }
            Fijar-Reg $c.Id $it.Ruta $it.Nombre $it.Valor $tipo
        }
    }
}

function Simular-Registro($c) {
    $partes = @()
    foreach ($it in @($c.Registro)) {
        $ev = Evaluar-ItemReg $it
        if (-not $ev.Ok) {
            $partes += ('{0}: {1} -> {2}' -f $ev.Corto, $ev.Texto, (Formatear-Valor $it.Valor))
        }
    }
    return ($partes -join '; ')
}

function Nuevo-Control([hashtable]$D) {
    $c = [ordered]@{
        Id               = ''
        Titulo           = ''
        PorQue           = ''
        Categoria        = ''
        Esperado         = ''
        Riesgo           = 'Bajo'
        RiesgoDetalle    = ''
        Revertible       = $true
        NotaReversion    = ''
        SoloAuditoria    = $false
        RequiereReinicio = $false
        Registro         = $null
        Condicion        = $null
        Leer             = $null
        Aplicar          = $null
        Cambio           = ''
    }
    foreach ($k in @($D.Keys)) { $c[$k] = $D[$k] }
    if ($null -ne $c.Registro) {
        if ($null -eq $c.Leer) { $c.Leer = { param($c) Evaluar-Registro $c } }
        if ($null -eq $c.Aplicar) { $c.Aplicar = { param($c) Aplicar-Registro $c } }
        if (-not $c.Esperado) { $c.Esperado = Texto-EsperadoRegistro $c.Registro }
    }
    if ($c.SoloAuditoria) {
        $c.Aplicar = $null
        $c.Revertible = $false
    }
    return [pscustomobject]$c
}

function Texto-Revertible($c) {
    if ($c.SoloAuditoria) { return 'No aplica (solo auditoría)' }
    if ($c.Revertible) { return 'Sí' }
    return 'No'
}

# ---------------------------------------------------------------------------
# Lecturas específicas
# ---------------------------------------------------------------------------

function Probar-ReglaEntrante([int]$Puerto) {
    $bits = 0
    try {
        foreach ($p in @(Get-NetConnectionProfile -ErrorAction Stop)) {
            switch ([string]$p.NetworkCategory) {
                'DomainAuthenticated' { $bits = $bits -bor 1 }
                'Private'             { $bits = $bits -bor 2 }
                'Public'              { $bits = $bits -bor 4 }
            }
        }
    } catch { }
    if ($bits -eq 0) { $bits = 7 }
    $reglas = @(Get-NetFirewallRule -PolicyStore ActiveStore -Direction Inbound -Enabled True -Action Allow -ErrorAction Stop)
    $filtros = @{}
    try {
        foreach ($f in @($reglas | Get-NetFirewallPortFilter -ErrorAction Stop)) { $filtros[[string]$f.InstanceID] = $f }
    } catch { }
    foreach ($r in $reglas) {
        $perfil = [int]$r.Profile
        if (($perfil -ne 0) -and (($perfil -band $bits) -ne $bits)) { continue }
        $f = $filtros[[string]$r.InstanceID]
        if ($null -eq $f) {
            try { $f = $r | Get-NetFirewallPortFilter -ErrorAction Stop } catch { continue }
        }
        $proto = [string]$f.Protocol
        if (($proto -ne 'TCP') -and ($proto -ne '6')) { continue }
        foreach ($lp in @($f.LocalPort)) {
            $t = [string]$lp
            if ($t -eq [string]$Puerto) { return $true }
            if ($t -match '^(\d+)-(\d+)$') {
                if (($Puerto -ge [int]$Matches[1]) -and ($Puerto -le [int]$Matches[2])) { return $true }
            }
        }
    }
    return $false
}

function Estado-Smb1 {
    $r = @{ Componente = ''; ServidorApagado = $false; ClienteApagado = $false; Mrxsmb10Existe = $false; Mrxsmb10Start = $null; Dependencia = $false }
    try {
        $f = Get-WindowsOptionalFeature -Online -FeatureName 'SMB1Protocol' -ErrorAction Stop
        if ($f) { $r.Componente = [string]$f.State }
    } catch { }
    if ($r.Componente -like 'Disabled*') {
        $r.ServidorApagado = $true
        $r.ClienteApagado = $true
        return $r
    }
    $srvActivo = $null
    try { $srvActivo = [bool](Get-SmbServerConfiguration -ErrorAction Stop).EnableSMB1Protocol } catch { }
    if ($null -eq $srvActivo) {
        $v = Leer-Reg $script:RutaLanmanServer 'SMB1'
        $srvActivo = -not ($v.Existe -and ([int]$v.Valor -eq 0))
    }
    $r.ServidorApagado = -not $srvActivo
    $st = Leer-Reg 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10' 'Start'
    if ($st.Existe) {
        $r.Mrxsmb10Existe = $true
        $r.Mrxsmb10Start = [int]$st.Valor
    }
    $dep = Leer-Reg $script:RutaLanmanWks 'DependOnService'
    if ($dep.Existe) { $r.Dependencia = (@($dep.Valor) -contains 'MRxSmb10') }
    if (-not $r.Mrxsmb10Existe) {
        $r.ClienteApagado = $true
    } else {
        $r.ClienteApagado = (($r.Mrxsmb10Start -eq 4) -and (-not $r.Dependencia))
    }
    return $r
}

function Leer-Defender {
    $st = $null
    try { $st = Get-MpComputerStatus -ErrorAction Stop } catch {
        return @{ Disponible = $false; Motivo = 'Microsoft Defender no está disponible en este equipo (módulo o servicio ausente).' }
    }
    $modo = ''
    if ($st.PSObject.Properties['AMRunningMode']) { $modo = [string]$st.AMRunningMode }
    if ($modo -and ($modo -ne 'Normal')) {
        return @{ Disponible = $false; Motivo = ('Defender funciona en modo "{0}": otro antivirus es el principal y es el que hay que revisar.' -f $modo) }
    }
    if (-not $st.AntivirusEnabled) {
        $otros = @()
        try {
            $otros = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop |
                Where-Object { $_.displayName -notlike '*Defender*' } | ForEach-Object { [string]$_.displayName })
        } catch { }
        if ($otros.Count -gt 0) {
            return @{ Disponible = $false; Motivo = ('El antivirus principal es de terceros: ' + ($otros -join ', ') + '.') }
        }
    }
    $pref = Get-MpPreference -ErrorAction Stop
    $tamper = $false
    if ($st.PSObject.Properties['IsTamperProtected']) { $tamper = [bool]$st.IsTamperProtected }
    return @{ Disponible = $true; Estado = $st; Pref = $pref; Tamper = $tamper }
}

function Leer-Auditoria {
    $tmp = Join-Path $env:TEMP ('gh-auditpol-' + [guid]::NewGuid().ToString('N') + '.csv')
    $mapa = @{}
    try {
        $r = Invocar-Nativo (Ruta-Sistema 'auditpol.exe') @('/backup', ('/file:' + $tmp))
        if (($r.Codigo -ne 0) -or -not (Test-Path -LiteralPath $tmp)) {
            throw ('auditpol /backup falló (código {0}): {1}' -f $r.Codigo, $r.Salida)
        }
        $lineas = @(Get-Content -LiteralPath $tmp | Where-Object { $_ -and $_.Trim() })
        if ($lineas.Count -gt 1) {
            $filas = $lineas[1..($lineas.Count - 1)] | ConvertFrom-Csv -Header 'Equipo', 'Destino', 'Subcategoria', 'Guid', 'Inclusion', 'Exclusion', 'Valor'
            foreach ($f in $filas) {
                $g = [string]$f.Guid
                if ($g -match '^\{?([0-9A-Fa-f\-]{36})\}?$') {
                    $v = 0
                    if ([string]$f.Valor -match '^\d+$') { $v = [int]$f.Valor }
                    $mapa[$Matches[1].ToUpperInvariant()] = $v
                }
            }
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    return $mapa
}

function Texto-Auditoria([int]$Valor) {
    switch ($Valor) {
        1 { return 'aciertos' }
        2 { return 'errores' }
        3 { return 'aciertos y errores' }
        default { return 'sin auditoría' }
    }
}

function Fijar-Auditoria([string]$Guid, [int]$Valor) {
    $s = 'disable'; if ($Valor -band 1) { $s = 'enable' }
    $f = 'disable'; if ($Valor -band 2) { $f = 'enable' }
    $r = Invocar-Nativo (Ruta-Sistema 'auditpol.exe') @('/set', ('/subcategory:{' + $Guid + '}'), ('/success:' + $s), ('/failure:' + $f))
    if ($r.Codigo -ne 0) { throw ('auditpol /set falló para {0} (código {1}): {2}' -f $Guid, $r.Codigo, $r.Salida) }
}

function Leer-PoliticaCuentas {
    $tmp = Join-Path $env:TEMP ('gh-secedit-' + [guid]::NewGuid().ToString('N') + '.inf')
    $pol = @{}
    try {
        $r = Invocar-Nativo (Ruta-Sistema 'secedit.exe') @('/export', '/cfg', $tmp, '/areas', 'SECURITYPOLICY', '/quiet')
        if (-not (Test-Path -LiteralPath $tmp)) { throw ('secedit /export no generó el archivo (código {0}).' -f $r.Codigo) }
        $seccion = ''
        foreach ($l in (Get-Content -LiteralPath $tmp)) {
            $t = $l.Trim()
            if ($t -match '^\[(.+)\]$') { $seccion = $Matches[1]; continue }
            if (($seccion -eq 'System Access') -and ($t -match '^(\w+)\s*=\s*(-?\d+)')) { $pol[$Matches[1]] = [int]$Matches[2] }
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    return $pol
}

function Valor-Politica($Pol, [string]$Clave) {
    if ($Pol.ContainsKey($Clave)) { return [int]$Pol[$Clave] }
    return 0
}

function Faltantes-Politica($Pol) {
    $o = $script:PoliticaObjetivo
    $f = @()
    $min = Valor-Politica $Pol 'MinimumPasswordLength'
    $his = Valor-Politica $Pol 'PasswordHistorySize'
    $umb = Valor-Politica $Pol 'LockoutBadCount'
    $dur = Valor-Politica $Pol 'LockoutDuration'
    $ven = Valor-Politica $Pol 'ResetLockoutCount'
    if ($min -lt $o.MinimumPasswordLength) { $f += 'MinimumPasswordLength' }
    if ($his -lt $o.PasswordHistorySize) { $f += 'PasswordHistorySize' }
    if (($umb -lt 1) -or ($umb -gt $o.LockoutBadCount)) { $f += 'LockoutBadCount' }
    if (($dur -ne -1) -and ($dur -lt $o.LockoutDuration)) { $f += 'LockoutDuration' }
    if ($ven -lt $o.ResetLockoutCount) { $f += 'ResetLockoutCount' }
    return , $f
}

function Texto-Politica($Pol) {
    $dur = Valor-Politica $Pol 'LockoutDuration'
    $durTxt = [string]$dur + ' min'
    if ($dur -eq -1) { $durTxt = 'hasta que un administrador la desbloquee' }
    return ('Largo mínimo {0}; historial {1}; bloqueo tras {2} intentos; duración {3}; ventana {4} min' -f `
        (Valor-Politica $Pol 'MinimumPasswordLength'), (Valor-Politica $Pol 'PasswordHistorySize'),
        (Valor-Politica $Pol 'LockoutBadCount'), $durTxt, (Valor-Politica $Pol 'ResetLockoutCount'))
}

function Net-Accounts([string]$Argumento) {
    $r = Invocar-Nativo (Ruta-Sistema 'net.exe') @('accounts', $Argumento)
    if ($r.Codigo -ne 0) { throw ('net accounts {0} falló (código {1}): {2}' -f $Argumento, $r.Codigo, $r.Salida) }
    Escribir ('    net accounts {0}' -f $Argumento) 'CAMBIO'
}

function Leer-Invitado {
    $u = @(Get-CimInstance -ClassName Win32_UserAccount -Filter 'LocalAccount=True' -ErrorAction Stop |
        Where-Object { [string]$_.SID -match '^S-1-5-21-.+-501$' })
    if ($u.Count -eq 0) { return $null }
    return $u[0]
}

function Buscar-PowerShell2 {
    $encontradas = @()
    foreach ($n in @('MicrosoftWindowsPowerShellV2Root', 'MicrosoftWindowsPowerShellV2')) {
        try {
            $f = Get-WindowsOptionalFeature -Online -FeatureName $n -ErrorAction Stop
            if ($f -and $f.State) { $encontradas += [pscustomobject]@{ Nombre = $n; Estado = [string]$f.State } }
        } catch { }
    }
    return , $encontradas
}

function Leer-TamanoLog([string]$Nombre) {
    $l = Get-WinEvent -ListLog $Nombre -ErrorAction Stop
    return [int64]$l.MaximumSizeInBytes
}

function Motivo-ImpresionEnUso {
    $pudoVerRoles = $false
    try {
        Import-Module ServerManager -ErrorAction Stop
        $roles = @(Get-WindowsFeature -Name 'Print-Server', 'RDS-RD-Server' -ErrorAction Stop | Where-Object { $_.Installed })
        $pudoVerRoles = $true
        foreach ($x in $roles) {
            if ($x.Name -eq 'Print-Server') { return 'El servidor tiene el rol de Servidor de impresión.' }
            if ($x.Name -eq 'RDS-RD-Server') { return 'Es un Host de sesión de Escritorio remoto: los usuarios necesitan la cola para imprimir.' }
        }
    } catch { }
    if (-not $pudoVerRoles) { return 'No se pudieron leer los roles del servidor; por precaución no se evalúa.' }
    try {
        $comp = @(Get-Printer -ErrorAction Stop | Where-Object { $_.Shared })
        if ($comp.Count -gt 0) { return ('Hay {0} impresoras compartidas en este servidor.' -f $comp.Count) }
    } catch { }
    return $null
}

function Leer-UltimoParche {
    $ultimo = $null
    $fuente = ''
    try {
        foreach ($h in @(Get-HotFix -ErrorAction Stop)) {
            $d = $null
            try { if ($h.InstalledOn) { $d = [datetime]$h.InstalledOn } } catch { $d = $null }
            if ($d -and (($null -eq $ultimo) -or ($d -gt $ultimo))) { $ultimo = $d; $fuente = [string]$h.HotFixID }
        }
    } catch { }
    # Historial local del agente de Windows Update (no consulta en línea).
    # Se descartan definiciones de antivirus, herramienta de software
    # malintencionado y actualizaciones sin número KB (controladores).
    try {
        $sesion = New-Object -ComObject Microsoft.Update.Session
        $buscador = $sesion.CreateUpdateSearcher()
        $total = $buscador.GetTotalHistoryCount()
        if ($total -gt 0) {
            $hist = $buscador.QueryHistory(0, [Math]::Min($total, 100))
            foreach ($u in $hist) {
                $t = [string]$u.Title
                if ($t -notmatch 'KB\d{6,}') { continue }
                if ($t -match 'KB2267602|KB2461484|KB4052623|KB915597|KB890830') { continue }
                if (($u.Operation -eq 1) -and (($u.ResultCode -eq 2) -or ($u.ResultCode -eq 3))) {
                    $d = [datetime]$u.Date
                    if (($null -eq $ultimo) -or ($d -gt $ultimo)) { $ultimo = $d; $fuente = $t }
                }
            }
        }
    } catch { }
    return @{ Fecha = $ultimo; Fuente = $fuente }
}

# ---------------------------------------------------------------------------
# Catálogo de controles
# ---------------------------------------------------------------------------

function Construir-Controles {
    $E = $script:Entorno
    $L = New-Object System.Collections.ArrayList

    # WH-01 Firewall
    $r01 = 'Bajo'
    $d01 = 'En equipos de usuario casi nunca rompe nada: Windows ya trae reglas para lo habitual.'
    if ($E.EsServidor) {
        $r01 = 'Medio'
        $d01 = 'En servidores, un servicio que hoy responde porque el firewall está apagado y no tiene regla propia deja de recibir conexiones. Revisar las reglas de entrada antes.'
    }
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-01'; Categoria = 'Red'
        Titulo = 'Firewall de Windows activo en todos los perfiles'
        PorQue = 'Con un perfil apagado, cualquier servicio que escuche queda expuesto a la red.'
        Esperado = 'Dominio, Privado y Público activos'
        Riesgo = $r01; RiesgoDetalle = $d01
        Cambio = 'Activar los perfiles apagados. Si hay una sesión remota en uso y no existe una regla que la permita, no se toca.'
        Leer = {
            param($c)
            $nombres = @{ Domain = 'Dominio'; Private = 'Privado'; Public = 'Público' }
            $partes = @()
            $todos = $true
            foreach ($p in @(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop)) {
                $on = ([string]$p.Enabled -eq 'True')
                if (-not $on) { $todos = $false }
                $n = [string]$p.Name
                if ($nombres.ContainsKey($n)) { $n = $nombres[$n] }
                $partes += ('{0}: {1}' -f $n, (Texto-SiNo $on))
            }
            $det = ''
            if ((-not $todos) -and $script:Entorno.EnDominio) { $det = 'Si una GPO lo apaga, activarlo en local no alcanza.' }
            $estado = 'No cumple'
            if ($todos) { $estado = 'Cumple' }
            return (Resultado $estado ($partes -join '; ') $det)
        }
        Aplicar = {
            param($c)
            if ($script:Entorno.RdpEnUso) {
                if (-not (Probar-ReglaEntrante $script:Entorno.RdpPuerto)) {
                    throw ('OMITIDO: hay una sesión RDP en uso y no se encontró una regla de entrada habilitada para el puerto {0}. Activar el firewall podría cortarla. Crear la regla y volver a correr.' -f $script:Entorno.RdpPuerto)
                }
            }
            if ($script:Entorno.WinRmEnUso) {
                if (-not ((Probar-ReglaEntrante 5985) -or (Probar-ReglaEntrante 5986))) {
                    throw 'OMITIDO: hay una sesión WinRM en uso y no se encontró una regla de entrada para 5985/5986. Activar el firewall podría cortarla.'
                }
            }
            foreach ($p in @(Get-NetFirewallProfile -ErrorAction Stop)) {
                if ([string]$p.Enabled -ne 'True') {
                    Agregar-Respaldo ([ordered]@{ Tipo = 'Firewall'; Control = $c.Id; Perfil = [string]$p.Name; Enabled = [string]$p.Enabled })
                    Set-NetFirewallProfile -Profile $p.Name -Enabled True -ErrorAction Stop
                    Escribir ('    Firewall: perfil {0} activado.' -f $p.Name) 'CAMBIO'
                }
            }
        }
    }))

    # WH-02 SMBv1
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-02'; Categoria = 'Red'
        Titulo = 'SMBv1 apagado (servidor y cliente)'
        PorQue = 'SMBv1 no tiene protecciones modernas y es la puerta de gusanos como WannaCry.'
        Esperado = 'Servidor SMB sin SMB1; controlador mrxsmb10 deshabilitado'
        Riesgo = 'Medio'
        RiesgoDetalle = 'Rompe el acceso desde o hacia equipos que solo hablan SMBv1: NAS viejos, multifunción que escanean a carpeta, Windows XP o 2003 y aplicaciones antiguas.'
        RequiereReinicio = $true
        NotaReversion = 'Se vuelve atrás desde el respaldo; el cliente SMB1 vuelve a cargar después de reiniciar.'
        Cambio = 'Servidor: EnableSMB1Protocol = falso. Cliente: quitar MRxSmb10 de las dependencias de LanmanWorkstation y deshabilitar mrxsmb10. No se desinstala el componente.'
        Leer = {
            param($c)
            $s = Estado-Smb1
            if ($s.Componente -like 'Disabled*') { return (Resultado 'Cumple' ('Componente SMB1 no instalado (' + $s.Componente + ')') '') }
            $txt = ('Servidor SMB1: {0}; cliente SMB1: {1}' -f (Texto-SiNo (-not $s.ServidorApagado)), (Texto-SiNo (-not $s.ClienteApagado)))
            if ($s.Componente) { $txt += ('; componente: ' + $s.Componente) }
            $estado = 'No cumple'
            if ($s.ServidorApagado -and $s.ClienteApagado) { $estado = 'Cumple' }
            return (Resultado $estado $txt '')
        }
        Aplicar = {
            param($c)
            $s = Estado-Smb1
            if (-not $s.ServidorApagado) {
                Respaldar-Reg $c.Id $script:RutaLanmanServer 'SMB1'
                $hecho = $false
                try {
                    Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force -ErrorAction Stop
                    $hecho = $true
                } catch { }
                if (-not $hecho) { Escribir-RegCrudo $script:RutaLanmanServer 'SMB1' 0 'DWord' }
                Escribir '    Servidor SMB: SMB1 apagado.' 'CAMBIO'
            }
            if (-not $s.ClienteApagado) {
                $dep = Leer-Reg $script:RutaLanmanWks 'DependOnService'
                if ($dep.Existe) {
                    $actual = @($dep.Valor)
                    $nueva = @($actual | Where-Object { $_ -and ($_ -ine 'MRxSmb10') })
                    if ($nueva.Count -ne $actual.Count) {
                        Fijar-Reg $c.Id $script:RutaLanmanWks 'DependOnService' $nueva 'MultiString'
                    }
                }
                if ($s.Mrxsmb10Existe -and ($s.Mrxsmb10Start -ne 4)) {
                    Deshabilitar-Servicio $c.Id 'mrxsmb10' -SinDetener
                }
            }
        }
    }))

    # WH-03 Firma SMB
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-03'; Categoria = 'Red'
        Titulo = 'Firma SMB requerida (servidor y cliente)'
        PorQue = 'Sin firma, un atacante en la red puede reenviar la autenticación (NTLM relay) o alterar el tráfico SMB.'
        Riesgo = 'Medio'
        RiesgoDetalle = 'Equipos o NAS que no firman SMB dejan de conectar; en servidores de archivos con mucho tráfico baja algo el rendimiento.'
        Registro = @(
            @{ Ruta = $script:RutaLanmanServer;   Nombre = 'RequireSecuritySignature'; Valor = 1; PorDefecto = 0 },
            @{ Ruta = $script:RutaLanmanServer;   Nombre = 'EnableSecuritySignature';  Valor = 1; PorDefecto = 0 },
            @{ Ruta = $script:RutaLanmanWksParam; Nombre = 'RequireSecuritySignature'; Valor = 1; PorDefecto = 0 },
            @{ Ruta = $script:RutaLanmanWksParam; Nombre = 'EnableSecuritySignature';  Valor = 1; PorDefecto = 1 }
        )
        RequiereReinicio = $true
    }))

    # WH-04 LLMNR
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-04'; Categoria = 'Red'
        Titulo = 'LLMNR apagado'
        PorQue = 'Herramientas como Responder contestan consultas LLMNR y se quedan con hashes de contraseñas.'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Solo afecta redes sin DNS que resuelven nombres por difusión; con DNS o dominio no se nota.'
        Registro = @(
            @{ Ruta = $script:RutaDnsPol; Nombre = 'EnableMulticast'; Valor = 0 }
        )
    }))

    # WH-05 NetBIOS
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-05'; Categoria = 'Red'
        Titulo = 'NetBIOS sobre TCP/IP apagado'
        PorQue = 'NetBIOS (NBT-NS) se abusa igual que LLMNR para robar hashes y además expone el nombre del equipo y sesiones.'
        Esperado = 'NetBIOS deshabilitado en todos los adaptadores con IP'
        Riesgo = 'Medio'
        RiesgoDetalle = 'Rompe la resolución de nombres cortos sin DNS, el examinador de red y aplicaciones o NAS viejos que dependen de NetBIOS.'
        NotaReversion = 'Se vuelve atrás desde el respaldo; el valor restaurado se toma al reiniciar o al reiniciar el adaptador.'
        Cambio = 'Poner NetbiosOptions = 2 en cada adaptador con IP que no lo tenga.'
        Leer = {
            param($c)
            $ad = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -ErrorAction Stop)
            if ($ad.Count -eq 0) { return (Resultado 'No aplica' 'Sin adaptadores con IP' '') }
            $mal = @($ad | Where-Object { [int]$_.TcpipNetbiosOptions -ne 2 })
            $txt = ('{0} de {1} adaptadores con NetBIOS apagado' -f ($ad.Count - $mal.Count), $ad.Count)
            if ($mal.Count -eq 0) { return (Resultado 'Cumple' $txt '') }
            $det = 'Con NetBIOS activo: ' + ((@($mal | ForEach-Object { [string]$_.Description })) -join ', ')
            return (Resultado 'No cumple' $txt $det)
        }
        Aplicar = {
            param($c)
            $ad = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -ErrorAction Stop)
            foreach ($a in $ad) {
                if ([int]$a.TcpipNetbiosOptions -eq 2) { continue }
                $ruta = $script:RutaNetBT + '\Tcpip_' + [string]$a.SettingID
                Respaldar-Reg $c.Id $ruta 'NetbiosOptions'
                $ok = $false
                try {
                    $res = Invoke-CimMethod -InputObject $a -MethodName SetTcpipNetbios -Arguments @{ TcpipNetbiosOptions = [uint32]2 } -ErrorAction Stop
                    if (($res.ReturnValue -eq 0) -or ($res.ReturnValue -eq 1)) { $ok = $true }
                } catch { }
                if (-not $ok) { Escribir-RegCrudo $ruta 'NetbiosOptions' 2 'DWord' }
                Escribir ('    NetBIOS apagado en: {0}' -f $a.Description) 'CAMBIO'
            }
        }
    }))

    # WH-06 WDigest
    $porDefWd = $null
    if ($E.Build -ge 9600) { $porDefWd = 0 }
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-06'; Categoria = 'Credenciales'
        Titulo = 'WDigest sin credenciales en claro'
        PorQue = 'Con WDigest activo, la contraseña queda legible en la memoria de LSASS y Mimikatz la levanta.'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Solo afecta aplicaciones muy viejas que autentican por HTTP Digest con la sesión de Windows.'
        Registro = @(
            @{ Ruta = $script:RutaWDigest; Nombre = 'UseLogonCredential'; Valor = 0; PorDefecto = $porDefWd }
        )
    }))

    # WH-07 RunAsPPL
    $valorPpl = 1
    $revPpl = $true
    $notaPpl = 'Se vuelve atrás desde el respaldo y requiere reinicio.'
    if ($E.Build -ge 22621) {
        $valorPpl = 2
        $notaPpl = 'Se usa el valor 2 (sin bloqueo UEFI): se vuelve atrás desde el respaldo y requiere reinicio.'
    } elseif ($E.SecureBoot -eq $true) {
        $revPpl = $false
        $notaPpl = 'En esta versión, con Secure Boot, Windows guarda la protección en una variable UEFI: borrar el valor del registro no la apaga. Para quitarla hace falta la herramienta de exclusión de LSA de Microsoft.'
    }
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-07'; Categoria = 'Credenciales'
        Titulo = 'Protección de LSA (RunAsPPL)'
        PorQue = 'Ejecuta LSASS como proceso protegido y evita que se lea su memoria para robar credenciales.'
        Riesgo = 'Medio'
        RiesgoDetalle = 'Complementos de LSA o controladores sin firma de Microsoft (algunos lectores de tarjeta, tokens, agentes de terceros) dejan de cargar.'
        Revertible = $revPpl; NotaReversion = $notaPpl
        RequiereReinicio = $true
        Registro = @(
            @{ Ruta = $script:RutaLsa; Nombre = 'RunAsPPL'; Valor = $valorPpl; Aceptados = @(1, 2) }
        )
    }))

    # WH-08 NoLMHash
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-08'; Categoria = 'Credenciales'
        Titulo = 'No guardar el hash LM'
        PorQue = 'El hash LM se rompe en minutos; no debe guardarse en la SAM.'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Prácticamente nada lo usa hoy. Los hashes LM ya guardados desaparecen en el próximo cambio de contraseña.'
        Registro = @(
            @{ Ruta = $script:RutaLsa; Nombre = 'NoLMHash'; Valor = 1; PorDefecto = 1 }
        )
    }))

    # WH-09 LmCompatibilityLevel
    $d09 = 'Equipos, NAS, impresoras o aplicaciones que solo hablan LM o NTLMv1 dejan de autenticar contra este equipo y desde él.'
    if ($E.EsDC) { $d09 += ' En un controlador de dominio rechaza NTLMv1 de toda la red: auditar antes los eventos de NTLM.' }
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-09'; Categoria = 'Credenciales'
        Titulo = 'Solo NTLMv2 (LmCompatibilityLevel 5)'
        PorQue = 'LM y NTLMv1 se descifran o se reenvían con facilidad.'
        Riesgo = 'Alto'; RiesgoDetalle = $d09
        Registro = @(
            @{ Ruta = $script:RutaLsa; Nombre = 'LmCompatibilityLevel'; Valor = 5; PorDefecto = 3 }
        )
    }))

    # WH-10 UAC
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-10'; Categoria = 'Cuentas'
        Titulo = 'Control de cuentas de usuario (UAC) activo y en escritorio seguro'
        PorQue = 'Sin UAC todo lo que corre un administrador corre con privilegios completos.'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Los administradores ven más avisos de elevación. Si UAC estaba apagado, alguna aplicación vieja que escribe en carpetas del sistema puede quejarse.'
        RequiereReinicio = $true
        Registro = @(
            @{ Ruta = $script:RutaSistemaPol; Nombre = 'EnableLUA';                  Valor = 1; PorDefecto = 1 },
            @{ Ruta = $script:RutaSistemaPol; Nombre = 'ConsentPromptBehaviorAdmin'; Valor = 2; PorDefecto = 5; Aceptados = @(1, 2) },
            @{ Ruta = $script:RutaSistemaPol; Nombre = 'PromptOnSecureDesktop';      Valor = 1; PorDefecto = 1 }
        )
    }))

    # WH-11 Defender tiempo real
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-11'; Categoria = 'Antimalware'
        Titulo = 'Microsoft Defender con protección en tiempo real'
        PorQue = 'Sin tiempo real, el malware se detecta recién en un análisis programado, si es que llega.'
        Esperado = 'Protección en tiempo real activa'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Puede subir el uso de disco o frenar aplicaciones que escriben mucho; si pasa, se agregan exclusiones puntuales.'
        Cambio = 'Set-MpPreference -DisableRealtimeMonitoring falso'
        Leer = {
            param($c)
            $d = Leer-Defender
            if (-not $d.Disponible) { return (Resultado 'No aplica' '-' $d.Motivo) }
            $on = ([bool]$d.Estado.RealTimeProtectionEnabled -and -not [bool]$d.Pref.DisableRealtimeMonitoring)
            $det = ''
            $pol = Leer-Reg ($script:RutaDefenderPol + '\Real-Time Protection') 'DisableRealtimeMonitoring'
            if ($pol.Existe -and ([int]$pol.Valor -eq 1)) { $det = 'Una directiva lo desactiva: corregirlo en la GPO o en la directiva local.' }
            elseif ((-not $on) -and $d.Tamper) { $det = 'La protección contra alteraciones está activa: el cambio puede requerir hacerse desde Seguridad de Windows.' }
            $estado = 'No cumple'
            if ($on) { $estado = 'Cumple' }
            return (Resultado $estado ('Tiempo real: ' + (Texto-SiNo $on)) $det)
        }
        Aplicar = {
            param($c)
            $d = Leer-Defender
            if (-not $d.Disponible) { throw ('OMITIDO: ' + $d.Motivo) }
            Agregar-Respaldo ([ordered]@{ Tipo = 'Defender'; Control = $c.Id; Preferencia = 'DisableRealtimeMonitoring'; Valor = [bool]$d.Pref.DisableRealtimeMonitoring })
            Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction Stop
            Escribir '    Defender: protección en tiempo real activada.' 'CAMBIO'
        }
    }))

    # WH-12 Defender PUA
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-12'; Categoria = 'Antimalware'
        Titulo = 'Microsoft Defender bloquea aplicaciones potencialmente no deseadas (PUA)'
        PorQue = 'Bloquea adware, mineros e instaladores con regalos que no son virus pero abren la puerta.'
        Esperado = 'PUAProtection = 1 (activado)'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Puede bloquear herramientas legítimas que vienen empaquetadas con extras o utilidades de administración que Defender marca como PUA.'
        Cambio = 'Set-MpPreference -PUAProtection 1'
        Leer = {
            param($c)
            $d = Leer-Defender
            if (-not $d.Disponible) { return (Resultado 'No aplica' '-' $d.Motivo) }
            $v = [int]$d.Pref.PUAProtection
            $txt = @{ 0 = 'apagado'; 1 = 'activado'; 2 = 'solo auditoría' }[$v]
            if (-not $txt) { $txt = [string]$v }
            $estado = 'No cumple'
            if ($v -eq 1) { $estado = 'Cumple' }
            return (Resultado $estado ('PUAProtection = {0} ({1})' -f $v, $txt) '')
        }
        Aplicar = {
            param($c)
            $d = Leer-Defender
            if (-not $d.Disponible) { throw ('OMITIDO: ' + $d.Motivo) }
            Agregar-Respaldo ([ordered]@{ Tipo = 'Defender'; Control = $c.Id; Preferencia = 'PUAProtection'; Valor = [int]$d.Pref.PUAProtection })
            Set-MpPreference -PUAProtection 1 -ErrorAction Stop
            Escribir '    Defender: bloqueo de PUA activado.' 'CAMBIO'
        }
    }))

    # WH-13 Registro de PowerShell
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-13'; Categoria = 'Registro y auditoría'
        Titulo = 'Registro de bloques de script y de módulos de PowerShell'
        PorQue = 'Deja en el registro de eventos el código PowerShell que se ejecutó, incluso si venía ofuscado.'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Más volumen en el registro PowerShell/Operational. Scripts que traen contraseñas escritas quedan registrados (visibles para administradores).'
        Registro = @(
            @{ Ruta = ($script:RutaPsPol + '\ScriptBlockLogging');       Nombre = 'EnableScriptBlockLogging'; Valor = 1 },
            @{ Ruta = ($script:RutaPsPol + '\ModuleLogging');            Nombre = 'EnableModuleLogging';      Valor = 1 },
            @{ Ruta = ($script:RutaPsPol + '\ModuleLogging\ModuleNames'); Nombre = '*';                       Valor = '*'; Tipo = 'String' }
        )
    }))

    # WH-14 PowerShell 2.0
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-14'; Categoria = 'Sistema'
        Titulo = 'PowerShell 2.0 quitado'
        PorQue = 'PowerShell 2.0 no registra bloques de script ni pasa por AMSI: se usa para saltear la auditoría.'
        Esperado = 'Característica PowerShell 2.0 deshabilitada'
        Riesgo = 'Medio'
        RiesgoDetalle = 'Scripts o productos viejos que llaman a powershell.exe -Version 2 dejan de funcionar (algunos instaladores y agentes antiguos).'
        NotaReversion = 'Se vuelve a habilitar desde los archivos locales, sin descargar nada. Si Windows ya quitó esos archivos, no se puede.'
        Cambio = 'Disable-WindowsOptionalFeature de PowerShell 2.0 (sin reiniciar, sin quitar los archivos).'
        Leer = {
            param($c)
            $f = Buscar-PowerShell2
            if ($f.Count -eq 0) { return (Resultado 'No aplica' 'No está presente en este Windows' '') }
            $txt = ((@($f | ForEach-Object { '{0}: {1}' -f $_.Nombre, $_.Estado })) -join '; ')
            $activas = @($f | Where-Object { $_.Estado -notlike 'Disabled*' })
            $estado = 'No cumple'
            if ($activas.Count -eq 0) { $estado = 'Cumple' }
            return (Resultado $estado $txt '')
        }
        Aplicar = {
            param($c)
            $f = Buscar-PowerShell2
            foreach ($x in $f) {
                Agregar-Respaldo ([ordered]@{ Tipo = 'Caracteristica'; Control = $c.Id; Nombre = $x.Nombre; Estado = $x.Estado })
            }
            foreach ($x in $f) {
                $todas = Buscar-PowerShell2
                $actual = @($todas | Where-Object { $_.Nombre -eq $x.Nombre })
                if (($actual.Count -gt 0) -and ($actual[0].Estado -notlike 'Disabled*')) {
                    $res = Disable-WindowsOptionalFeature -Online -FeatureName $x.Nombre -NoRestart -ErrorAction Stop
                    Escribir ('    Característica {0} deshabilitada.' -f $x.Nombre) 'CAMBIO'
                    if ($res -and $res.RestartNeeded) { Escribir '    Windows pide reiniciar para completar el cambio.' 'AVISO' }
                }
            }
        }
    }))

    # WH-15 Política de auditoría
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-15'; Categoria = 'Registro y auditoría'
        Titulo = 'Política de auditoría avanzada'
        PorQue = 'Sin estos eventos (inicios de sesión, cuentas, cambios de directiva, privilegios, procesos) el SOC no ve un ataque.'
        Esperado = 'Subcategorías clave auditadas según la línea base y SCENoApplyLegacyAuditPolicy = 1'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Más eventos en el registro de Seguridad (por eso va junto con WH-17). Uso de privilegios confidenciales genera bastante volumen.'
        Cambio = 'auditpol /set para cada subcategoría que falte, sumando lo que ya estaba auditado (no se apaga nada).'
        Leer = {
            param($c)
            $m = Leer-Auditoria
            $faltan = @()
            foreach ($o in $script:AuditoriaObjetivo) {
                $v = 0
                if ($m.ContainsKey($o.Guid)) { $v = [int]$m[$o.Guid] }
                if (($v -band $o.Valor) -ne $o.Valor) { $faltan += ('{0} ({1}, se espera {2})' -f $o.Nombre, (Texto-Auditoria $v), (Texto-Auditoria $o.Valor)) }
            }
            $leg = Leer-Reg $script:RutaLsa 'SCENoApplyLegacyAuditPolicy'
            $legOk = ($leg.Existe -and ([int]$leg.Valor -eq 1))
            $total = $script:AuditoriaObjetivo.Count
            $txt = ('{0} de {1} subcategorías al nivel esperado; forzar subcategorías: {2}' -f ($total - $faltan.Count), $total, (Texto-SiNo $legOk))
            $det = ''
            if ($faltan.Count -gt 0) { $det = 'Faltan: ' + ($faltan -join '; ') }
            if ($script:Entorno.EnDominio) { $det = ($det + ' Una GPO de auditoría avanzada del dominio pisa lo local.').Trim() }
            $estado = 'No cumple'
            if (($faltan.Count -eq 0) -and $legOk) { $estado = 'Cumple' }
            return (Resultado $estado $txt $det)
        }
        Aplicar = {
            param($c)
            $leg = Leer-Reg $script:RutaLsa 'SCENoApplyLegacyAuditPolicy'
            if (-not ($leg.Existe -and ([int]$leg.Valor -eq 1))) { Fijar-Reg $c.Id $script:RutaLsa 'SCENoApplyLegacyAuditPolicy' 1 'DWord' }
            $m = Leer-Auditoria
            foreach ($o in $script:AuditoriaObjetivo) {
                $v = 0
                if ($m.ContainsKey($o.Guid)) { $v = [int]$m[$o.Guid] }
                if (($v -band $o.Valor) -ne $o.Valor) {
                    Agregar-Respaldo ([ordered]@{ Tipo = 'Auditoria'; Control = $c.Id; Guid = $o.Guid; Nombre = $o.Nombre; Valor = $v })
                    $nuevo = ($v -bor $o.Valor)
                    Fijar-Auditoria $o.Guid $nuevo
                    Escribir ('    Auditoría: {0} = {1}' -f $o.Nombre, (Texto-Auditoria $nuevo)) 'CAMBIO'
                }
            }
        }
    }))

    # WH-16 Línea de comandos en 4688
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-16'; Categoria = 'Registro y auditoría'
        Titulo = 'Línea de comandos en el evento 4688 (creación de procesos)'
        PorQue = 'Sin la línea de comandos, el evento dice qué programa corrió pero no qué hizo.'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Si alguien pasa contraseñas como argumento, quedan en el registro de Seguridad. Necesita WH-15 para que haya eventos 4688.'
        Registro = @(
            @{ Ruta = $script:RutaAuditPol; Nombre = 'ProcessCreationIncludeCmdLine_Enabled'; Valor = 1 }
        )
    }))

    # WH-17 Tamaño de los registros
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-17'; Categoria = 'Registro y auditoría'
        Titulo = 'Tamaño mínimo de los registros de eventos'
        PorQue = 'Un registro chico se sobrescribe en horas y la evidencia de un incidente se pierde.'
        Esperado = 'Seguridad 192 MB; PowerShell operativo 64 MB; Windows PowerShell, Sistema y Aplicación 32 MB'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Usa más disco (unos 350 MB en total como máximo). Solo se agranda: nunca se vacía ni se borra un registro.'
        NotaReversion = 'Volver al tamaño anterior puede fallar si el registro ya creció más que eso; en ese caso se deja como está y no se borra nada.'
        Cambio = 'wevtutil sl <registro> /ms:<bytes> en los que estén por debajo del mínimo.'
        Leer = {
            param($c)
            $chicos = @()
            $partes = @()
            foreach ($l in $script:LogsMinimos) {
                try {
                    $b = Leer-TamanoLog $l.Nombre
                    $partes += ('{0}: {1} MB' -f $l.Etiqueta, [Math]::Round($b / 1MB))
                    if ($b -lt $l.Bytes) { $chicos += ('{0} ({1} MB, mínimo {2} MB)' -f $l.Etiqueta, [Math]::Round($b / 1MB), [Math]::Round($l.Bytes / 1MB)) }
                } catch {
                    $partes += ('{0}: no existe' -f $l.Etiqueta)
                }
            }
            $det = ''
            if ($chicos.Count -gt 0) { $det = 'Por debajo del mínimo: ' + ($chicos -join '; ') }
            $estado = 'No cumple'
            if ($chicos.Count -eq 0) { $estado = 'Cumple' }
            return (Resultado $estado ($partes -join '; ') $det)
        }
        Aplicar = {
            param($c)
            foreach ($l in $script:LogsMinimos) {
                $b = $null
                try { $b = Leer-TamanoLog $l.Nombre } catch { continue }
                if ($b -lt $l.Bytes) {
                    Agregar-Respaldo ([ordered]@{ Tipo = 'RegistroEventos'; Control = $c.Id; Nombre = $l.Nombre; Bytes = $b })
                    $r = Invocar-Nativo (Ruta-Sistema 'wevtutil.exe') @('sl', $l.Nombre, ('/ms:' + $l.Bytes))
                    if ($r.Codigo -ne 0) { throw ('wevtutil sl {0} falló (código {1}): {2}' -f $l.Nombre, $r.Codigo, $r.Salida) }
                    Escribir ('    Registro {0}: máximo {1} MB.' -f $l.Etiqueta, [Math]::Round($l.Bytes / 1MB)) 'CAMBIO'
                }
            }
        }
    }))

    # WH-18 Invitado
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-18'; Categoria = 'Cuentas'
        Titulo = 'Cuenta Invitado deshabilitada'
        PorQue = 'Invitado permite entrar sin contraseña conocida y no deja rastro de quién fue.'
        Esperado = 'Cuenta Invitado (RID 501) deshabilitada'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Solo afecta si alguien usaba Invitado para acceder a recursos compartidos sin usuario.'
        Cambio = 'net user <Invitado> /active:no'
        Condicion = {
            param($c)
            if ($script:Entorno.EsDC) { return 'En un controlador de dominio la cuenta Invitado es del dominio: se gestiona en Active Directory.' }
            return $null
        }
        Leer = {
            param($c)
            $u = Leer-Invitado
            if ($null -eq $u) { return (Resultado 'No aplica' 'No se encontró la cuenta' '') }
            $estado = 'No cumple'
            if ([bool]$u.Disabled) { $estado = 'Cumple' }
            return (Resultado $estado ('{0}: habilitada {1}' -f $u.Name, (Texto-SiNo (-not [bool]$u.Disabled))) '')
        }
        Aplicar = {
            param($c)
            $u = Leer-Invitado
            if ($null -eq $u) { throw 'OMITIDO: no se encontró la cuenta Invitado.' }
            if ([string]$u.SID -eq $script:Entorno.UsuarioSid) { throw 'OMITIDO: es la cuenta con la que se está ejecutando el script.' }
            Agregar-Respaldo ([ordered]@{ Tipo = 'Cuenta'; Control = $c.Id; Sid = [string]$u.SID; Nombre = [string]$u.Name; Habilitada = (-not [bool]$u.Disabled) })
            $r = Invocar-Nativo (Ruta-Sistema 'net.exe') @('user', [string]$u.Name, '/active:no')
            if ($r.Codigo -ne 0) { throw ('net user falló (código {0}): {1}' -f $r.Codigo, $r.Salida) }
            Escribir ('    Cuenta {0} deshabilitada.' -f $u.Name) 'CAMBIO'
        }
    }))

    # WH-19 AutoRun / AutoPlay
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-19'; Categoria = 'Sistema'
        Titulo = 'AutoRun y AutoPlay apagados'
        PorQue = 'Evita que un pendrive o un disco ejecute algo solo al conectarlo.'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Al conectar un medio ya no aparece el menú automático; hay que abrirlo a mano desde el Explorador.'
        Registro = @(
            @{ Ruta = $script:RutaExplorerPol;  Nombre = 'NoDriveTypeAutoRun';     Valor = 255 },
            @{ Ruta = $script:RutaExplorerPol;  Nombre = 'NoAutorun';              Valor = 1 },
            @{ Ruta = $script:RutaExplorerPol2; Nombre = 'NoAutoplayfornonVolume'; Valor = 1 }
        )
    }))

    # WH-20 RDP con NLA
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-20'; Categoria = 'Acceso remoto'
        Titulo = 'Escritorio remoto con autenticación a nivel de red (NLA)'
        PorQue = 'Con NLA hay que autenticarse antes de que el servidor abra una sesión, lo que corta ataques previos al inicio de sesión.'
        Esperado = 'UserAuthentication = 1 (efectivo)'
        Riesgo = 'Bajo'
        RiesgoDetalle = 'Clientes RDP muy viejos (Windows XP sin actualizar, algunos clientes de terceros) no pueden conectar. No apaga RDP ni corta sesiones abiertas.'
        Cambio = 'UserAuthentication = 1 en RDP-Tcp (y en la directiva local si existe con otro valor).'
        Leer = {
            param($c)
            $pol = Leer-Reg $script:RutaTSPol 'UserAuthentication'
            $ws = Leer-Reg $script:RutaRdpTcp 'UserAuthentication'
            $deny = Leer-Reg $script:RutaTS 'fDenyTSConnections'
            $denyPol = Leer-Reg $script:RutaTSPol 'fDenyTSConnections'
            $rdpOn = -not ($deny.Existe -and ([int]$deny.Valor -eq 1))
            if ($denyPol.Existe) { $rdpOn = ([int]$denyPol.Valor -eq 0) }
            $nla = $null
            $origen = ''
            if ($pol.Existe) { $nla = [int]$pol.Valor; $origen = ' (por directiva)' }
            elseif ($ws.Existe) { $nla = [int]$ws.Valor }
            $nlaTxt = 'sin definir'
            if ($null -ne $nla) { $nlaTxt = (Texto-SiNo ($nla -eq 1)) + $origen }
            $det = ''
            if ($script:Entorno.RdpEnUso) { $det = 'Hay una sesión RDP en uso: NLA aplica a las conexiones nuevas, la actual no se corta.' }
            $estado = 'No cumple'
            if ($nla -eq 1) { $estado = 'Cumple' }
            return (Resultado $estado ('RDP habilitado: {0}; NLA: {1}' -f (Texto-SiNo $rdpOn), $nlaTxt) $det)
        }
        Aplicar = {
            param($c)
            $pol = Leer-Reg $script:RutaTSPol 'UserAuthentication'
            if ($pol.Existe -and ([int]$pol.Valor -ne 1)) { Fijar-Reg $c.Id $script:RutaTSPol 'UserAuthentication' 1 'DWord' }
            $ws = Leer-Reg $script:RutaRdpTcp 'UserAuthentication'
            if ((-not $ws.Existe) -or ([int]$ws.Valor -ne 1)) { Fijar-Reg $c.Id $script:RutaRdpTcp 'UserAuthentication' 1 'DWord' }
        }
    }))

    # WH-21 Acceso anónimo
    $r21 = 'Bajo'
    $d21 = 'Aplicaciones muy viejas que listan usuarios o recursos sin autenticarse dejan de hacerlo.'
    if ($E.EsDC) {
        $r21 = 'Medio'
        $d21 = 'En un controlador de dominio puede afectar relaciones de confianza antiguas y aplicaciones heredadas que consultan el dominio en forma anónima.'
    }
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-21'; Categoria = 'Red'
        Titulo = 'Enumeración anónima de SAM y recursos compartidos restringida'
        PorQue = 'Sin esta restricción, cualquiera en la red puede listar usuarios y recursos sin credenciales.'
        Riesgo = $r21; RiesgoDetalle = $d21
        Registro = @(
            @{ Ruta = $script:RutaLsa;          Nombre = 'RestrictAnonymousSAM';      Valor = 1; PorDefecto = 1 },
            @{ Ruta = $script:RutaLsa;          Nombre = 'RestrictAnonymous';         Valor = 1; PorDefecto = 0 },
            @{ Ruta = $script:RutaLsa;          Nombre = 'EveryoneIncludesAnonymous'; Valor = 0; PorDefecto = 0 },
            @{ Ruta = $script:RutaLanmanServer; Nombre = 'RestrictNullSessAccess';    Valor = 1; PorDefecto = 1 }
        )
    }))

    # WH-22 Registro remoto
    $r22 = 'Bajo'
    $d22 = 'Herramientas de inventario o soporte que leen el registro por la red dejan de poder hacerlo.'
    if ($E.EsServidor) {
        $r22 = 'Medio'
        $d22 = 'El Administrador del servidor remoto, los contadores de rendimiento remotos y algunas herramientas de inventario o monitoreo dejan de leer este equipo.'
    }
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-22'; Categoria = 'Servicios'
        Titulo = 'Servicio Registro remoto deshabilitado'
        PorQue = 'Permite leer y cambiar el registro desde la red; se usa para reconocimiento y movimiento lateral.'
        Esperado = 'RemoteRegistry deshabilitado y detenido'
        Riesgo = $r22; RiesgoDetalle = $d22
        Cambio = 'sc.exe config RemoteRegistry start= disabled y detener el servicio.'
        Leer = {
            param($c)
            $s = Leer-Servicio 'RemoteRegistry'
            if ($null -eq $s) { return (Resultado 'No aplica' 'El servicio no existe' '') }
            $estado = 'No cumple'
            if (($s.Start -eq 4) -and (-not $s.Corriendo)) { $estado = 'Cumple' }
            return (Resultado $estado $s.Texto '')
        }
        Aplicar = {
            param($c)
            Deshabilitar-Servicio $c.Id 'RemoteRegistry'
        }
    }))

    # WH-23 Cola de impresión en servidores
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-23'; Categoria = 'Servicios'
        Titulo = 'Cola de impresión apagada en servidores que no imprimen'
        PorQue = 'La cola de impresión tuvo fallas graves (PrintNightmare) y en un servidor sin rol de impresión no hace falta.'
        Esperado = 'Spooler deshabilitado y detenido'
        Riesgo = 'Medio'
        RiesgoDetalle = 'Desde el servidor no se puede imprimir ni administrar impresoras; aplicaciones que generan PDF o informes con una impresora virtual fallan.'
        Cambio = 'sc.exe config Spooler start= disabled y detener el servicio.'
        Condicion = {
            param($c)
            if (-not $script:Entorno.EsServidor) { return 'Solo aplica a Windows Server. En equipos de usuario la cola de impresión hace falta para imprimir.' }
            return (Motivo-ImpresionEnUso)
        }
        Leer = {
            param($c)
            $s = Leer-Servicio 'Spooler'
            if ($null -eq $s) { return (Resultado 'No aplica' 'El servicio no existe' '') }
            $estado = 'No cumple'
            if (($s.Start -eq 4) -and (-not $s.Corriendo)) { $estado = 'Cumple' }
            return (Resultado $estado $s.Texto '')
        }
        Aplicar = {
            param($c)
            Deshabilitar-Servicio $c.Id 'Spooler'
        }
    }))

    # WH-24 Contraseñas y bloqueo
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-24'; Categoria = 'Cuentas'
        Titulo = 'Política de contraseñas y bloqueo de cuentas locales'
        PorQue = 'Contraseñas cortas y sin bloqueo dejan probar claves sin límite.'
        Esperado = ('Largo mínimo {0}; historial {1}; bloqueo tras 1 a {2} intentos; duración y ventana de {3} min o más' -f $script:PoliticaObjetivo.MinimumPasswordLength, $script:PoliticaObjetivo.PasswordHistorySize, $script:PoliticaObjetivo.LockoutBadCount, $script:PoliticaObjetivo.LockoutDuration)
        Riesgo = 'Medio'
        RiesgoDetalle = 'Cuentas de servicio o tareas con una contraseña vieja guardada pueden quedar bloqueadas; el largo mínimo rige en el próximo cambio de contraseña.'
        Cambio = 'net accounts /minpwlen /uniquepw /lockoutthreshold /lockoutduration /lockoutwindow, solo en lo que falte.'
        Condicion = {
            param($c)
            if ($script:Entorno.EsDC) { return 'En un controlador de dominio la política de contraseñas es la del dominio y se gestiona por GPO.' }
            return $null
        }
        Leer = {
            param($c)
            $p = Leer-PoliticaCuentas
            $f = Faltantes-Politica $p
            $det = ''
            if ($f.Count -gt 0) { $det = 'No cumplen: ' + ($f -join ', ') }
            if ($script:Entorno.EnDominio) { $det = ($det + ' Rige para las cuentas locales; las del dominio siguen la GPO del dominio.').Trim() }
            $estado = 'No cumple'
            if ($f.Count -eq 0) { $estado = 'Cumple' }
            return (Resultado $estado (Texto-Politica $p) $det)
        }
        Aplicar = {
            param($c)
            $p = Leer-PoliticaCuentas
            $f = Faltantes-Politica $p
            $o = $script:PoliticaObjetivo
            Agregar-Respaldo ([ordered]@{
                Tipo                  = 'PoliticaCuentas'
                Control               = $c.Id
                MinimumPasswordLength = (Valor-Politica $p 'MinimumPasswordLength')
                PasswordHistorySize   = (Valor-Politica $p 'PasswordHistorySize')
                LockoutBadCount       = (Valor-Politica $p 'LockoutBadCount')
                LockoutDuration       = (Valor-Politica $p 'LockoutDuration')
                ResetLockoutCount     = (Valor-Politica $p 'ResetLockoutCount')
            })
            if ($f -contains 'MinimumPasswordLength') { Net-Accounts ('/minpwlen:' + $o.MinimumPasswordLength) }
            if ($f -contains 'PasswordHistorySize') { Net-Accounts ('/uniquepw:' + $o.PasswordHistorySize) }
            if ($f -contains 'LockoutBadCount') { Net-Accounts ('/lockoutthreshold:' + $o.LockoutBadCount) }
            if ($f -contains 'LockoutDuration') { Net-Accounts ('/lockoutduration:' + $o.LockoutDuration) }
            if ($f -contains 'ResetLockoutCount') { Net-Accounts ('/lockoutwindow:' + $o.ResetLockoutCount) }
        }
    }))

    # WH-25 Actualizaciones (solo auditoría)
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-25'; Categoria = 'Sistema'
        Titulo = 'Actualizaciones de Windows al día'
        PorQue = 'Casi todos los ataques reales usan fallas que ya tienen parche.'
        Esperado = 'Último parche instalado hace 30 días o menos'
        Riesgo = 'Bajo'; RiesgoDetalle = 'Solo auditoría: no cambia nada.'
        SoloAuditoria = $true
        Leer = {
            param($c)
            $u = Leer-UltimoParche
            if ($null -eq $u.Fecha) { return (Resultado 'No cumple' 'No se encontró ningún parche instalado' 'Se revisa el historial local; no se consulta Windows Update en línea.') }
            $dias = [int]((Get-Date) - $u.Fecha).TotalDays
            $txt = ('Último parche hace {0} días ({1}, {2})' -f $dias, $u.Fecha.ToString('yyyy-MM-dd'), $u.Fuente)
            $estado = 'No cumple'
            if ($dias -le 30) { $estado = 'Cumple' }
            return (Resultado $estado $txt 'Se revisa el historial local; no se consulta Windows Update en línea.')
        }
    }))

    # WH-26 BitLocker (solo auditoría)
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-26'; Categoria = 'Sistema'
        Titulo = 'BitLocker en la unidad del sistema'
        PorQue = 'Sin cifrado, un disco robado o un equipo perdido entrega todos los datos.'
        Esperado = ('Protección activa en ' + $env:SystemDrive)
        Riesgo = 'Bajo'; RiesgoDetalle = 'Solo auditoría: no cambia nada. Activarlo requiere guardar la clave de recuperación antes.'
        SoloAuditoria = $true
        Leer = {
            param($c)
            $vol = $null
            try {
                $vol = Get-CimInstance -Namespace 'root/CIMV2/Security/MicrosoftVolumeEncryption' -ClassName Win32_EncryptableVolume -Filter ("DriveLetter='" + $env:SystemDrive + "'") -ErrorAction Stop
            } catch {
                return (Resultado 'No aplica' '-' 'BitLocker no está disponible en esta edición o rol de Windows.')
            }
            if ($null -eq $vol) { return (Resultado 'No cumple' 'La unidad del sistema no figura como cifrable' '') }
            $ps = [int]$vol.ProtectionStatus
            $txt = @{ 0 = 'sin protección'; 1 = 'protegida'; 2 = 'estado desconocido' }[$ps]
            $estado = 'No cumple'
            if ($ps -eq 1) { $estado = 'Cumple' }
            return (Resultado $estado ('{0}: {1}' -f $env:SystemDrive, $txt) '')
        }
    }))

    # WH-27 Secure Boot (solo auditoría)
    [void]$L.Add((Nuevo-Control @{
        Id = 'WH-27'; Categoria = 'Sistema'
        Titulo = 'Arranque seguro (Secure Boot)'
        PorQue = 'Impide que un bootkit cargue antes que Windows.'
        Esperado = 'Secure Boot activo'
        Riesgo = 'Bajo'; RiesgoDetalle = 'Solo auditoría: no cambia nada. Se activa desde el firmware (UEFI) del equipo.'
        SoloAuditoria = $true
        Leer = {
            param($c)
            try {
                $sb = [bool](Confirm-SecureBootUEFI -ErrorAction Stop)
                if ($sb) { return (Resultado 'Cumple' 'UEFI con Secure Boot activo' '') }
                return (Resultado 'No cumple' 'UEFI con Secure Boot apagado' 'Se activa desde la configuración del firmware.')
            } catch {
                return (Resultado 'No cumple' 'Firmware BIOS heredado o sin soporte de Secure Boot' $_.Exception.Message)
            }
        }
    }))

    return , ($L.ToArray())
}

# ---------------------------------------------------------------------------
# Motor: evaluar, aplicar, informar
# ---------------------------------------------------------------------------

function Evaluar-Control($c) {
    try {
        if ($null -ne $c.Condicion) {
            $motivo = (@(& $c.Condicion $c) | Where-Object { $_ }) -join ' '
            if ($motivo) { return (Resultado 'No aplica' '-' $motivo) }
        }
        $salida = @(& $c.Leer $c)
        $res = $null
        foreach ($o in $salida) { if ($o -is [hashtable]) { $res = $o } }
        if ($null -eq $res) { throw 'La lectura no devolvió un resultado.' }
        if (-not $res.ContainsKey('Detalle') -or ($null -eq $res.Detalle)) { $res.Detalle = '' }
        return $res
    } catch {
        return (Resultado 'Error' '-' ('No se pudo leer: ' + $_.Exception.Message))
    }
}

function Color-Estado([string]$Estado) {
    switch ($Estado) {
        'Cumple'    { return 'Green' }
        'No cumple' { return 'Red' }
        'Error'     { return 'Magenta' }
        default     { return 'DarkGray' }
    }
}

function Nueva-Fila($c, $ev) {
    return [pscustomobject]@{
        Control     = $c
        Id          = $c.Id
        Titulo      = $c.Titulo
        Categoria   = $c.Categoria
        Riesgo      = $c.Riesgo
        Revertible  = (Texto-Revertible $c)
        Esperado    = $c.Esperado
        Actual      = $ev.Actual
        Estado      = $ev.Estado
        Detalle     = $ev.Detalle
        Cambio      = ''
        Accion      = ''
        EstadoFinal = ''
        ActualFinal = ''
    }
}

function Evaluar-Lista([object[]]$Lista) {
    $filas = New-Object System.Collections.ArrayList
    foreach ($c in $Lista) {
        $ev = Evaluar-Control $c
        $f = Nueva-Fila $c $ev
        [void]$filas.Add($f)
        $linea = ('  [{0}] {1,-10} {2}' -f $c.Id, $ev.Estado, $c.Titulo)
        if ($script:LogPath) {
            try { Add-Content -LiteralPath $script:LogPath -Value ('{0} [EVAL] {1} | {2} | {3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $linea.Trim(), $ev.Actual, $ev.Detalle) -Encoding UTF8 } catch { }
        }
        Write-Host $linea -ForegroundColor (Color-Estado $ev.Estado)
    }
    return , ($filas.ToArray())
}

function Describir-Cambio($c) {
    if ($null -ne $c.Registro) { return (Simular-Registro $c) }
    if ($c.Cambio -is [scriptblock]) { return [string](& $c.Cambio $c) }
    return [string]$c.Cambio
}

function Calcular-Puntaje([object[]]$Filas, [string]$Campo) {
    $cu = 0; $nc = 0; $er = 0; $na = 0
    foreach ($f in $Filas) {
        switch ([string]$f.$Campo) {
            'Cumple'    { $cu++ }
            'No cumple' { $nc++ }
            'Error'     { $er++ }
            default     { $na++ }
        }
    }
    $tot = $cu + $nc + $er
    $pct = 0
    if ($tot -gt 0) { $pct = [int][Math]::Round(100.0 * $cu / $tot) }
    return @{ Cumple = $cu; NoCumple = $nc; Error = $er; NoAplica = $na; Evaluados = $tot; Porcentaje = $pct }
}

function Mostrar-Puntaje($P, [string]$Etiqueta) {
    $color = 'Red'
    if ($P.Porcentaje -ge 80) { $color = 'Green' } elseif ($P.Porcentaje -ge 60) { $color = 'Yellow' }
    Write-Host ''
    Escribir ('{0}: {1}% ({2} cumplen, {3} no cumplen, {4} con error, {5} no aplican)' -f $Etiqueta, $P.Porcentaje, $P.Cumple, $P.NoCumple, $P.Error, $P.NoAplica) 'INFO' $color
}

function Mostrar-Ficha($Fila) {
    $c = $Fila.Control
    Write-Host ''
    Write-Host ('[{0}] {1}' -f $c.Id, $c.Titulo) -ForegroundColor Cyan
    Write-Host ('  Por qué:     ' + $c.PorQue)
    Write-Host ('  Actual:      ' + $Fila.Actual)
    Write-Host ('  Esperado:    ' + $c.Esperado)
    Write-Host ('  Cambiaría:   ' + (Describir-Cambio $c))
    $colorR = 'Yellow'
    if ($c.Riesgo -eq 'Bajo') { $colorR = 'Green' } elseif ($c.Riesgo -eq 'Alto') { $colorR = 'Red' }
    Write-Host ('  Riesgo:      {0}. {1}' -f $c.Riesgo, $c.RiesgoDetalle) -ForegroundColor $colorR
    $rev = Texto-Revertible $c
    if ($c.NotaReversion) { $rev = $rev + '. ' + $c.NotaReversion }
    Write-Host ('  Revertible:  ' + $rev)
    if ($c.RequiereReinicio) { Write-Host '  Requiere reinicio para tomar efecto.' -ForegroundColor Yellow }
    if ($Fila.Detalle) { Write-Host ('  Nota:        ' + $Fila.Detalle) -ForegroundColor DarkGray }
}

function Html([string]$Texto) {
    return [System.Net.WebUtility]::HtmlEncode([string]$Texto)
}

function Clase-Estado([string]$Estado) {
    switch ($Estado) {
        'Cumple'    { return 'cumple' }
        'No cumple' { return 'nocumple' }
        'Error'     { return 'error' }
        default     { return 'noaplica' }
    }
}

function Escribir-InformeHtml([object[]]$Filas, [string]$NombreModo, [string]$Ruta) {
    $E = $script:Entorno
    $esAplicar = ($NombreModo -eq 'Aplicar')
    $esSimular = ($NombreModo -eq 'Simular')
    $campo = 'Estado'
    if ($esAplicar) { $campo = 'EstadoFinal' }
    $p = Calcular-Puntaje $Filas $campo
    $pAntes = Calcular-Puntaje $Filas 'Estado'
    $dominio = 'No (grupo de trabajo)'
    if ($E.EnDominio) { $dominio = 'Sí: ' + $E.Dominio }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html>')
    [void]$sb.AppendLine('<html lang="es"><head><meta charset="utf-8">')
    [void]$sb.AppendLine('<meta name="viewport" content="width=device-width, initial-scale=1">')
    [void]$sb.AppendLine(('<title>{0} | Hardening de Windows | {1}</title>' -f (Html $script:Titulo), (Html $E.Equipo)))
    [void]$sb.AppendLine('<style>')
    [void]$sb.AppendLine('body{margin:0;font-family:"Segoe UI",Arial,sans-serif;font-size:14px;color:#1b2a3a;background:#f3f6fa}')
    [void]$sb.AppendLine('header{background:#0b2545;color:#fff;padding:24px 32px}')
    [void]$sb.AppendLine('header h1{margin:0;font-size:26px;font-weight:700}')
    [void]$sb.AppendLine('header .sub{margin-top:4px;font-size:15px;color:#9fd0ff}')
    [void]$sb.AppendLine('header .ver{margin-top:6px;font-size:12px;color:#c5d3e3}')
    [void]$sb.AppendLine('main{padding:24px 32px;max-width:1400px}')
    [void]$sb.AppendLine('h2{font-size:18px;color:#0b2545;margin:28px 0 12px}')
    [void]$sb.AppendLine('.resumen{display:flex;flex-wrap:wrap;gap:16px}')
    [void]$sb.AppendLine('.tarjeta{background:#fff;border-radius:8px;padding:16px 20px;min-width:150px;box-shadow:0 1px 3px rgba(11,37,69,.12)}')
    [void]$sb.AppendLine('.tarjeta .num{font-size:30px;font-weight:700;color:#1565c0}')
    [void]$sb.AppendLine('.tarjeta .lbl{font-size:12px;color:#55677a;text-transform:uppercase;letter-spacing:.04em}')
    [void]$sb.AppendLine('.barra{height:12px;background:#dde6f0;border-radius:6px;overflow:hidden;margin-top:10px;width:220px}')
    [void]$sb.AppendLine('.barra div{height:100%;background:#1e88e5}')
    [void]$sb.AppendLine('.entorno{background:#fff;border-radius:8px;padding:12px 20px;box-shadow:0 1px 3px rgba(11,37,69,.12)}')
    [void]$sb.AppendLine('.entorno td{padding:3px 16px 3px 0;font-size:13px}')
    [void]$sb.AppendLine('.entorno td:first-child{color:#55677a}')
    [void]$sb.AppendLine('.aviso{background:#fff6d6;border-radius:8px;padding:10px 16px;margin-top:12px;font-size:13px}')
    [void]$sb.AppendLine('table.controles{width:100%;border-collapse:collapse;background:#fff;border-radius:8px;overflow:hidden;box-shadow:0 1px 3px rgba(11,37,69,.12)}')
    [void]$sb.AppendLine('table.controles th{background:#e6f0fb;color:#0b2545;text-align:left;padding:8px 10px;font-size:12px;text-transform:uppercase;letter-spacing:.03em}')
    [void]$sb.AppendLine('table.controles td{padding:8px 10px;border-top:1px solid #e4eaf1;vertical-align:top;font-size:13px}')
    [void]$sb.AppendLine('.id{font-weight:700;color:#1565c0;white-space:nowrap}')
    [void]$sb.AppendLine('.det{color:#55677a;font-size:12px;margin-top:4px}')
    [void]$sb.AppendLine('.estado{display:inline-block;font-weight:600;font-size:12px;padding:2px 8px;border-radius:10px;white-space:nowrap}')
    [void]$sb.AppendLine('.cumple{background:#e2f4e7;color:#1b6b34}.nocumple{background:#fde6e6;color:#a31b1b}.noaplica{background:#eceff3;color:#4a5866}.error{background:#fff0d9;color:#8a4b00}')
    [void]$sb.AppendLine('.riesgo-Bajo{color:#1b6b34}.riesgo-Medio{color:#8a5a00}.riesgo-Alto{color:#a31b1b;font-weight:600}')
    [void]$sb.AppendLine('footer{padding:16px 32px 32px;font-size:12px;color:#55677a}')
    [void]$sb.AppendLine('</style></head><body>')
    [void]$sb.AppendLine('<header>')
    [void]$sb.AppendLine(('<h1>{0}</h1>' -f (Html $script:Titulo)))
    [void]$sb.AppendLine(('<div class="sub">{0}</div>' -f (Html $script:Subtitulo)))
    [void]$sb.AppendLine(('<div class="ver">Versión {0} · Informe del modo {1} · {2}</div>' -f (Html $script:Version), (Html $NombreModo), (Html (Get-Date -Format 'yyyy-MM-dd HH:mm'))))
    [void]$sb.AppendLine('</header><main>')

    [void]$sb.AppendLine('<div class="resumen">')
    [void]$sb.AppendLine(('<div class="tarjeta"><div class="lbl">Cumplimiento</div><div class="num">{0}%</div><div class="barra"><div style="width:{0}%"></div></div></div>' -f $p.Porcentaje))
    if ($esAplicar) {
        [void]$sb.AppendLine(('<div class="tarjeta"><div class="lbl">Antes de aplicar</div><div class="num">{0}%</div></div>' -f $pAntes.Porcentaje))
    }
    [void]$sb.AppendLine(('<div class="tarjeta"><div class="lbl">Cumple</div><div class="num">{0}</div></div>' -f $p.Cumple))
    [void]$sb.AppendLine(('<div class="tarjeta"><div class="lbl">No cumple</div><div class="num">{0}</div></div>' -f $p.NoCumple))
    [void]$sb.AppendLine(('<div class="tarjeta"><div class="lbl">No aplica</div><div class="num">{0}</div></div>' -f $p.NoAplica))
    [void]$sb.AppendLine(('<div class="tarjeta"><div class="lbl">Error</div><div class="num">{0}</div></div>' -f $p.Error))
    [void]$sb.AppendLine('</div>')
    [void]$sb.AppendLine('<p class="det">El puntaje es la proporción de controles que cumplen sobre los evaluados (cumple, no cumple y error). Los que no aplican no cuentan.</p>')

    [void]$sb.AppendLine('<h2>Equipo</h2><div class="entorno"><table>')
    [void]$sb.AppendLine(('<tr><td>Equipo</td><td>{0}</td></tr>' -f (Html $E.Equipo)))
    [void]$sb.AppendLine(('<tr><td>Sistema</td><td>{0} (versión {1}, compilación {2})</td></tr>' -f (Html $E.Sistema), (Html $E.Version), $E.Build))
    [void]$sb.AppendLine(('<tr><td>Tipo</td><td>{0}</td></tr>' -f (Html (Texto-TipoEquipo))))
    [void]$sb.AppendLine(('<tr><td>Dominio</td><td>{0}</td></tr>' -f (Html $dominio)))
    [void]$sb.AppendLine(('<tr><td>Ejecutado por</td><td>{0}</td></tr>' -f (Html $E.UsuarioNombre)))
    [void]$sb.AppendLine(('<tr><td>Carpeta de la corrida</td><td>{0}</td></tr>' -f (Html $script:CarpetaCorrida)))
    [void]$sb.AppendLine('</table></div>')
    if ($E.EnDominio) {
        [void]$sb.AppendLine('<div class="aviso">El equipo está unido a un dominio: una GPO de dominio puede pisar la configuración local. Lo que se corrija acá conviene llevarlo también a la GPO.</div>')
    }

    [void]$sb.AppendLine('<h2>Controles</h2>')
    [void]$sb.AppendLine('<table class="controles"><thead><tr>')
    [void]$sb.Append('<th>Id</th><th>Control</th><th>Riesgo</th><th>Revertible</th><th>Esperado</th><th>Valor actual</th><th>Estado</th>')
    if ($esSimular) { [void]$sb.Append('<th>Cambiaría</th>') }
    if ($esAplicar) { [void]$sb.Append('<th>Acción</th><th>Valor final</th><th>Estado final</th>') }
    [void]$sb.AppendLine('</tr></thead><tbody>')
    foreach ($f in $Filas) {
        [void]$sb.Append('<tr>')
        [void]$sb.Append(('<td class="id">{0}</td>' -f (Html $f.Id)))
        $det = ''
        if ($f.Detalle) { $det = '<div class="det">' + (Html $f.Detalle) + '</div>' }
        [void]$sb.Append(('<td>{0}<div class="det">{1}</div>{2}</td>' -f (Html $f.Titulo), (Html $f.Categoria), $det))
        [void]$sb.Append(('<td class="riesgo-{0}" title="{1}">{0}</td>' -f (Html $f.Riesgo), (Html $f.Control.RiesgoDetalle)))
        [void]$sb.Append(('<td>{0}</td>' -f (Html $f.Revertible)))
        [void]$sb.Append(('<td>{0}</td>' -f (Html $f.Esperado)))
        [void]$sb.Append(('<td>{0}</td>' -f (Html $f.Actual)))
        [void]$sb.Append(('<td><span class="estado {0}">{1}</span></td>' -f (Clase-Estado $f.Estado), (Html $f.Estado)))
        if ($esSimular) { [void]$sb.Append(('<td>{0}</td>' -f (Html $f.Cambio))) }
        if ($esAplicar) {
            [void]$sb.Append(('<td>{0}</td>' -f (Html $f.Accion)))
            [void]$sb.Append(('<td>{0}</td>' -f (Html $f.ActualFinal)))
            [void]$sb.Append(('<td><span class="estado {0}">{1}</span></td>' -f (Clase-Estado $f.EstadoFinal), (Html $f.EstadoFinal)))
        }
        [void]$sb.AppendLine('</tr>')
    }
    [void]$sb.AppendLine('</tbody></table>')
    [void]$sb.AppendLine('</main>')
    [void]$sb.AppendLine(('<footer>{0} · Versión {1}. Informe generado en el equipo, sin conexión a internet: no se envió ningún dato fuera de él. Valores de referencia: líneas base públicas de seguridad de la industria.</footer>' -f (Html $script:Marca), (Html $script:Version)))
    [void]$sb.AppendLine('</body></html>')
    [IO.File]::WriteAllText($Ruta, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
}

function Escribir-Informes([object[]]$Filas, [string]$NombreModo) {
    $csv = Join-Path $script:CarpetaCorrida 'informe.csv'
    $html = Join-Path $script:CarpetaCorrida 'informe.html'
    $cols = @(
        @{ n = 'Id';           e = { $_.Id } },
        @{ n = 'Control';      e = { $_.Titulo } },
        @{ n = 'Categoría';    e = { $_.Categoria } },
        @{ n = 'Riesgo';       e = { $_.Riesgo } },
        @{ n = 'Revertible';   e = { $_.Revertible } },
        @{ n = 'Esperado';     e = { $_.Esperado } },
        @{ n = 'Valor actual'; e = { $_.Actual } },
        @{ n = 'Estado';       e = { $_.Estado } }
    )
    if ($NombreModo -eq 'Simular') { $cols += @{ n = 'Cambiaría'; e = { $_.Cambio } } }
    if ($NombreModo -eq 'Aplicar') {
        $cols += @{ n = 'Acción';       e = { $_.Accion } }
        $cols += @{ n = 'Valor final';  e = { $_.ActualFinal } }
        $cols += @{ n = 'Estado final'; e = { $_.EstadoFinal } }
    }
    $cols += @{ n = 'Detalle'; e = { $_.Detalle } }
    try {
        $Filas | Select-Object -Property $cols | Export-Csv -LiteralPath $csv -NoTypeInformation -UseCulture -Encoding UTF8
        Escribir ('Informe CSV: ' + $csv) 'OK'
    } catch { Escribir ('No se pudo escribir el CSV: ' + $_.Exception.Message) 'ERROR' }
    try {
        Escribir-InformeHtml $Filas $NombreModo $html
        Escribir ('Informe HTML: ' + $html) 'OK'
    } catch { Escribir ('No se pudo escribir el HTML: ' + $_.Exception.Message) 'ERROR' }
}

# ---------------------------------------------------------------------------
# Carpetas de salida
# ---------------------------------------------------------------------------

function Carpeta-Base {
    $porDefecto = $false
    $base = $Salida
    if (-not $base) {
        $base = Join-Path $env:ProgramData 'AllSafe\Gjallarhorn\hardening'
        $porDefecto = $true
    }
    if (-not (Test-Path -LiteralPath $base)) {
        New-Item -ItemType Directory -Path $base -Force | Out-Null
    }
    if ($porDefecto -and -not $script:BaseProtegida) {
        # Solo Administradores y SYSTEM: un respaldo alterado por otro usuario
        # no debe poder usarse para escribir el registro al restaurar.
        $r = Invocar-Nativo (Ruta-Sistema 'icacls.exe') @($base, '/inheritance:r', '/grant:r', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-18:(OI)(CI)F')
        if ($r.Codigo -ne 0) { Write-Host ('No se pudieron restringir los permisos de ' + $base + ': ' + $r.Salida) -ForegroundColor Yellow }
        $script:BaseProtegida = $true
    }
    return $base
}

function Iniciar-Corrida([string]$NombreModo) {
    $base = Carpeta-Base
    $stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
    $dir = Join-Path $base $stamp
    $i = 1
    while (Test-Path -LiteralPath $dir) { $dir = Join-Path $base ($stamp + '_' + $i); $i++ }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $script:CarpetaCorrida = $dir
    $script:LogPath = Join-Path $dir 'registro.log'
    $script:RespaldoArchivo = $null
    $script:RespaldoEntradas = New-Object System.Collections.ArrayList
    $script:ClavesRespaldadas = @{}
    $script:InicioCorrida = (Get-Date).ToString('s')
    $E = $script:Entorno
    $cab = @(
        ('{0} · versión {1}' -f $script:Marca, $script:Version),
        $script:Subtitulo,
        ('Modo: {0}' -f $NombreModo),
        ('Inicio: {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')),
        ('Equipo: {0} | {1} ({2}) | {3}' -f $E.Equipo, $E.Sistema, $E.Build, (Texto-TipoEquipo)),
        ('Dominio: {0} | Usuario: {1}' -f $(if ($E.EnDominio) { $E.Dominio } else { '(grupo de trabajo)' }), $E.UsuarioNombre),
        ('RDP en uso: {0} | WinRM en uso: {1}' -f (Texto-SiNo $E.RdpEnUso), (Texto-SiNo $E.WinRmEnUso)),
        ('-' * 70)
    )
    Set-Content -LiteralPath $script:LogPath -Value $cab -Encoding UTF8
    Write-Host ''
    Escribir ('Modo {0}. Carpeta de la corrida: {1}' -f $NombreModo, $dir) 'INFO' 'Cyan'
}

# ---------------------------------------------------------------------------
# Modos
# ---------------------------------------------------------------------------

function Modo-Auditar([object[]]$Lista) {
    Iniciar-Corrida 'Auditar'
    Escribir 'Auditoría: se leen los valores actuales. No se cambia nada.' 'INFO' 'Cyan'
    $filas = Evaluar-Lista $Lista
    Mostrar-Puntaje (Calcular-Puntaje $filas 'Estado') 'Cumplimiento'
    Escribir-Informes $filas 'Auditar'
}

function Modo-Simular([object[]]$Lista) {
    Iniciar-Corrida 'Simular'
    Escribir 'Simulación: se muestra qué cambiaría. No se cambia nada.' 'INFO' 'Cyan'
    $filas = Evaluar-Lista $Lista
    foreach ($f in $filas) {
        if (($f.Estado -eq 'No cumple') -and ($null -ne $f.Control.Aplicar)) {
            try { $f.Cambio = Describir-Cambio $f.Control } catch { $f.Cambio = 'No se pudo calcular: ' + $_.Exception.Message }
        } elseif ($f.Estado -eq 'No cumple') {
            $f.Cambio = 'Nada (solo auditoría: se corrige a mano)'
        } else {
            $f.Cambio = 'Nada'
        }
    }
    Write-Host ''
    foreach ($f in $filas) {
        if ($f.Estado -ne 'No cumple') { continue }
        Write-Host ('[{0}] {1}   Riesgo: {2}' -f $f.Id, $f.Titulo, $f.Riesgo) -ForegroundColor Cyan
        Write-Host ('   Actual:     ' + $f.Actual)
        Write-Host ('   Esperado:   ' + $f.Esperado)
        Write-Host ('   Cambiaría:  ' + $f.Cambio) -ForegroundColor Yellow
        Add-Content -LiteralPath $script:LogPath -Value ('{0} [SIM] {1} | actual: {2} | esperado: {3} | cambiaría: {4}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $f.Id, $f.Actual, $f.Esperado, $f.Cambio) -Encoding UTF8
    }
    Mostrar-Puntaje (Calcular-Puntaje $filas 'Estado') 'Cumplimiento actual'
    Escribir-Informes $filas 'Simular'
}

function Modo-Aplicar([object[]]$Lista, [string]$Estrategia) {
    Iniciar-Corrida 'Aplicar'
    $script:RespaldoArchivo = Join-Path $script:CarpetaCorrida 'respaldo.json'
    Guardar-Respaldo
    if ($script:Entorno.EnDominio) {
        Escribir 'Recordatorio: equipo en dominio. Si una GPO define estos valores, en el próximo refresco vuelve a ponerlos.' 'AVISO'
    }
    Escribir 'Paso 1: auditoría previa.' 'INFO' 'Cyan'
    $filas = Evaluar-Lista $Lista
    $cand = @($filas | Where-Object { ($_.Estado -eq 'No cumple') -and ($null -ne $_.Control.Aplicar) })

    $sel = @()
    if ($cand.Count -eq 0) {
        Escribir 'No hay nada para aplicar: lo que se puede corregir ya cumple.' 'OK'
    } elseif ($Estrategia -eq 'UnoPorUno') {
        Escribir ('Paso 2: {0} controles para revisar uno por uno.' -f $cand.Count) 'INFO' 'Cyan'
        foreach ($f in $cand) {
            Mostrar-Ficha $f
            if (Preguntar-SiNo '  Aplicar este control') { $sel += $f } else { $f.Accion = 'Rechazado por el operador' }
        }
    } else {
        $bajos = @($cand | Where-Object { $_.Control.Riesgo -eq 'Bajo' })
        $otros = @($cand | Where-Object { $_.Control.Riesgo -ne 'Bajo' })
        if ($bajos.Count -gt 0) {
            Escribir ('Paso 2: controles de riesgo bajo que se aplicarían ({0}):' -f $bajos.Count) 'INFO' 'Cyan'
            foreach ($f in $bajos) {
                Write-Host ('  [{0}] {1}' -f $f.Id, $f.Titulo) -ForegroundColor White
                Write-Host ('        ' + (Describir-Cambio $f.Control)) -ForegroundColor DarkGray
            }
            if (Preguntar-SiNo 'Aplicar estos controles') { $sel += $bajos } else { foreach ($f in $bajos) { $f.Accion = 'Rechazado por el operador' } }
        }
        if ($otros.Count -gt 0) {
            if ($Estrategia -eq 'Elegidos') {
                Escribir 'Controles de riesgo medio o alto elegidos: se confirman de a uno.' 'AVISO'
                foreach ($f in $otros) {
                    Mostrar-Ficha $f
                    if (Preguntar-SiNo '  Aplicar este control') { $sel += $f } else { $f.Accion = 'Rechazado por el operador' }
                }
            } else {
                Escribir ('Quedan afuera {0} controles de riesgo medio o alto; se aplican solo uno por uno: {1}' -f $otros.Count, ((@($otros | ForEach-Object { $_.Id })) -join ', ')) 'AVISO'
                foreach ($f in $otros) { $f.Accion = 'Riesgo ' + $f.Control.Riesgo + ': solo uno por uno' }
            }
        }
    }

    $reinicio = $false
    if ($sel.Count -gt 0) {
        Write-Host ''
        Escribir ('Paso 3: aplicando {0} controles. Cada valor anterior se guarda en {1} antes de cambiarlo.' -f $sel.Count, $script:RespaldoArchivo) 'INFO' 'Cyan'
        foreach ($f in $sel) {
            Escribir ('[{0}] {1}' -f $f.Id, $f.Titulo) 'INFO' 'White'
            try {
                & $f.Control.Aplicar $f.Control | Out-Null
                $f.Accion = 'Aplicado'
                if ($f.Control.RequiereReinicio) { $reinicio = $true }
            } catch {
                $m = $_.Exception.Message
                if ($m -like 'OMITIDO:*') {
                    $f.Accion = 'Omitido'
                    $f.Detalle = ($f.Detalle + ' ' + $m.Substring(8).Trim()).Trim()
                    Escribir ('    Omitido: ' + $m.Substring(8).Trim()) 'AVISO'
                } else {
                    $f.Accion = 'Error'
                    $f.Detalle = ($f.Detalle + ' Error al aplicar: ' + $m).Trim()
                    Escribir ('    Error al aplicar: ' + $m) 'ERROR'
                }
            }
            $ev = Evaluar-Control $f.Control
            $f.EstadoFinal = $ev.Estado
            $f.ActualFinal = $ev.Actual
            if (($f.Accion -eq 'Aplicado') -and ($ev.Estado -ne 'Cumple') -and $f.Control.RequiereReinicio) {
                $f.Detalle = ($f.Detalle + ' Se verá como cumplido después de reiniciar.').Trim()
            }
            Escribir ('    Verificación: {0} ({1})' -f $ev.Estado, $ev.Actual) 'INFO' (Color-Estado $ev.Estado)
        }
    }

    foreach ($f in $filas) {
        if (-not $f.EstadoFinal) {
            $f.EstadoFinal = $f.Estado
            $f.ActualFinal = $f.Actual
        }
        if (-not $f.Accion) {
            if ($f.Estado -eq 'Cumple') { $f.Accion = 'Ya cumplía' }
            elseif ($f.Estado -eq 'No aplica') { $f.Accion = 'No aplica' }
            elseif ($f.Estado -eq 'Error') { $f.Accion = 'Error de lectura: no se tocó' }
            elseif ($f.Control.SoloAuditoria) { $f.Accion = 'Solo auditoría' }
            else { $f.Accion = 'No seleccionado' }
        }
    }

    Mostrar-Puntaje (Calcular-Puntaje $filas 'Estado') 'Cumplimiento antes'
    Mostrar-Puntaje (Calcular-Puntaje $filas 'EstadoFinal') 'Cumplimiento después'
    Escribir-Informes $filas 'Aplicar'
    Write-Host ''
    if ($script:RespaldoEntradas.Count -gt 0) {
        Escribir ('Respaldo con {0} valores anteriores: {1}' -f $script:RespaldoEntradas.Count, $script:RespaldoArchivo) 'OK'
        Escribir ('Para volver atrás: menú opción 5, o .\Gjallarhorn-Hardening.ps1 -Modo Restaurar -Respaldo "{0}"' -f $script:CarpetaCorrida) 'INFO' 'Cyan'
    } else {
        Escribir 'No se cambió ningún valor: el respaldo quedó vacío.' 'INFO'
    }
    if ($reinicio) {
        Escribir 'Algunos cambios toman efecto después de reiniciar. El script no reinicia el equipo: coordinarlo con el cliente.' 'AVISO'
    }
}

# ---------------------------------------------------------------------------
# Restauración
# ---------------------------------------------------------------------------

function Validar-Entrada($e) {
    switch ([string]$e.Tipo) {
        'Registro' {
            $ok = $false
            foreach ($rx in $script:RutasPermitidas) { if ([string]$e.Ruta -match $rx) { $ok = $true } }
            if (-not $ok) { return ('ruta de registro fuera de las que maneja este script: ' + $e.Ruta) }
            if ($e.ClaveCreada -and -not ([string]$e.Ruta).StartsWith([string]$e.ClaveCreada, [StringComparison]::OrdinalIgnoreCase)) { return 'ClaveCreada no corresponde a la ruta.' }
            if ($e.ClaveCreada -and ([string]$e.ClaveCreada).Split('\').Count -lt 4) { return 'ClaveCreada demasiado alta en el árbol del registro.' }
            if ($e.ValorExistia -and (@('DWord', 'QWord', 'String', 'ExpandString', 'MultiString', 'Binary') -notcontains [string]$e.TipoValor)) { return ('tipo de valor no soportado: ' + $e.TipoValor) }
        }
        'Servicio'        { if ($script:ServiciosPermitidos -notcontains [string]$e.Nombre) { return ('servicio no permitido: ' + $e.Nombre) } }
        'Caracteristica'  { if ($script:CaracteristicasPermitidas -notcontains [string]$e.Nombre) { return ('característica no permitida: ' + $e.Nombre) } }
        'Defender'        { if ($script:DefenderPermitidas -notcontains [string]$e.Preferencia) { return ('preferencia de Defender no permitida: ' + $e.Preferencia) } }
        'RegistroEventos' { if (@($script:LogsMinimos | ForEach-Object { $_.Nombre }) -notcontains [string]$e.Nombre) { return ('registro de eventos no permitido: ' + $e.Nombre) } }
        'Auditoria'       { if ([string]$e.Guid -notmatch '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$') { return 'GUID de auditoría inválido.' } }
        'Firewall'        { if (@('Domain', 'Private', 'Public') -notcontains [string]$e.Perfil) { return ('perfil de firewall inválido: ' + $e.Perfil) } }
        'Cuenta'          { if ([string]$e.Sid -notmatch '^S-1-5-21-[\d\-]+-501$') { return 'solo se restaura la cuenta Invitado.' } }
        'PoliticaCuentas' { }
        default           { return ('tipo de entrada desconocido: ' + $e.Tipo) }
    }
    return $null
}

function Describir-Entrada($e) {
    switch ([string]$e.Tipo) {
        'Registro' {
            if ($e.ValorExistia) { return ('{0}\{1} vuelve a {2} ({3})' -f $e.Ruta, $e.Nombre, (Formatear-Valor $e.Valor), $e.TipoValor) }
            return ('{0}\{1} no existía: se borra' -f $e.Ruta, $e.Nombre)
        }
        'Servicio'        { return ('Servicio {0}: inicio {1}{2}' -f $e.Nombre, (Texto-Inicio $e.Start ([bool]$e.Demorado)), $(if ($e.Corriendo) { ', se vuelve a iniciar' } else { '' })) }
        'Firewall'        { return ('Firewall perfil {0}: Enabled = {1}' -f $e.Perfil, $e.Enabled) }
        'Defender'        { return ('Defender {0} = {1}' -f $e.Preferencia, $e.Valor) }
        'Auditoria'       { return ('Auditoría {0} = {1}' -f $e.Nombre, (Texto-Auditoria ([int]$e.Valor))) }
        'RegistroEventos' { return ('Registro {0}: máximo {1} MB' -f $e.Nombre, [Math]::Round(([int64]$e.Bytes) / 1MB)) }
        'PoliticaCuentas' { return ('Política de cuentas: largo {0}, historial {1}, umbral {2}, duración {3}, ventana {4}' -f $e.MinimumPasswordLength, $e.PasswordHistorySize, $e.LockoutBadCount, $e.LockoutDuration, $e.ResetLockoutCount) }
        'Cuenta'          { return ('Cuenta {0}: habilitada {1}' -f $e.Nombre, (Texto-SiNo ([bool]$e.Habilitada))) }
        'Caracteristica'  { return ('Característica {0}: {1}' -f $e.Nombre, $e.Estado) }
        default           { return ('Entrada ' + $e.Tipo) }
    }
}

function Restaurar-Entrada($e) {
    switch ([string]$e.Tipo) {
        'Registro' {
            if ($e.ValorExistia) {
                Escribir-RegCrudo ([string]$e.Ruta) ([string]$e.Nombre) $e.Valor ([string]$e.TipoValor)
            } else {
                Borrar-ValorReg ([string]$e.Ruta) ([string]$e.Nombre)
                if ((-not $e.ClaveExistia) -and $e.ClaveCreada) { Borrar-ClavesVacias ([string]$e.Ruta) ([string]$e.ClaveCreada) }
            }
        }
        'Servicio' {
            $mapa = @{ 0 = 'boot'; 1 = 'system'; 2 = 'auto'; 3 = 'demand'; 4 = 'disabled' }
            $modoInicio = $mapa[[int]$e.Start]
            if (([int]$e.Start -eq 2) -and [bool]$e.Demorado) { $modoInicio = 'delayed-auto' }
            if (-not $modoInicio) { throw ('valor de inicio desconocido: ' + $e.Start) }
            $r = Invocar-Nativo (Ruta-Sistema 'sc.exe') @('config', [string]$e.Nombre, 'start=', $modoInicio)
            if ($r.Codigo -ne 0) { throw ('sc.exe config falló (código {0}): {1}' -f $r.Codigo, $r.Salida) }
            if ([bool]$e.Corriendo) { Start-Service -Name ([string]$e.Nombre) -ErrorAction Stop }
        }
        'Firewall' {
            Set-NetFirewallProfile -Profile ([string]$e.Perfil) -Enabled ([string]$e.Enabled) -ErrorAction Stop
        }
        'Defender' {
            if ([string]$e.Preferencia -eq 'DisableRealtimeMonitoring') {
                Set-MpPreference -DisableRealtimeMonitoring ([bool]$e.Valor) -ErrorAction Stop
            } else {
                Set-MpPreference -PUAProtection ([int]$e.Valor) -ErrorAction Stop
            }
        }
        'Auditoria' {
            Fijar-Auditoria ([string]$e.Guid) ([int]$e.Valor)
        }
        'RegistroEventos' {
            $r = Invocar-Nativo (Ruta-Sistema 'wevtutil.exe') @('sl', [string]$e.Nombre, ('/ms:' + [int64]$e.Bytes))
            if ($r.Codigo -ne 0) { throw ('wevtutil no pudo achicar el registro sin vaciarlo; se deja como está (código {0}): {1}' -f $r.Codigo, $r.Salida) }
        }
        'PoliticaCuentas' {
            $errores = @()
            $dur = [int]$e.LockoutDuration
            if ($dur -eq -1) { $dur = 0 }
            $pasos = @(
                ('/minpwlen:' + [int]$e.MinimumPasswordLength),
                ('/uniquepw:' + [int]$e.PasswordHistorySize),
                ('/lockoutthreshold:' + [int]$e.LockoutBadCount)
            )
            if ([int]$e.LockoutBadCount -gt 0) {
                # Primero la ventana y después la duración: la ventana no puede superar a la duración.
                $pasos += ('/lockoutwindow:' + [int]$e.ResetLockoutCount)
                $pasos += ('/lockoutduration:' + $dur)
            }
            foreach ($a in $pasos) {
                try { Net-Accounts $a } catch { $errores += $_.Exception.Message }
            }
            if ($errores.Count -gt 0) { throw ($errores -join ' | ') }
        }
        'Cuenta' {
            $u = @(Get-CimInstance -ClassName Win32_UserAccount -Filter 'LocalAccount=True' -ErrorAction Stop | Where-Object { [string]$_.SID -eq [string]$e.Sid })
            if ($u.Count -eq 0) { throw 'la cuenta ya no existe.' }
            $act = 'no'
            if ([bool]$e.Habilitada) { $act = 'yes' }
            $r = Invocar-Nativo (Ruta-Sistema 'net.exe') @('user', [string]$u[0].Name, ('/active:' + $act))
            if ($r.Codigo -ne 0) { throw ('net user falló (código {0}): {1}' -f $r.Codigo, $r.Salida) }
        }
        'Caracteristica' {
            if ([string]$e.Estado -notlike 'Disabled*') {
                Enable-WindowsOptionalFeature -Online -FeatureName ([string]$e.Nombre) -All -NoRestart -LimitAccess -ErrorAction Stop | Out-Null
            }
        }
    }
}

function Elegir-Respaldo {
    $base = Carpeta-Base
    $opciones = @()
    foreach ($d in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        $arch = Join-Path $d.FullName 'respaldo.json'
        if (-not (Test-Path -LiteralPath $arch)) { continue }
        try {
            $doc = Get-Content -LiteralPath $arch -Raw -Encoding UTF8 | ConvertFrom-Json
            $n = @($doc.Entradas).Count
            if ($n -eq 0) { continue }
            $marca = ''
            if (Test-Path -LiteralPath (Join-Path $d.FullName 'restaurado.txt')) { $marca = ' (ya restaurado)' }
            $opciones += [pscustomobject]@{ Carpeta = $d.FullName; Nombre = $d.Name; Entradas = $n; Marca = $marca }
        } catch { }
        if ($opciones.Count -ge 20) { break }
    }
    if ($opciones.Count -eq 0) {
        Write-Host ('No hay respaldos con cambios en ' + $base) -ForegroundColor Yellow
        return $null
    }
    Write-Host ''
    Write-Host 'Respaldos disponibles (el más nuevo primero):' -ForegroundColor Cyan
    for ($i = 0; $i -lt $opciones.Count; $i++) {
        Write-Host ('  {0,2}. {1}  ({2} valores){3}' -f ($i + 1), $opciones[$i].Nombre, $opciones[$i].Entradas, $opciones[$i].Marca)
    }
    Write-Host '   0. Volver'
    while ($true) {
        $r = Read-Host 'Elegí un número'
        $n = 0
        if ([int]::TryParse($r, [ref]$n)) {
            if ($n -eq 0) { return $null }
            if (($n -ge 1) -and ($n -le $opciones.Count)) { return $opciones[$n - 1].Carpeta }
        }
        Write-Host 'Número inválido.' -ForegroundColor Yellow
    }
}

function Modo-Restaurar([string]$Origen) {
    if (-not $Origen) {
        $Origen = Elegir-Respaldo
        if (-not $Origen) { return }
    }
    $archivo = $Origen
    if (Test-Path -LiteralPath $Origen -PathType Container) { $archivo = Join-Path $Origen 'respaldo.json' }
    if (-not (Test-Path -LiteralPath $archivo -PathType Leaf)) {
        Write-Host ('No se encontró el respaldo: ' + $archivo) -ForegroundColor Red
        return
    }
    $carpetaRespaldo = Split-Path -Parent $archivo
    $doc = $null
    try { $doc = Get-Content -LiteralPath $archivo -Raw -Encoding UTF8 | ConvertFrom-Json } catch {
        Write-Host ('El respaldo no se pudo leer: ' + $_.Exception.Message) -ForegroundColor Red
        return
    }
    $entradas = @($doc.Entradas)

    Iniciar-Corrida 'Restaurar'
    Escribir ('Respaldo: {0}' -f $archivo)
    Escribir ('Creado: {0} en el equipo {1}, versión {2}' -f $doc.Creado, $doc.Equipo, $doc.Version)
    if ($entradas.Count -eq 0) { Escribir 'El respaldo no tiene valores: no hay nada que restaurar.' 'AVISO'; return }
    if ([string]$doc.Equipo -ne $env:COMPUTERNAME) {
        Escribir ('El respaldo es del equipo {0} y este es {1}.' -f $doc.Equipo, $env:COMPUTERNAME) 'AVISO'
        if (-not (Preguntar-SiNo 'Restaurar igual')) { Escribir 'Restauración cancelada.' 'AVISO'; return }
    }
    if (Test-Path -LiteralPath (Join-Path $carpetaRespaldo 'restaurado.txt')) {
        Escribir 'Este respaldo ya se restauró antes. Volver a hacerlo pisa lo que se haya cambiado después.' 'AVISO'
    }

    Write-Host ''
    Escribir ('Se van a restaurar {0} valores, en orden inverso al que se aplicaron:' -f $entradas.Count) 'INFO' 'Cyan'
    for ($i = $entradas.Count - 1; $i -ge 0; $i--) {
        $e = $entradas[$i]
        $inv = Validar-Entrada $e
        $txt = ('  [{0}] {1}' -f $e.Control, (Describir-Entrada $e))
        if ($inv) { Write-Host ($txt + '  (se salta: ' + $inv + ')') -ForegroundColor Red } else { Write-Host $txt }
    }
    if (-not (Preguntar-SiNo 'Restaurar estos valores')) { Escribir 'Restauración cancelada por el operador.' 'AVISO'; return }

    $filas = @()
    $ok = 0; $mal = 0
    for ($i = $entradas.Count - 1; $i -ge 0; $i--) {
        $e = $entradas[$i]
        $desc = Describir-Entrada $e
        $inv = Validar-Entrada $e
        $resultado = 'Restaurado'
        $detalle = ''
        if ($inv) {
            $resultado = 'Saltado'
            $detalle = $inv
            $mal++
            Escribir ('[{0}] Saltado: {1} ({2})' -f $e.Control, $desc, $inv) 'ERROR'
        } else {
            try {
                Restaurar-Entrada $e
                $ok++
                Escribir ('[{0}] Restaurado: {1}' -f $e.Control, $desc) 'OK'
            } catch {
                $resultado = 'Error'
                $detalle = $_.Exception.Message
                $mal++
                Escribir ('[{0}] Error: {1} ({2})' -f $e.Control, $desc, $detalle) 'ERROR'
            }
        }
        $filas += [pscustomobject]@{ Control = $e.Control; Tipo = $e.Tipo; Valor = $desc; Resultado = $resultado; Detalle = $detalle }
    }
    $csv = Join-Path $script:CarpetaCorrida 'restauracion.csv'
    try {
        $filas | Export-Csv -LiteralPath $csv -NoTypeInformation -UseCulture -Encoding UTF8
        Escribir ('Detalle de la restauración: ' + $csv) 'OK'
    } catch { Escribir ('No se pudo escribir el CSV: ' + $_.Exception.Message) 'ERROR' }
    try {
        Set-Content -LiteralPath (Join-Path $carpetaRespaldo 'restaurado.txt') -Encoding UTF8 -Value ('Restaurado el {0} por {1}. Corrida: {2}. Correctos: {3}. Con problemas: {4}.' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $script:Entorno.UsuarioNombre, $script:CarpetaCorrida, $ok, $mal)
    } catch { }
    Write-Host ''
    if ($mal -eq 0) { Escribir ('Restauración completa: {0} valores.' -f $ok) 'OK' }
    else { Escribir ('Restauración con problemas: {0} correctos, {1} con error o saltados. Ver el registro.' -f $ok, $mal) 'AVISO' }
    Escribir 'Algunos valores (SMB, NetBIOS, LSA, UAC) toman efecto después de reiniciar.' 'INFO'
}

# ---------------------------------------------------------------------------
# Selección de controles y menú
# ---------------------------------------------------------------------------

function Normalizar-Ids([string[]]$Ids) {
    $out = @()
    foreach ($x in $Ids) {
        foreach ($p in ([string]$x -split '[,;\s]+')) {
            if (-not $p) { continue }
            $t = $p.Trim().ToUpperInvariant()
            if ($t -match '^(WH-?)?(\d{1,2})$') { $out += ('WH-{0:D2}' -f [int]$Matches[2]) } else { $out += $t }
        }
    }
    return , $out
}

function Seleccionar-Controles([string[]]$Ids) {
    if (-not $Ids -or ($Ids.Count -eq 0)) { return , $script:TodosLosControles }
    $norm = Normalizar-Ids $Ids
    $conocidos = @($script:TodosLosControles | ForEach-Object { $_.Id })
    $desconocidos = @($norm | Where-Object { $conocidos -notcontains $_ })
    if ($desconocidos.Count -gt 0) { throw ('Controles desconocidos: ' + ($desconocidos -join ', ') + '. Válidos: WH-01 a WH-' + ('{0:D2}' -f $conocidos.Count) + '.') }
    return , @($script:TodosLosControles | Where-Object { $norm -contains $_.Id })
}

function Mostrar-Menu {
    while ($true) {
        Write-Host ''
        Write-Host ('{0} · menú' -f $script:Titulo) -ForegroundColor Cyan
        Write-Host '  1. Auditar (no cambia nada)'
        Write-Host '  2. Simular (muestra qué cambiaría, no cambia nada)'
        Write-Host '  3. Aplicar todos los de riesgo bajo'
        Write-Host '  4. Aplicar uno por uno, con confirmación'
        Write-Host '  5. Restaurar desde un respaldo'
        Write-Host '  6. Salir'
        $op = Read-Host 'Opción'
        try {
            switch ($op.Trim()) {
                '1' { Modo-Auditar $script:TodosLosControles }
                '2' { Modo-Simular $script:TodosLosControles }
                '3' { Modo-Aplicar $script:TodosLosControles 'Bajo' }
                '4' { Modo-Aplicar $script:TodosLosControles 'UnoPorUno' }
                '5' { Modo-Restaurar $null }
                '6' { return }
                default { Write-Host 'Opción inválida.' -ForegroundColor Yellow }
            }
        } catch {
            Escribir ('Error inesperado: ' + $_.Exception.Message) 'ERROR'
        }
        $script:LogPath = $null
        Write-Host ''
        [void](Read-Host 'Enter para volver al menú')
    }
}

# ---------------------------------------------------------------------------
# Inicio
# ---------------------------------------------------------------------------

$interactivo = ($PSBoundParameters.Count -eq 0)

Mostrar-Encabezado

if ($env:OS -ne 'Windows_NT') {
    Write-Host 'Este script es solo para Windows.' -ForegroundColor Red
    exit 1
}
if ($PSVersionTable.PSVersion.Major -lt 5) {
    Write-Host 'Hace falta Windows PowerShell 5.1 o superior.' -ForegroundColor Red
    exit 1
}
if (-not (Es-Administrador)) {
    Write-Host 'Hace falta ejecutarlo como administrador (usar Iniciar.bat o PowerShell con "Ejecutar como administrador").' -ForegroundColor Red
    exit 1
}

try {
    $script:Entorno = Obtener-Entorno
    Mostrar-Entorno
    $script:TodosLosControles = Construir-Controles
} catch {
    Write-Host ('No se pudo leer el entorno del equipo: ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
}

if ($interactivo) {
    Mostrar-Menu
    exit 0
}

if (-not $Modo) { $Modo = 'Auditar' }
try {
    if ($Modo -eq 'Restaurar') {
        Modo-Restaurar $Respaldo
    } else {
        $lista = Seleccionar-Controles $Controles
        switch ($Modo) {
            'Auditar' { Modo-Auditar $lista }
            'Simular' { Modo-Simular $lista }
            'Aplicar' {
                $estrategia = 'Bajo'
                if ($Controles -and ($Controles.Count -gt 0)) { $estrategia = 'Elegidos' }
                Modo-Aplicar $lista $estrategia
            }
        }
    }
} catch {
    Escribir ('Error: ' + $_.Exception.Message) 'ERROR'
    exit 1
}
exit 0
