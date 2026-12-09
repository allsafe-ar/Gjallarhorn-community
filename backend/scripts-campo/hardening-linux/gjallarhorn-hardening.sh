#!/usr/bin/env bash
# =============================================================================
#  AllSafe Security Solutions · Gjallarhorn
#  Hardening de Linux: auditoría y endurecimiento con vuelta atrás
#  Versión 1.0.0
# -----------------------------------------------------------------------------
#  Uso:
#    gjallarhorn-hardening.sh [auditar|simular|aplicar|restaurar <carpeta>]
#                             [--controles LH-01,LH-05] [--salida <carpeta>] [--si]
#
#  auditar    Lee el estado del equipo y arma el informe. No cambia nada.
#             Puede correr sin root (avisa lo que no pudo leer). Es el modo
#             por defecto.
#  simular    Audita y muestra qué haría "aplicar", sin tocar nada.
#  aplicar    Exige root. Aplica los controles de riesgo bajo que no se
#             cumplen. Los de riesgo medio o alto solo se aplican uno por uno
#             (menú, opción 4) o nombrándolos en --controles.
#  restaurar  Exige root. Devuelve todo lo que cambió una corrida, a partir
#             del manifiesto de su carpeta.
#
#  Sin argumentos y en una terminal muestra un menú numerado.
#
#  Principios: nada se aplica a ciegas. Cada archivo se respalda (con permisos
#  y dueño) antes de tocarlo y queda anotado en el manifiesto. No descarga
#  nada, no sale a internet, no instala paquetes, no reinicia el equipo, no
#  corta la sesión actual, no activa firewalls y no borra registros.
#
#  Controles basados en líneas base públicas de seguridad de la industria.
# =============================================================================

if [ -z "${BASH_VERSION:-}" ] || [ "${BASH_VERSINFO[0]:-0}" -lt 4 ]; then
    echo "Este script necesita bash 4 o posterior." >&2
    exit 1
fi

set -u
set -o pipefail
umask 077
export LC_ALL=C
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

readonly VERSION="1.0.0"
readonly PRODUCTO="AllSafe Security Solutions · Gjallarhorn"
readonly SUBTITULO="Hardening de Linux: auditoría y endurecimiento con vuelta atrás"
readonly MARCA="AllSafe Gjallarhorn"
readonly SYSCTL_ARCHIVO="/etc/sysctl.d/90-allsafe-gjallarhorn.conf"
readonly MODPROBE_ARCHIVO="/etc/modprobe.d/allsafe-gjallarhorn.conf"
readonly LIMITS_ARCHIVO="/etc/security/limits.d/90-allsafe-gjallarhorn.conf"
readonly SSHD_CONFIG="/etc/ssh/sshd_config"
readonly SSH_DROPIN="/etc/ssh/sshd_config.d/90-allsafe-gjallarhorn.conf"
SCRIPT_NOMBRE="${0##*/}"

# ---------------------------------------------------------------------------
# Colores: azul de Gjallarhorn. Se apagan con NO_COLOR o si no hay terminal.
# ---------------------------------------------------------------------------
if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != "dumb" ]]; then
    K_AZUL=$'\033[1;34m'; K_AZULT=$'\033[34m'; K_VERDE=$'\033[32m'; K_ROJO=$'\033[31m'
    K_AMAR=$'\033[33m'; K_GRIS=$'\033[90m'; K_NEG=$'\033[1m'; K_FIN=$'\033[0m'
else
    K_AZUL=""; K_AZULT=""; K_VERDE=""; K_ROJO=""; K_AMAR=""; K_GRIS=""; K_NEG=""; K_FIN=""
fi

# ---------------------------------------------------------------------------
# Estado global
# ---------------------------------------------------------------------------
ES_ROOT=0; [[ ${EUID:-$(id -u)} -eq 0 ]] && ES_ROOT=1
SIMULAR=0
UNO_POR_UNO=0
SEL_EXPLICITA=0
SI=0
MODO=""
CARPETA_REST=""
SEL_TEXTO=""
SALIDA_BASE=""
RUN_DIR=""
BASE_DIR=""
LOG=""
MANIFIESTO=""
TRABAJO=""
RES_FILE=""
MOTIVO_FILE=""
NOLEIDO_FILE=""
TX_DIR=""
TX_ACTIVA=0
FALLAS=0
SSH_CAMBIO=0
EQUIPO="$(hostname 2>/dev/null || cat /proc/sys/kernel/hostname 2>/dev/null || echo desconocido)"
KVER="$(uname -r 2>/dev/null || echo desconocido)"

declare -a CONTROLES=()
declare -a SELECCION=()
declare -A CT_TITULO=() CT_PORQUE=() CT_CATEGORIA=() CT_ESPERADO=() CT_RIESGO=()
declare -A CT_RIESGO_DET=() CT_REVERTIBLE=() CT_LEER=() CT_APLICAR=()
declare -A RES_ESTADO=() RES_DETALLE=() RES_ACCION=()

# ---------------------------------------------------------------------------
# Mensajes y registro
# ---------------------------------------------------------------------------
registrar() {
    [[ -n $LOG ]] || return 0
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >>"$LOG" 2>/dev/null
    return 0
}
info()   { printf '%s\n' "$*"; registrar "INFO $*"; }
aviso()  { printf '%sAviso:%s %s\n' "$K_AMAR" "$K_FIN" "$*" >&2; registrar "AVISO $*"; }
error()  { printf '%sError:%s %s\n' "$K_ROJO" "$K_FIN" "$*" >&2; registrar "ERROR $*"; }
seccion() { printf '\n%s%s%s\n' "$K_AZUL" "$*" "$K_FIN"; registrar "== $*"; }

unir() {
    local sep=$1 salida="" x
    shift
    for x in "$@"; do salida+="${salida:+$sep}$x"; done
    printf '%s' "$salida"
}

pantalla_inicio() {
    printf '\n%s%s%s\n' "$K_AZUL" "$PRODUCTO" "$K_FIN"
    printf '%s%s%s\n' "$K_NEG" "$SUBTITULO" "$K_FIN"
    printf '%sVersión %s%s\n' "$K_GRIS" "$VERSION" "$K_FIN"
    printf '%sEquipo: %s · Sistema: %s · Familia: %s · %s%s\n' "$K_GRIS" "$EQUIPO" "$DISTRO_NOMBRE" \
        "$FAMILIA" "$( (( ES_ROOT )) && echo 'con root' || echo 'sin root')" "$K_FIN"
}

uso() {
    cat <<EOF
$PRODUCTO
$SUBTITULO
Versión $VERSION

Uso:
  $SCRIPT_NOMBRE [auditar|simular|aplicar|restaurar <carpeta>] [opciones]

Modos:
  auditar              Lee el estado y arma el informe. No cambia nada. Por defecto.
  simular              Audita y muestra qué haría aplicar, sin tocar nada.
  aplicar              Aplica los controles de riesgo bajo que no se cumplen (exige root).
  restaurar <carpeta>  Devuelve lo que cambió esa corrida (exige root).

Opciones:
  --controles LH-01,LH-05   Limita la corrida a esos controles. En aplicar, nombrar uno
                            de riesgo medio o alto es la forma de aplicarlo sin menú.
  --salida <carpeta>        Carpeta base de las corridas (adentro se crea una por fecha).
  --si                      No pregunta: confirma solo. Sin terminal es obligatorio para aplicar.
  -h, --ayuda               Esta ayuda.
  -V, --version             Versión.

Sin argumentos y en una terminal abre el menú.
EOF
}

# ---------------------------------------------------------------------------
# Distribución
# ---------------------------------------------------------------------------
os_release_valor() {
    local v
    v=$(grep -E "^$1=" /etc/os-release 2>/dev/null | head -n 1 | cut -d= -f2-)
    v=${v#\"}; v=${v%\"}; v=${v#\'}; v=${v%\'}
    printf '%s' "$v"
}

DISTRO_ID="desconocida"; DISTRO_LIKE=""; DISTRO_NOMBRE="desconocida"; FAMILIA="otra"
detectar_distro() {
    if [[ -r /etc/os-release ]]; then
        DISTRO_ID=$(os_release_valor ID)
        DISTRO_LIKE=$(os_release_valor ID_LIKE)
        DISTRO_NOMBRE=$(os_release_valor PRETTY_NAME)
        [[ -n $DISTRO_NOMBRE ]] || DISTRO_NOMBRE="$DISTRO_ID"
    fi
    case " ${DISTRO_ID,,} ${DISTRO_LIKE,,} " in
        *" debian "*|*" ubuntu "*) FAMILIA="debian" ;;
        *" rhel "*|*" centos "*|*" fedora "*|*" rocky "*|*" almalinux "*|*" ol "*) FAMILIA="rhel" ;;
        *) FAMILIA="otra" ;;
    esac
}

# ---------------------------------------------------------------------------
# Utilidades de sistema
# ---------------------------------------------------------------------------
hay() { command -v "$1" >/dev/null 2>&1; }

con_systemd() { [[ -d /run/systemd/system ]] && hay systemctl; }

servicio_activo() {
    local s
    for s in "$@"; do
        if con_systemd; then
            systemctl is-active --quiet "$s" 2>/dev/null && return 0
        elif hay pgrep; then
            pgrep -x "${s%.service}" >/dev/null 2>&1 && return 0
        fi
    done
    return 1
}

ruta_real() { readlink -f -- "$1" 2>/dev/null || printf '%s' "$1"; }

# Escribe el contenido de un temporal sobre el destino conservando inodo,
# permisos, dueño y contexto. Si el destino no existía lo crea 0644 root:root.
escribir_sobre() {
    local tmp=$1 dest=$2 nuevo=0
    [[ -e $dest ]] || nuevo=1
    if ! cat -- "$tmp" >"$dest"; then rm -f -- "$tmp"; return 1; fi
    rm -f -- "$tmp"
    if (( nuevo )); then
        chmod 0644 "$dest" && chown root:root "$dest" || return 1
        hay restorecon && restorecon "$dest" >/dev/null 2>&1
    fi
    return 0
}

no_leido() { [[ -n $NOLEIDO_FILE ]] && printf '%s\n' "$*" >>"$NOLEIDO_FILE"; return 0; }

# Resultados de lectura (corren en una subshell y vuelven por archivo)
resultado() {
    local d=${2:-}
    d=${d//$'\n'/ | }
    printf '%s\n%s\n' "$1" "$d" >"$RES_FILE"
}
cumple()      { resultado "Cumple" "$1"; }
nocumple()    { resultado "No cumple" "$1"; }
noaplica()    { resultado "No aplica" "$1"; }
fallo()       { resultado "Error" "$1"; }
informativo() { resultado "Informativo" "$1"; }

# Motivos y acciones de las funciones de aplicación
motivo() { printf '%s\n' "$*" >>"$MOTIVO_FILE"; registrar "  $*"; }
haria()  { printf '    %sharía:%s %s\n' "$K_AZULT" "$K_FIN" "$*"; printf '%s\n' "$*" >>"$MOTIVO_FILE"; }

# ---------------------------------------------------------------------------
# Respaldo, manifiesto y transacciones por control
# ---------------------------------------------------------------------------
respaldo_corrida() {
    local f=$1 copia
    grep -qxF -- "$f" "$TRABAJO/respaldados" 2>/dev/null && return 0
    if [[ -e $f ]]; then
        copia="respaldo$f"
        mkdir -p -- "$RUN_DIR/${copia%/*}" || return 1
        if ! cp -a -- "$f" "$RUN_DIR/$copia"; then error "No se pudo respaldar $f"; return 1; fi
        printf 'archivo\t%s\tsi\t%s\t%s\t%s\t%s\n' "$f" "$(stat -c '%a' -- "$f")" \
            "$(stat -c '%u' -- "$f")" "$(stat -c '%g' -- "$f")" "$copia" >>"$MANIFIESTO" || return 1
        registrar "Respaldo de $f en $copia"
    else
        printf 'archivo\t%s\tno\t-\t-\t-\t-\n' "$f" >>"$MANIFIESTO" || return 1
        registrar "Anotado: $f no existía"
    fi
    printf '%s\n' "$f" >>"$TRABAJO/respaldados"
}

tx_iniciar() {
    rm -rf -- "$TX_DIR"
    mkdir -p -- "$TX_DIR" || return 1
    : >"$TX_DIR/archivos"; : >"$TX_DIR/permisos"; : >"$TX_DIR/sysctl"; : >"$TX_DIR/vistos"
}

tx_respaldar() {
    local f n
    f=$(ruta_real "$1")
    respaldo_corrida "$f" || return 1
    grep -qxF -- "$f" "$TX_DIR/vistos" 2>/dev/null && return 0
    printf '%s\n' "$f" >>"$TX_DIR/vistos"
    n=$(wc -l <"$TX_DIR/vistos")
    if [[ -e $f ]]; then
        cp -a -- "$f" "$TX_DIR/$n" || return 1
        printf '%s\tsi\t%s\n' "$n" "$f" >>"$TX_DIR/archivos"
    else
        printf '%s\tno\t%s\n' "$n" "$f" >>"$TX_DIR/archivos"
    fi
}

tx_permisos() {
    local f=$1 m u g
    m=$(stat -c '%a' -- "$f") && u=$(stat -c '%u' -- "$f") && g=$(stat -c '%g' -- "$f") || return 1
    if ! grep -qF -- "$(printf 'permisos\t%s\t' "$f")" "$MANIFIESTO" 2>/dev/null; then
        printf 'permisos\t%s\t%s\t%s\t%s\n' "$f" "$m" "$u" "$g" >>"$MANIFIESTO" || return 1
    fi
    printf '%s\t%s\t%s\t%s\n' "$f" "$m" "$u" "$g" >>"$TX_DIR/permisos"
}

tx_sysctl() {
    local k=$1 prev=$2
    [[ -n $prev ]] || return 0
    if ! grep -qF -- "$(printf 'sysctl\t%s\t' "$k")" "$MANIFIESTO" 2>/dev/null; then
        printf 'sysctl\t%s\t%s\n' "$k" "$prev" >>"$MANIFIESTO" || return 1
    fi
    printf '%s\t%s\n' "$k" "$prev" >>"$TX_DIR/sysctl"
}

tx_revertir() {
    local n ex f m u g k v
    [[ -d $TX_DIR ]] || return 0
    while IFS=$'\t' read -r n ex f; do
        [[ -n ${f:-} ]] || continue
        if [[ $ex == si ]]; then
            cp -a -- "$TX_DIR/$n" "$f" && registrar "Vuelto atrás: $f" || error "No se pudo volver atrás $f"
        else
            [[ -f $f ]] && rm -f -- "$f" && registrar "Vuelto atrás (no existía): $f"
        fi
    done < <(tac "$TX_DIR/archivos" 2>/dev/null)
    while IFS=$'\t' read -r f m u g; do
        [[ -n ${f:-} && -e $f ]] || continue
        chmod "$m" "$f" && chown "$u:$g" "$f" && registrar "Permisos vueltos atrás: $f"
    done < <(tac "$TX_DIR/permisos" 2>/dev/null)
    while IFS=$'\t' read -r k v; do
        [[ -n ${k:-} ]] || continue
        sysctl_escribir "$k" "$v" && registrar "sysctl vuelto atrás: $k=$v"
    done < <(tac "$TX_DIR/sysctl" 2>/dev/null)
    return 0
}

# Reemplaza (o agrega) una línea "clave" en un archivo propio o ajeno.
# tipo: sysctl (clave antes del "="), ssh (primera palabra sin mayúsculas),
#       w2 y w3 (primeras dos o tres palabras).
archivo_fijar_clave() {
    local f tipo=$2 clave=$3 nueva=$4 tmp
    f=$(ruta_real "$1")
    tmp=$(mktemp "$TRABAJO/tmp.XXXXXX") || return 1
    if [[ -e $f ]]; then
        awk -v tipo="$tipo" -v k="$clave" '
            function clave_de(l,    x, i, n, a) {
                x = l; sub(/^[ \t]+/, "", x)
                if (x ~ /^#/ || x == "") return ""
                if (tipo == "sysctl") {
                    sub(/^-/, "", x); i = index(x, "="); if (!i) return ""
                    x = substr(x, 1, i - 1); gsub(/[ \t]+$/, "", x); return x
                }
                n = split(x, a, /[ \t=]+/)
                if (tipo == "ssh") return tolower(a[1])
                if (tipo == "w2") return a[1] " " a[2]
                if (tipo == "w3") return a[1] " " a[2] " " a[3]
                return a[1]
            }
            { if (clave_de($0) == k) next; print }' "$f" >"$tmp" || { rm -f -- "$tmp"; return 1; }
    else
        printf '# %s · Hardening de Linux %s\n# Generado por gjallarhorn-hardening.sh. Para volver atrás: gjallarhorn-hardening.sh restaurar <carpeta de la corrida>\n' \
            "$MARCA" "$VERSION" >"$tmp"
    fi
    printf '%s\n' "$nueva" >>"$tmp"
    escribir_sobre "$tmp" "$f"
}

comentar_linea() {
    local f n=$2 tmp
    f=$(ruta_real "$1")
    tmp=$(mktemp "$TRABAJO/tmp.XXXXXX") || return 1
    awk -v n="$n" -v marca="$MARCA" 'NR == n { print "# " marca " (desactivada): " $0; next } { print }' \
        "$f" >"$tmp" || { rm -f -- "$tmp"; return 1; }
    escribir_sobre "$tmp" "$f"
}

# ---------------------------------------------------------------------------
# sysctl
# ---------------------------------------------------------------------------
sysctl_ruta() { printf '/proc/sys/%s' "${1//.//}"; }

sysctl_valor() {
    local r v
    r=$(sysctl_ruta "$1")
    [[ -r $r ]] || return 1
    v=$(<"$r") || return 1
    v=${v//$'\t'/ }
    printf '%s' "$v"
}

sysctl_escribir() {
    local k=$1 v=$2
    if hay sysctl; then
        sysctl -q -w "$k=$v" >>"${LOG:-/dev/null}" 2>&1
    else
        printf '%s\n' "$v" >"$(sysctl_ruta "$k")" 2>>"${LOG:-/dev/null}"
    fi
}

# Archivos de sysctl en el orden en que se aplican al arrancar (el último gana).
sysctl_archivos_ordenados() {
    local -A elegido=()
    local d f b conf
    for d in /etc/sysctl.d /run/sysctl.d /usr/local/lib/sysctl.d /usr/lib/sysctl.d /lib/sysctl.d; do
        [[ -d $d ]] || continue
        for f in "$d"/*.conf; do
            [[ -e $f ]] || continue
            b=${f##*/}
            [[ -n ${elegido[$b]:-} ]] && continue
            elegido[$b]=$f
        done
    done
    if (( ${#elegido[@]} > 0 )); then
        while IFS= read -r b; do printf '%s\n' "${elegido[$b]}"; done < <(printf '%s\n' "${!elegido[@]}" | sort)
    fi
    conf=$(ruta_real /etc/sysctl.conf)
    if [[ -e /etc/sysctl.conf ]]; then
        local ya=0
        if (( ${#elegido[@]} > 0 )); then
            for b in "${!elegido[@]}"; do [[ $(ruta_real "${elegido[$b]}") == "$conf" ]] && ya=1; done
        fi
        (( ya )) || printf '%s\n' /etc/sysctl.conf
    fi
}

# Valor de una clave en un archivo de sysctl (el último que aparece).
sysctl_valor_en_archivo() {
    awk -v k="$1" '
        { l = $0; sub(/^[ \t]+/, "", l); if (l ~ /^[#;]/ || l == "") next; sub(/^-/, "", l)
          i = index(l, "="); if (!i) next
          kk = substr(l, 1, i - 1); vv = substr(l, i + 1)
          gsub(/^[ \t]+|[ \t]+$/, "", kk); gsub(/^[ \t]+|[ \t]+$/, "", vv); gsub(/\//, ".", kk)
          if (kk == k) { val = vv; hay = 1; nl = NR } }
        END { if (hay) print nl "\t" val }' "$2" 2>/dev/null
}

# Imprime "valor<TAB>archivo" de quien fija la clave al arrancar.
sysctl_valor_persistente() {
    local k=$1 f r ultimo=""
    while IFS= read -r f; do
        if [[ ! -r $f ]]; then no_leido "$f"; continue; fi
        r=$(sysctl_valor_en_archivo "$k" "$f")
        [[ -n $r ]] && ultimo="${r#*$'\t'}"$'\t'"$f"
    done < <(sysctl_archivos_ordenados)
    [[ -n $ultimo ]] && printf '%s' "$ultimo"
    return 0
}

# Comenta en /etc las líneas que, al arrancar, pisarían nuestro valor.
sysctl_neutralizar_posteriores() {
    local k=$1 v=$2 f r n val propio
    propio=${SYSCTL_ARCHIVO##*/}
    while IFS= read -r f; do
        # Solo importan los que se leen después del nuestro (orden por nombre;
        # /etc/sysctl.conf va al final).
        [[ ${f##*/} == "$propio" ]] && continue
        if [[ $f != /etc/sysctl.conf && ! ${f##*/} > $propio ]]; then continue; fi
        r=$(sysctl_valor_en_archivo "$k" "$f")
        [[ -n $r ]] || continue
        n=${r%%$'\t'*}; val=${r#*$'\t'}
        [[ $val == "$v" ]] && continue
        case $f in
            /etc/*)
                if (( SIMULAR )); then
                    haria "comentar $k en $f (línea $n, pone $val y le ganaría al arrancar)"
                else
                    tx_respaldar "$f" || return 1
                    comentar_linea "$f" "$n" || return 1
                    motivo "comentada la línea $n de $f ($k = $val) porque le ganaba al arrancar"
                fi ;;
            *)
                motivo "ojo: $f pone $k = $val y se lee después; es de un paquete y no se toca" ;;
        esac
    done < <(sysctl_archivos_ordenados)
    return 0
}

p_sysctl() {
    local k=$1 v=$2 prev
    prev=$(sysctl_valor "$k") || prev=""
    if (( SIMULAR )); then
        haria "fijar $k = $v en $SYSCTL_ARCHIVO y en caliente (hoy vale ${prev:-sin dato})"
        sysctl_neutralizar_posteriores "$k" "$v"
        return 0
    fi
    tx_respaldar "$SYSCTL_ARCHIVO" || return 1
    tx_sysctl "$k" "$prev" || return 1
    archivo_fijar_clave "$SYSCTL_ARCHIVO" sysctl "$k" "$k = $v" || return 1
    if ! sysctl_escribir "$k" "$v"; then
        motivo "no se pudo fijar $k en caliente"
        return 1
    fi
    sysctl_neutralizar_posteriores "$k" "$v" || return 1
    motivo "$k = $v"
}

# Lista de condiciones "clave=valor" o "clave>=valor".
leer_sysctl_lista() {
    local par k esp op actual pers det=() mal=0 hay_clave=0 ok
    for par in "$@"; do
        if [[ $par == *">="* ]]; then op=">="; k=${par%%>=*}; esp=${par#*>=}
        else op="="; k=${par%%=*}; esp=${par#*=}; fi
        actual=$(sysctl_valor "$k") || continue
        hay_clave=1
        ok=0
        if [[ $op == ">=" ]]; then
            [[ $actual =~ ^[0-9]+$ ]] && (( 10#$actual >= 10#$esp )) && ok=1
        else
            [[ $actual == "$esp" ]] && ok=1
        fi
        if (( ! ok )); then
            mal=1; det+=("$k=$actual (se espera $op$esp)")
            continue
        fi
        pers=$(sysctl_valor_persistente "$k")
        if [[ -n $pers ]]; then
            local pv=${pers%%$'\t'*} pf=${pers#*$'\t'} pok=0
            if [[ $op == ">=" ]]; then [[ $pv =~ ^[0-9]+$ ]] && (( 10#$pv >= 10#$esp )) && pok=1
            else [[ $pv == "$esp" ]] && pok=1; fi
            if (( ! pok )); then
                mal=1; det+=("$k=$actual ahora, pero $pf lo deja en $pv al arrancar")
                continue
            fi
        fi
        det+=("$k=$actual")
    done
    if (( ! hay_clave )); then noaplica "El kernel no expone estas claves"; return 0; fi
    if (( mal )); then nocumple "$(unir '; ' "${det[@]}")"; else cumple "$(unir '; ' "${det[@]}")"; fi
}

aplicar_sysctl_lista() {
    local par k v actual
    for par in "$@"; do
        if [[ $par == *">="* ]]; then
            k=${par%%>=*}; v=${par#*>=}
            actual=$(sysctl_valor "$k") || { motivo "$k no existe en este kernel, se saltea"; continue; }
            if [[ $actual =~ ^[0-9]+$ ]] && (( 10#$actual >= 10#$v )); then
                local pers pv
                pers=$(sysctl_valor_persistente "$k"); pv=${pers%%$'\t'*}
                if [[ -z $pers ]] || { [[ $pv =~ ^[0-9]+$ ]] && (( 10#$pv >= 10#$v )); }; then continue; fi
                v=$actual
            fi
        else
            k=${par%%=*}; v=${par#*=}
            sysctl_valor "$k" >/dev/null || { motivo "$k no existe en este kernel, se saltea"; continue; }
        fi
        p_sysctl "$k" "$v" || return 1
    done
    return 0
}

# ---------------------------------------------------------------------------
# SSH
# ---------------------------------------------------------------------------
SSHD_BIN=""
SSHD_T=""; SSHD_T_OK=0; SSHD_T_LEIDO=0
declare -A SSH_DEFECTO=(
    [permitrootlogin]="prohibit-password" [passwordauthentication]="yes" [maxauthtries]="6"
    [x11forwarding]="no" [permitemptypasswords]="no" [logingracetime]="120"
    [clientaliveinterval]="0" [clientalivecountmax]="3" [kbdinteractiveauthentication]="yes"
    [challengeresponseauthentication]="yes" [usepam]="no" [authenticationmethods]="any"
    [authorizedkeysfile]=".ssh/authorized_keys .ssh/authorized_keys2" [authorizedkeyscommand]="none"
    [strictmodes]="yes"
)

ssh_detectar() {
    SSHD_BIN=$(command -v sshd 2>/dev/null || true)
    [[ -z $SSHD_BIN && -x /usr/sbin/sshd ]] && SSHD_BIN=/usr/sbin/sshd
    return 0
}

ssh_invalidar() { SSHD_T_LEIDO=0; SSHD_T_OK=0; SSHD_T=""; }

ssh_cargar_T() {
    (( SSHD_T_LEIDO )) && return 0
    SSHD_T_LEIDO=1
    if (( ES_ROOT )) && [[ -n $SSHD_BIN ]]; then
        if SSHD_T=$("$SSHD_BIN" -T 2>>"${LOG:-/dev/null}"); then SSHD_T_OK=1; else SSHD_T=""; fi
    fi
    return 0
}

ssh_origen() {
    ssh_cargar_T
    if (( SSHD_T_OK )); then printf '(según sshd -T)'
    else printf '(según los archivos de configuración; sshd -T necesita root)'; fi
}

# Recorre la configuración en el orden en que la lee sshd. Imprime
# archivo<TAB>línea<TAB>clave<TAB>valor de las directivas globales (fuera de
# Match). Al entrar a cada archivo imprime archivo<TAB>0<TAB>#archivo<TAB>.
ssh_recorrer() {
    local f=$1 prof=${2:-0} linea n=0 clave resto inmatch=0 patron g
    local -a pats exp
    (( prof > 8 )) && return 0
    printf '%s\t0\t#archivo\t\n' "$f"
    [[ -e $f ]] || return 0
    if [[ ! -r $f ]]; then no_leido "$f"; return 0; fi
    while IFS= read -r linea || [[ -n $linea ]]; do
        n=$((n + 1))
        linea=${linea%$'\r'}
        linea=${linea#"${linea%%[![:space:]]*}"}
        [[ -z $linea || $linea == \#* ]] && continue
        clave=${linea%%[[:space:]=]*}
        resto=${linea:${#clave}}
        resto=${resto#"${resto%%[![:space:]=]*}"}
        resto=${resto%"${resto##*[![:space:]]}"}
        resto=${resto#\"}; resto=${resto%\"}
        clave=${clave,,}
        if [[ $clave == match ]]; then inmatch=1; continue; fi
        (( inmatch )) && continue
        if [[ $clave == include ]]; then
            read -r -a pats <<<"$resto"
            for patron in "${pats[@]+"${pats[@]}"}"; do
                [[ $patron == /* ]] || patron="/etc/ssh/$patron"
                printf '%s\t%s\tinclude\t%s\n' "$f" "$n" "$patron"
                shopt -s nullglob
                # shellcheck disable=SC2206
                exp=( $patron )
                shopt -u nullglob
                # Si nuestro drop-in todavía no existe, se ubica donde quedaría.
                # shellcheck disable=SC2053
                if [[ $SSH_DROPIN == $patron && ! -e $SSH_DROPIN ]]; then exp+=("$SSH_DROPIN"); fi
                if (( ${#exp[@]} > 0 )); then
                    while IFS= read -r g; do ssh_recorrer "$g" $((prof + 1)); done < <(printf '%s\n' "${exp[@]}" | sort -u)
                fi
            done
            continue
        fi
        printf '%s\t%s\t%s\t%s\n' "$f" "$n" "$clave" "$resto"
    done <"$f"
}

ssh_valor() {
    local k=$1 v
    ssh_cargar_T
    if (( SSHD_T_OK )); then
        v=$(awk -v k="$k" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }' <<<"$SSHD_T")
        [[ -z $v ]] && v=${SSH_DEFECTO[$k]:-}
        printf '%s' "$v"
        return 0
    fi
    [[ -r $SSHD_CONFIG ]] || return 1
    v=$(ssh_recorrer "$SSHD_CONFIG" | awk -F'\t' -v k="$k" '$3 == k { print $4; exit }')
    [[ -z $v ]] && v=${SSH_DEFECTO[$k]:-}
    printf '%s' "$v"
}

# Todas las apariciones (AllowUsers y similares se acumulan).
ssh_valor_todos() {
    local k=$1
    ssh_cargar_T
    if (( SSHD_T_OK )); then
        awk -v k="$k" '$1 == k { $1 = ""; sub(/^ /, ""); printf "%s ", $0 }' <<<"$SSHD_T"
        return 0
    fi
    [[ -r $SSHD_CONFIG ]] || return 1
    ssh_recorrer "$SSHD_CONFIG" | awk -F'\t' -v k="$k" '$3 == k { printf "%s ", $4 }'
}

ssh_kbd_nombre() {
    ssh_cargar_T
    if (( SSHD_T_OK )); then
        grep -q '^kbdinteractiveauthentication ' <<<"$SSHD_T" && { printf 'KbdInteractiveAuthentication'; return; }
        grep -q '^challengeresponseauthentication ' <<<"$SSHD_T" && { printf 'ChallengeResponseAuthentication'; return; }
    fi
    local ver mayor menor
    ver=$( { "$SSHD_BIN" -V 2>&1; ssh -V 2>&1; } | grep -oE 'OpenSSH_[0-9]+\.[0-9]+' | head -n 1)
    ver=${ver#OpenSSH_}; mayor=${ver%%.*}; menor=${ver#*.}
    if [[ $mayor =~ ^[0-9]+$ && $menor =~ ^[0-9]+$ ]] && (( mayor > 8 || (mayor == 8 && menor >= 7) )); then
        printf 'KbdInteractiveAuthentication'
    else
        printf 'ChallengeResponseAuthentication'
    fi
}

ssh_valor_kbd() {
    local v
    ssh_cargar_T
    if (( SSHD_T_OK )); then
        v=$(awk '$1 == "kbdinteractiveauthentication" || $1 == "challengeresponseauthentication" { print $2; exit }' <<<"$SSHD_T")
    else
        v=$(ssh_recorrer "$SSHD_CONFIG" | awk -F'\t' '$3 == "kbdinteractiveauthentication" || $3 == "challengeresponseauthentication" { print $4; exit }')
    fi
    v=${v,,}
    printf '%s' "${v:-yes}"
}

ssh_dropin_soportado() {
    local p
    [[ -d ${SSH_DROPIN%/*} ]] || return 1
    while IFS=$'\t' read -r _ _ _ p; do
        # shellcheck disable=SC2053
        [[ $SSH_DROPIN == $p ]] && return 0
    done < <(ssh_recorrer "$SSHD_CONFIG" | awk -F'\t' '$1 == "'"$SSHD_CONFIG"'" && $3 == "include"')
    return 1
}

# Directivas de la misma clave que sshd lee ANTES que nuestro drop-in (y por
# lo tanto le ganan, porque en OpenSSH vale el primer valor).
ssh_conflictos_previos() {
    local k=$1 v=${2,,}
    ssh_recorrer "$SSHD_CONFIG" | awk -F'\t' -v k="$k" -v v="$v" -v propio="$SSH_DROPIN" '
        $1 == propio { exit }
        $3 == k && tolower($4) != v { print $1 "\t" $2 "\t" $4 }'
}

ssh_fijar_en_principal() {
    local clave=$1 valor=$2 k=${1,,} f n tmp
    f=$(ruta_real "$SSHD_CONFIG")
    n=$(ssh_recorrer "$f" | awk -F'\t' -v k="$k" -v f="$f" '$1 == f && $3 == k { print $2; exit }')
    tmp=$(mktemp "$TRABAJO/tmp.XXXXXX") || return 1
    if [[ -n $n ]]; then
        awk -v n="$n" -v nueva="$clave $valor" -v marca="$MARCA" \
            'NR == n { print "# " marca ", antes: " $0; print nueva; next } { print }' "$f" >"$tmp"
    else
        awk -v nueva="$clave $valor" -v marca="$MARCA" '
            !hecho && /^[ \t]*[Mm][Aa][Tt][Cc][Hh][ \t]/ { print "# " marca; print nueva; hecho = 1 }
            { print }
            END { if (!hecho) { print "# " marca; print nueva } }' "$f" >"$tmp"
    fi
    [[ $? -eq 0 ]] || { rm -f -- "$tmp"; return 1; }
    escribir_sobre "$tmp" "$f"
}

p_ssh() {
    local clave=$1 valor=$2 k=${1,,} f n v
    if (( SIMULAR )); then
        if ssh_dropin_soportado; then
            haria "poner '$clave $valor' en $SSH_DROPIN"
            while IFS=$'\t' read -r f n v; do
                haria "comentar la línea $n de $f ($clave $v), que se lee antes y le ganaría"
            done < <(ssh_conflictos_previos "$k" "$valor")
        else
            haria "poner '$clave $valor' en $SSHD_CONFIG (esta configuración no incluye $SSH_DROPIN)"
        fi
        return 0
    fi
    if ssh_dropin_soportado; then
        tx_respaldar "$SSH_DROPIN" || return 1
        archivo_fijar_clave "$SSH_DROPIN" ssh "$k" "$clave $valor" || return 1
        while IFS=$'\t' read -r f n v; do
            tx_respaldar "$f" || return 1
            comentar_linea "$f" "$n" || return 1
            motivo "comentada la línea $n de $f ($clave $v) porque le ganaba al drop-in"
        done < <(ssh_conflictos_previos "$k" "$valor")
    else
        tx_respaldar "$SSHD_CONFIG" || return 1
        ssh_fijar_en_principal "$clave" "$valor" || return 1
    fi
    ssh_invalidar
    motivo "$clave $valor"
}

ssh_validar() {
    local salida rc
    salida=$("$SSHD_BIN" -t 2>&1); rc=$?
    [[ -n $salida ]] && registrar "sshd -t: ${salida//$'\n'/ | }"
    return $rc
}

ssh_aplicar_precondicion() {
    if [[ -z $SSHD_BIN ]]; then motivo "no hay sshd instalado"; return 1; fi
    if (( SIMULAR && ! ES_ROOT )); then return 0; fi
    if ! ssh_validar; then
        motivo "sshd -t ya falla con la configuración actual (ver registro.log): no se toca SSH"
        return 1
    fi
    return 0
}

aplicar_ssh() {
    local par
    for par in "$@"; do p_ssh "${par%% *}" "${par#* }" || return 1; done
    (( SIMULAR )) && return 0
    if ! ssh_validar; then
        motivo "sshd -t rechazó la configuración nueva: se vuelve atrás sola"
        return 1
    fi
    return 0
}

ssh_recargar() {
    local s pid
    if con_systemd; then
        for s in ssh sshd; do
            if systemctl is-active --quiet "$s.service" 2>/dev/null; then
                if systemctl reload "$s.service" >>"$LOG" 2>&1; then
                    info "Se recargó $s. Las sesiones abiertas siguen como estaban."
                    return 0
                fi
                error "No se pudo recargar $s. La configuración nueva rige cuando el servicio se recargue."
                return 1
            fi
        done
        info "El servicio SSH no está activo como servicio: la configuración nueva rige en la próxima conexión o arranque."
        return 0
    fi
    pid=$(cat /run/sshd.pid 2>/dev/null || cat /var/run/sshd.pid 2>/dev/null || true)
    if [[ $pid =~ ^[0-9]+$ ]] && kill -HUP "$pid" 2>/dev/null; then
        info "Se le pidió a sshd que relea la configuración (HUP). Las sesiones abiertas siguen."
    else
        info "No se encontró sshd corriendo: la configuración nueva rige en el próximo arranque del servicio."
    fi
}

# Usuarios (no root) de los grupos sudo, wheel o admin con shell de ingreso.
usuarios_admin() {
    local g linea gid miembros u ugid shell
    local -A vistos=()
    local -a arr
    for g in sudo wheel admin; do
        linea=$(getent group "$g" 2>/dev/null || grep -E "^$g:" /etc/group 2>/dev/null) || continue
        [[ -n $linea ]] || continue
        gid=$(cut -d: -f3 <<<"$linea"); miembros=$(cut -d: -f4 <<<"$linea")
        IFS=, read -r -a arr <<<"$miembros"
        for u in "${arr[@]+"${arr[@]}"}"; do [[ -n $u ]] && vistos[$u]=1; done
        while IFS=: read -r u _ _ ugid _; do
            [[ $ugid == "$gid" ]] && vistos[$u]=1
        done </etc/passwd
    done
    (( ${#vistos[@]} > 0 )) || return 0
    for u in "${!vistos[@]}"; do
        [[ $u == root ]] && continue
        shell=$(getent passwd "$u" 2>/dev/null | cut -d: -f7)
        [[ -n $shell && -x $shell && $shell != */nologin && $shell != */false ]] || continue
        printf '%s\n' "$u"
    done | sort
}

ssh_usuario_permitido() {
    local u=$1 grupos p g lista
    grupos=" $(id -Gn "$u" 2>/dev/null) "
    set -f
    lista=$(ssh_valor_todos denyusers)
    for p in $lista; do p=${p%%@*}; [[ $u == $p ]] && { set +f; return 1; }; done
    lista=$(ssh_valor_todos denygroups)
    for p in $lista; do for g in $grupos; do [[ $g == $p ]] && { set +f; return 1; }; done; done
    lista=$(ssh_valor_todos allowusers)
    if [[ -n ${lista// /} ]]; then
        local ok=0
        for p in $lista; do p=${p%%@*}; [[ $u == $p ]] && ok=1; done
        (( ok )) || { set +f; return 1; }
    fi
    lista=$(ssh_valor_todos allowgroups)
    if [[ -n ${lista// /} ]]; then
        local ok=0
        for p in $lista; do for g in $grupos; do [[ $g == $p ]] && ok=1; done; done
        (( ok )) || { set +f; return 1; }
    fi
    set +f
    return 0
}

# Permisos que exige StrictModes: ni el archivo ni sus carpetas hasta el home
# pueden tener escritura de grupo u otros, y el dueño es el usuario o root.
ruta_estricta_ok() {
    local f=$1 uid=$2 home=$3 d m o
    for d in "$f" "${f%/*}" "$home"; do
        [[ -e $d ]] || return 1
        m=$(stat -c '%a' -- "$d") && o=$(stat -c '%u' -- "$d") || return 1
        [[ $o == "$uid" || $o == 0 ]] || return 1
        (( (8#$m & 8#022) == 0 )) || return 1
    done
    return 0
}

admin_con_clave() {
    local u=$1 linea home uid tok archivo estrictos
    local -a toks
    linea=$(getent passwd "$u" 2>/dev/null) || return 1
    uid=$(cut -d: -f3 <<<"$linea"); home=$(cut -d: -f6 <<<"$linea")
    ssh_usuario_permitido "$u" || return 1
    estrictos=$(ssh_valor strictmodes); estrictos=${estrictos,,}
    set -f
    read -r -a toks <<<"$(ssh_valor authorizedkeysfile)"
    set +f
    for tok in "${toks[@]+"${toks[@]}"}"; do
        [[ ${tok,,} == none ]] && continue
        archivo=${tok//%%/$'\001'}
        archivo=${archivo//%h/$home}; archivo=${archivo//%u/$u}; archivo=${archivo//%U/$uid}
        archivo=${archivo//$'\001'/%}
        [[ $archivo == /* ]] || archivo="$home/$archivo"
        [[ -r $archivo ]] || continue
        grep -Eq '^[[:space:]]*[^#[:space:]]' "$archivo" 2>/dev/null || continue
        if [[ $estrictos != no ]] && ! ruta_estricta_ok "$archivo" "$uid" "$home"; then continue; fi
        return 0
    done
    return 1
}

admins_con_clave() {
    local u lista=()
    while IFS= read -r u; do
        [[ -n $u ]] || continue
        admin_con_clave "$u" && lista+=("$u")
    done < <(usuarios_admin)
    (( ${#lista[@]} > 0 )) && unir ' ' "${lista[@]}"
    return 0
}

contrasena_utilizable() {
    local h
    [[ -r /etc/shadow ]] || return 1
    h=$(awk -F: -v u="$1" '$1 == u { print $2; exit }' /etc/shadow)
    [[ -n $h && $h != \!* && $h != \** ]]
}

admin_puede_entrar() {
    local u=$1 pa
    admin_con_clave "$u" && return 0
    ssh_usuario_permitido "$u" || return 1
    pa=$(ssh_valor passwordauthentication); pa=${pa,,}
    [[ $pa == yes ]] && contrasena_utilizable "$u"
}

ssh_precondicion_lectura() {
    if [[ -z $SSHD_BIN ]]; then noaplica "No hay servidor SSH (sshd) instalado"; return 1; fi
    if [[ ! -r $SSHD_CONFIG ]]; then
        no_leido "$SSHD_CONFIG"
        fallo "Sin permisos para leer $SSHD_CONFIG: corré con sudo"
        return 1
    fi
    return 0
}

leer_ssh_igual() {
    local k=$1 esperado=$2 v
    ssh_precondicion_lectura || return 0
    v=$(ssh_valor "$k"); v=${v,,}
    if [[ "|$esperado|" == *"|$v|"* ]]; then
        cumple "$k $v $(ssh_origen)"
    else
        nocumple "$k ${v:-sin valor} (se espera ${esperado//|/ o }) $(ssh_origen)"
    fi
}

aviso_sesion() {
    aviso "No cierres esta sesión hasta probar que entrás con clave desde otra terminal."
}

# ---------------------------------------------------------------------------
# Módulos del kernel
# ---------------------------------------------------------------------------
modulo_estado() {
    local m=$1 mu=${1//-/_} salida
    if grep -q "^$mu " /proc/modules 2>/dev/null; then echo cargado; return; fi
    if [[ -r /lib/modules/$KVER/modules.builtin ]] && \
        grep -Eq "/($m|$mu)\.ko(\.[a-z]+)?$" "/lib/modules/$KVER/modules.builtin"; then
        echo integrado; return
    fi
    salida=$(modprobe -n -v "$m" 2>&1)
    if [[ $salida =~ install[[:space:]]+/(usr/)?bin/(false|true) ]]; then echo deshabilitado; return; fi
    if [[ $salida == *"not found"* ]]; then echo inexistente; return; fi
    echo habilitado
}

modulos_disponibles() {
    hay modprobe || { noaplica "No está modprobe en este equipo"; return 1; }
    [[ -d /lib/modules/$KVER ]] || { noaplica "No hay módulos instalados para el kernel $KVER (posible contenedor)"; return 1; }
    return 0
}

leer_modulos() {
    local m e det=() mal=0
    modulos_disponibles || return 0
    for m in "$@"; do
        e=$(modulo_estado "$m")
        case $e in
            deshabilitado) det+=("$m deshabilitado") ;;
            inexistente)   det+=("$m no existe en este kernel") ;;
            cargado)       mal=1; det+=("$m CARGADO (en uso)") ;;
            integrado)     mal=1; det+=("$m integrado al kernel (no se puede deshabilitar con modprobe)") ;;
            *)             mal=1; det+=("$m se puede cargar") ;;
        esac
    done
    if (( mal )); then nocumple "$(unir '; ' "${det[@]}")"; else cumple "$(unir '; ' "${det[@]}")"; fi
}

p_modprobe() {
    local m=$1 falso=/bin/false
    [[ -x $falso ]] || falso=/usr/bin/false
    if (( SIMULAR )); then haria "agregar 'install $m $falso' y 'blacklist $m' en $MODPROBE_ARCHIVO"; return 0; fi
    tx_respaldar "$MODPROBE_ARCHIVO" || return 1
    archivo_fijar_clave "$MODPROBE_ARCHIVO" w2 "install $m" "install $m $falso" || return 1
    archivo_fijar_clave "$MODPROBE_ARCHIVO" w2 "blacklist $m" "blacklist $m" || return 1
    motivo "$m deshabilitado"
}

aplicar_modulos() {
    local m e hecho=0 parcial=0
    modulos_disponibles || { motivo "sin módulos para este kernel"; return 2; }
    for m in "$@"; do
        e=$(modulo_estado "$m")
        case $e in
            habilitado) p_modprobe "$m" || return 1; hecho=1 ;;
            cargado)    parcial=1; motivo "$m está cargado ahora (algo lo usa): no se deshabilita" ;;
            integrado)  parcial=1; motivo "$m viene integrado al kernel: no se puede deshabilitar así" ;;
        esac
    done
    if (( parcial )); then (( hecho )) && return 3; return 2; fi
    return 0
}

# ---------------------------------------------------------------------------
# Permisos y login.defs
# ---------------------------------------------------------------------------
p_permisos() {
    local f=$1 modo=$2 dueno=$3 grupo=$4
    [[ -e $f ]] || return 0
    if (( SIMULAR )); then
        haria "chmod $modo y chown $dueno:$grupo sobre $f (hoy: $(stat -c '%a %U:%G' -- "$f"))"
        return 0
    fi
    tx_permisos "$f" || return 1
    chmod "$modo" "$f" && chown "$dueno:$grupo" "$f" || return 1
    motivo "$f queda $(stat -c '%a %U:%G' -- "$f")"
}

# ruta mascara_prohibida dueños_validos grupos_validos
permiso_ok() {
    local f=$1 mascara=$2 duenos=$3 grupos=$4 m o g
    read -r m o g < <(stat -c '%a %U %G' -- "$f")
    (( (8#$m & 8#$mascara) == 0 )) || return 1
    [[ " $duenos " == *" $o "* ]] || return 1
    [[ " $grupos " == *" $g "* ]] || return 1
}

logindefs_valor() {
    awk -v k="$1" '{ x = $0; sub(/^[ \t]+/, "", x); if (x ~ /^#/) next; n = split(x, a, /[ \t]+/); if (a[1] == k && n >= 2) v = a[2] } END { print v }' \
        /etc/login.defs 2>/dev/null
}

p_logindefs() {
    local k=$1 v=$2 f tmp actual
    f=$(ruta_real /etc/login.defs)
    [[ -e $f ]] || { motivo "no existe /etc/login.defs"; return 1; }
    actual=$(logindefs_valor "$k")
    if (( SIMULAR )); then haria "poner $k $v en /etc/login.defs (hoy: ${actual:-sin valor})"; return 0; fi
    tx_respaldar "$f" || return 1
    tmp=$(mktemp "$TRABAJO/tmp.XXXXXX") || return 1
    awk -v k="$k" -v nueva="$k	$v" -v marca="$MARCA" '
        { x = $0; sub(/^[ \t]+/, "", x); split(x, a, /[ \t]+/) }
        x !~ /^#/ && a[1] == k { if (!hecho) { print nueva; hecho = 1 } else print "# " marca " (desactivada): " $0; next }
        { print }
        END { if (!hecho) print nueva }' "$f" >"$tmp" || { rm -f -- "$tmp"; return 1; }
    escribir_sobre "$tmp" "$f" || return 1
    motivo "$k $v (antes: ${actual:-sin valor})"
}

# =============================================================================
# CONTROLES: funciones de lectura y de aplicación
# =============================================================================

# --- Red -------------------------------------------------------------------
readonly S_LH01=(net.ipv4.conf.all.rp_filter=1 net.ipv4.conf.default.rp_filter=1)
readonly S_LH02=(net.ipv4.conf.all.accept_redirects=0 net.ipv4.conf.default.accept_redirects=0
                 net.ipv4.conf.all.secure_redirects=0 net.ipv4.conf.default.secure_redirects=0
                 net.ipv6.conf.all.accept_redirects=0 net.ipv6.conf.default.accept_redirects=0)
readonly S_LH03=(net.ipv4.conf.all.send_redirects=0 net.ipv4.conf.default.send_redirects=0)
readonly S_LH04=(net.ipv4.conf.all.accept_source_route=0 net.ipv4.conf.default.accept_source_route=0
                 net.ipv6.conf.all.accept_source_route=0 net.ipv6.conf.default.accept_source_route=0)
readonly S_LH05=(net.ipv4.tcp_syncookies=1)
readonly S_LH06=(net.ipv4.conf.all.log_martians=1 net.ipv4.conf.default.log_martians=1)
readonly S_LH07=(net.ipv4.icmp_echo_ignore_broadcasts=1 net.ipv4.icmp_ignore_bogus_error_responses=1)
readonly S_LH09=("kernel.kptr_restrict>=1")
readonly S_LH10=(kernel.dmesg_restrict=1)
readonly S_LH11=("kernel.yama.ptrace_scope>=1")
readonly S_LH12=(kernel.randomize_va_space=2)
readonly S_LH13=(fs.protected_hardlinks=1 fs.protected_symlinks=1)

leer_lh01() { leer_sysctl_lista "${S_LH01[@]}"; }
leer_lh02() { leer_sysctl_lista "${S_LH02[@]}"; }
leer_lh03() { leer_sysctl_lista "${S_LH03[@]}"; }
leer_lh04() { leer_sysctl_lista "${S_LH04[@]}"; }
leer_lh05() { leer_sysctl_lista "${S_LH05[@]}"; }
leer_lh06() { leer_sysctl_lista "${S_LH06[@]}"; }
leer_lh07() { leer_sysctl_lista "${S_LH07[@]}"; }
aplicar_lh01() { aplicar_sysctl_lista "${S_LH01[@]}"; }
aplicar_lh02() { aplicar_sysctl_lista "${S_LH02[@]}"; }
aplicar_lh03() { aplicar_sysctl_lista "${S_LH03[@]}"; }
aplicar_lh04() { aplicar_sysctl_lista "${S_LH04[@]}"; }
aplicar_lh05() { aplicar_sysctl_lista "${S_LH05[@]}"; }
aplicar_lh06() { aplicar_sysctl_lista "${S_LH06[@]}"; }
aplicar_lh07() { aplicar_sysctl_lista "${S_LH07[@]}"; }

leer_lh08() {
    local v4 v6 usa=() i
    v4=$(sysctl_valor net.ipv4.ip_forward) || v4=""
    v6=$(sysctl_valor net.ipv6.conf.all.forwarding) || v6=""
    if [[ -z $v4 && -z $v6 ]]; then noaplica "El kernel no expone ip_forward"; return 0; fi
    if [[ ${v4:-0} == 0 && ${v6:-0} == 0 ]]; then
        cumple "net.ipv4.ip_forward=${v4:-sin dato}; net.ipv6.conf.all.forwarding=${v6:-sin dato}"
        return 0
    fi
    for i in docker podman libvirtd kubelet k3s lxd incus containerd; do hay "$i" && usa+=("$i"); done
    for i in /sys/class/net/docker0 /sys/class/net/virbr0 /sys/class/net/cni0 /sys/class/net/flannel.1 /sys/class/net/lxdbr0 /sys/class/net/wg*; do
        [[ -e $i ]] && usa+=("${i##*/}")
    done
    if (( ${#usa[@]} > 0 )); then
        informativo "Reenvío activo (ipv4=${v4:-?}, ipv6=${v6:-?}). Se ve $(unir ', ' "${usa[@]}"), que probablemente lo necesita. Solo se audita."
    else
        nocumple "Reenvío activo (ipv4=${v4:-?}, ipv6=${v6:-?}) y no se ven contenedores ni virtualización: revisar si el equipo hace de router. Solo se audita, no se cambia."
    fi
}

# --- Kernel ----------------------------------------------------------------
leer_lh09() { leer_sysctl_lista "${S_LH09[@]}"; }
leer_lh10() { leer_sysctl_lista "${S_LH10[@]}"; }
leer_lh11() {
    [[ -e /proc/sys/kernel/yama/ptrace_scope ]] || { noaplica "El kernel no tiene Yama activo"; return 0; }
    leer_sysctl_lista "${S_LH11[@]}"
}
leer_lh12() { leer_sysctl_lista "${S_LH12[@]}"; }
leer_lh13() { leer_sysctl_lista "${S_LH13[@]}"; }
aplicar_lh09() { aplicar_sysctl_lista "${S_LH09[@]}"; }
aplicar_lh10() { aplicar_sysctl_lista "${S_LH10[@]}"; }
aplicar_lh11() { aplicar_sysctl_lista "${S_LH11[@]}"; }
aplicar_lh12() { aplicar_sysctl_lista "${S_LH12[@]}"; }
aplicar_lh13() { aplicar_sysctl_lista "${S_LH13[@]}"; }

limits_core_cero() {
    local f
    for f in /etc/security/limits.conf /etc/security/limits.d/*.conf; do
        [[ -r $f ]] || continue
        grep -Eq '^[[:space:]]*\*[[:space:]]+hard[[:space:]]+core[[:space:]]+0([[:space:]]|$)' "$f" && { printf '%s' "$f"; return 0; }
    done
    return 1
}

leer_lh14() {
    local v det=() mal=0 f pers
    v=$(sysctl_valor fs.suid_dumpable) || v=""
    if [[ -z $v ]]; then det+=("fs.suid_dumpable sin dato")
    elif [[ $v != 0 ]]; then mal=1; det+=("fs.suid_dumpable=$v (se espera 0)")
    else
        pers=$(sysctl_valor_persistente fs.suid_dumpable)
        if [[ -n $pers && ${pers%%$'\t'*} != 0 ]]; then mal=1; det+=("fs.suid_dumpable=0 ahora, pero ${pers#*$'\t'} lo deja en ${pers%%$'\t'*} al arrancar")
        else det+=("fs.suid_dumpable=0"); fi
    fi
    if f=$(limits_core_cero); then det+=("'* hard core 0' en $f")
    else mal=1; det+=("no hay '* hard core 0' en limits.conf ni limits.d"); fi
    [[ -e /lib/systemd/systemd-coredump || -e /usr/lib/systemd/systemd-coredump ]] && \
        det+=("está systemd-coredump: revisar Storage en /etc/systemd/coredump.conf (solo se informa)")
    if (( mal )); then nocumple "$(unir '; ' "${det[@]}")"; else cumple "$(unir '; ' "${det[@]}")"; fi
}

aplicar_lh14() {
    local v pers
    v=$(sysctl_valor fs.suid_dumpable) || v=""
    if [[ -n $v ]]; then
        pers=$(sysctl_valor_persistente fs.suid_dumpable)
        if [[ $v != 0 || ( -n $pers && ${pers%%$'\t'*} != 0 ) ]]; then p_sysctl fs.suid_dumpable 0 || return 1; fi
    fi
    if ! limits_core_cero >/dev/null; then
        if (( SIMULAR )); then haria "agregar '* hard core 0' en $LIMITS_ARCHIVO (rige en las sesiones nuevas)"
        else
            [[ -d ${LIMITS_ARCHIVO%/*} ]] || { motivo "no existe ${LIMITS_ARCHIVO%/*}"; return 1; }
            tx_respaldar "$LIMITS_ARCHIVO" || return 1
            archivo_fijar_clave "$LIMITS_ARCHIVO" w3 "* hard core" "* hard core 0" || return 1
            motivo "'* hard core 0' en $LIMITS_ARCHIVO (rige en las sesiones nuevas)"
        fi
    fi
    return 0
}

# --- Módulos ---------------------------------------------------------------
readonly M_LH15=(cramfs freevxfs hfs hfsplus jffs2 udf)
readonly M_LH16=(usb-storage)
readonly M_LH17=(dccp sctp rds tipc)
leer_lh15() { leer_modulos "${M_LH15[@]}"; }
leer_lh16() { leer_modulos "${M_LH16[@]}"; }
leer_lh17() { leer_modulos "${M_LH17[@]}"; }
aplicar_lh15() { aplicar_modulos "${M_LH15[@]}"; }
aplicar_lh16() { aplicar_modulos "${M_LH16[@]}"; }
aplicar_lh17() { aplicar_modulos "${M_LH17[@]}"; }

# --- SSH -------------------------------------------------------------------
leer_lh18() { leer_ssh_igual permitrootlogin "no|prohibit-password|without-password|forced-commands-only"; }

aplicar_lh18() {
    local admins u puede=()
    ssh_aplicar_precondicion || return 2
    admins=$(usuarios_admin)
    if [[ -z $admins ]]; then
        motivo "No hay otro usuario administrador (sudo/wheel) además de root: no se toca el acceso de root"
        return 2
    fi
    while IFS= read -r u; do admin_puede_entrar "$u" && puede+=("$u"); done <<<"$admins"
    if (( ${#puede[@]} == 0 )); then
        motivo "Hay administradores ($(unir ', ' $admins)) pero ninguno puede entrar por SSH con clave o contraseña: no se toca root"
        (( ES_ROOT )) || motivo "(sin root no se pueden leer las claves ni las contraseñas de otros usuarios)"
        return 2
    fi
    motivo "Administradores que pueden entrar: $(unir ', ' "${puede[@]}")"
    aplicar_ssh "PermitRootLogin prohibit-password" || return 1
    (( SIMULAR )) || aviso_sesion
    return 0
}

leer_lh19() {
    local pa kbd pam am
    ssh_precondicion_lectura || return 0
    pa=$(ssh_valor passwordauthentication); pa=${pa,,}
    kbd=$(ssh_valor_kbd)
    pam=$(ssh_valor usepam); pam=${pam,,}
    am=$(ssh_valor authenticationmethods); am=${am,,}
    if [[ $pa != no ]]; then
        nocumple "passwordauthentication ${pa:-sin valor} (se espera no) $(ssh_origen)"
    elif [[ $kbd == yes && $pam == yes && ${am:-any} == any ]]; then
        nocumple "passwordauthentication no, pero kbdinteractiveauthentication yes con UsePAM yes todavía permite pedir contraseña $(ssh_origen)"
    else
        cumple "passwordauthentication no; kbdinteractive $kbd; usepam ${pam:-?}; authenticationmethods ${am:-any} $(ssh_origen)"
    fi
}

aplicar_lh19() {
    local con_clave am pares=()
    ssh_aplicar_precondicion || return 2
    con_clave=$(admins_con_clave)
    if [[ -z $con_clave ]]; then
        motivo "Ningún usuario con sudo/wheel tiene un authorized_keys con claves y permisos válidos: para no dejar el equipo sin acceso, no se deshabilita la contraseña"
        (( ES_ROOT )) || motivo "(sin root no se pueden leer las claves de otros usuarios)"
        return 2
    fi
    motivo "Administradores con clave SSH: $con_clave"
    pares+=("PasswordAuthentication no")
    am=$(ssh_valor authenticationmethods); am=${am,,}
    if [[ ${am:-any} == any ]]; then
        [[ $(ssh_valor_kbd) == yes ]] && pares+=("$(ssh_kbd_nombre) no")
    else
        motivo "AuthenticationMethods está configurado ($am): no se toca KbdInteractiveAuthentication para no romper el doble factor"
    fi
    if [[ $(ssh_valor authorizedkeyscommand) != none ]]; then
        motivo "ojo: hay AuthorizedKeysCommand; solo se verificaron las claves en archivos"
    fi
    aplicar_ssh "${pares[@]}" || return 1
    (( SIMULAR )) || aviso_sesion
    return 0
}

leer_lh20() {
    local v
    ssh_precondicion_lectura || return 0
    v=$(ssh_valor maxauthtries)
    if [[ $v =~ ^[0-9]+$ ]] && (( 10#$v >= 1 && 10#$v <= 4 )); then cumple "maxauthtries $v $(ssh_origen)"
    else nocumple "maxauthtries ${v:-sin valor} (se espera 4 o menos) $(ssh_origen)"; fi
}
aplicar_lh20() { ssh_aplicar_precondicion || return 2; aplicar_ssh "MaxAuthTries 4"; }

leer_lh21() { leer_ssh_igual x11forwarding "no"; }
aplicar_lh21() { ssh_aplicar_precondicion || return 2; aplicar_ssh "X11Forwarding no"; }

leer_lh22() { leer_ssh_igual permitemptypasswords "no"; }
aplicar_lh22() { ssh_aplicar_precondicion || return 2; aplicar_ssh "PermitEmptyPasswords no"; }

segundos_ssh() {
    local v=${1,,} total=0 num unidad
    if [[ $v =~ ^[0-9]+$ ]]; then printf '%s' "$((10#$v))"; return 0; fi
    while [[ $v =~ ^([0-9]+)([smhdw])(.*)$ ]]; do
        num=$((10#${BASH_REMATCH[1]})); unidad=${BASH_REMATCH[2]}; v=${BASH_REMATCH[3]}
        case $unidad in
            s) total=$((total + num)) ;; m) total=$((total + num * 60)) ;;
            h) total=$((total + num * 3600)) ;; d) total=$((total + num * 86400)) ;;
            w) total=$((total + num * 604800)) ;;
        esac
    done
    [[ -z $v ]] || return 1
    printf '%s' "$total"
}

leer_lh23() {
    local v s
    ssh_precondicion_lectura || return 0
    v=$(ssh_valor logingracetime)
    if s=$(segundos_ssh "$v") && (( s >= 1 && s <= 60 )); then cumple "logingracetime $v $(ssh_origen)"
    else nocumple "logingracetime ${v:-sin valor} (se espera entre 1 y 60 segundos) $(ssh_origen)"; fi
}
aplicar_lh23() { ssh_aplicar_precondicion || return 2; aplicar_ssh "LoginGraceTime 60"; }

leer_lh24() {
    local i c si
    ssh_precondicion_lectura || return 0
    i=$(ssh_valor clientaliveinterval); c=$(ssh_valor clientalivecountmax)
    si=$(segundos_ssh "$i") || si=-1
    if (( si >= 1 && si <= 300 )) && [[ $c =~ ^[0-9]+$ ]] && (( 10#$c >= 1 && 10#$c <= 3 )); then
        cumple "clientaliveinterval $i; clientalivecountmax $c $(ssh_origen)"
    else
        nocumple "clientaliveinterval ${i:-?}; clientalivecountmax ${c:-?} (se espera 1 a 300 y 1 a 3) $(ssh_origen)"
    fi
}
aplicar_lh24() { ssh_aplicar_precondicion || return 2; aplicar_ssh "ClientAliveInterval 300" "ClientAliveCountMax 3"; }

# --- Archivos y cuentas ----------------------------------------------------
leer_lh25() {
    local f det=() mal=0 hayf=0
    for f in /etc/shadow /etc/gshadow; do
        [[ -e $f ]] || continue
        hayf=1
        if permiso_ok "$f" 7137 "root" "root shadow"; then det+=("$f $(stat -c '%a %U:%G' -- "$f")")
        else mal=1; det+=("$f $(stat -c '%a %U:%G' -- "$f") (se espera 640 o menos, root:root o root:shadow)"); fi
    done
    (( hayf )) || { noaplica "No hay /etc/shadow ni /etc/gshadow"; return 0; }
    if (( mal )); then nocumple "$(unir '; ' "${det[@]}")"; else cumple "$(unir '; ' "${det[@]}")"; fi
}
aplicar_lh25() {
    local f g
    for f in /etc/shadow /etc/gshadow; do
        [[ -e $f ]] || continue
        permiso_ok "$f" 7137 "root" "root shadow" && continue
        g=$(stat -c '%G' -- "$f")
        if [[ $g != root && $g != shadow ]]; then
            if getent group shadow >/dev/null 2>&1; then g=shadow; else g=root; fi
        fi
        p_permisos "$f" "a-st,u-x,g-wx,o-rwx" root "$g" || return 1
    done
}

leer_lh26() {
    local f det=() mal=0
    for f in /etc/passwd /etc/group; do
        [[ -e $f ]] || continue
        if permiso_ok "$f" 7133 "root" "root"; then det+=("$f $(stat -c '%a %U:%G' -- "$f")")
        else mal=1; det+=("$f $(stat -c '%a %U:%G' -- "$f") (se espera 644 o menos, root:root)"); fi
    done
    if (( mal )); then nocumple "$(unir '; ' "${det[@]}")"; else cumple "$(unir '; ' "${det[@]}")"; fi
}
aplicar_lh26() {
    local f
    for f in /etc/passwd /etc/group; do
        [[ -e $f ]] || continue
        permiso_ok "$f" 7133 "root" "root" && continue
        p_permisos "$f" "a-st,u-x,go-wx" root root || return 1
    done
}

readonly CRON_DIRS=(/etc/cron.hourly /etc/cron.daily /etc/cron.weekly /etc/cron.monthly /etc/cron.d)
leer_lh27() {
    local f det=() mal=0 hayf=0
    if [[ -e /etc/crontab ]]; then
        hayf=1
        if permiso_ok /etc/crontab 7177 root root; then det+=("/etc/crontab $(stat -c '%a %U:%G' /etc/crontab)")
        else mal=1; det+=("/etc/crontab $(stat -c '%a %U:%G' /etc/crontab) (se espera 600, root:root)"); fi
    fi
    for f in "${CRON_DIRS[@]}"; do
        [[ -d $f ]] || continue
        hayf=1
        if permiso_ok "$f" 7077 root root; then det+=("$f $(stat -c '%a' -- "$f")")
        else mal=1; det+=("$f $(stat -c '%a %U:%G' -- "$f") (se espera 700, root:root)"); fi
    done
    (( hayf )) || { noaplica "No hay cron instalado"; return 0; }
    if (( mal )); then nocumple "$(unir '; ' "${det[@]}")"; else cumple "$(unir '; ' "${det[@]}")"; fi
}
aplicar_lh27() {
    local f
    if [[ -e /etc/crontab ]] && ! permiso_ok /etc/crontab 7177 root root; then
        p_permisos /etc/crontab "a-st,u-x,go-rwx" root root || return 1
    fi
    for f in "${CRON_DIRS[@]}"; do
        [[ -d $f ]] || continue
        permiso_ok "$f" 7077 root root && continue
        p_permisos "$f" "go-rwx" root root || return 1
    done
}

leer_lh28() {
    local v nota=() f
    [[ -r /etc/login.defs ]] || { noaplica "No hay /etc/login.defs"; return 0; }
    v=$(logindefs_valor UMASK)
    for f in /etc/profile /etc/bash.bashrc /etc/bashrc /etc/profile.d/*.sh; do
        [[ -r $f ]] || continue
        grep -Eq '^[[:space:]]*umask[[:space:]]+0*(0[0-2]|2[0-2])([^0-9]|$)' "$f" && nota+=("$f fija un umask más abierto en las shells")
    done
    if ! grep -Rqs 'pam_umask' /etc/pam.d 2>/dev/null; then nota+=("pam_umask no está en /etc/pam.d: el valor rige para cuentas nuevas y para quien lo lea")
    fi
    local extra=""; (( ${#nota[@]} > 0 )) && extra=". Ojo: $(unir '; ' "${nota[@]}") (solo se informa)"
    if [[ $v =~ ^[0-7]+$ ]] && (( (8#$v & 8#027) == 8#027 )); then cumple "UMASK $v en /etc/login.defs$extra"
    else nocumple "UMASK ${v:-sin valor} en /etc/login.defs (se espera 027 o más cerrado)$extra"; fi
}
aplicar_lh28() { p_logindefs UMASK 027; }

leer_lh29() {
    local max min warn det=() mal=0 viejas=""
    [[ -r /etc/login.defs ]] || { noaplica "No hay /etc/login.defs"; return 0; }
    max=$(logindefs_valor PASS_MAX_DAYS); min=$(logindefs_valor PASS_MIN_DAYS); warn=$(logindefs_valor PASS_WARN_AGE)
    if [[ $max =~ ^[0-9]+$ ]] && (( 10#$max >= 1 && 10#$max <= 365 )); then det+=("PASS_MAX_DAYS $max")
    else mal=1; det+=("PASS_MAX_DAYS ${max:-sin valor} (se espera 365 o menos)"); fi
    if [[ $min =~ ^[0-9]+$ ]] && (( 10#$min >= 1 )); then det+=("PASS_MIN_DAYS $min")
    else mal=1; det+=("PASS_MIN_DAYS ${min:-sin valor} (se espera 1 o más)"); fi
    if [[ $warn =~ ^[0-9]+$ ]] && (( 10#$warn >= 7 )); then det+=("PASS_WARN_AGE $warn")
    else mal=1; det+=("PASS_WARN_AGE ${warn:-sin valor} (se espera 7 o más)"); fi
    if [[ -r /etc/shadow ]]; then
        viejas=$(awk -F: '$2 ~ /^\$/ && ($5 == "" || $5 > 365) { n++ } END { print n + 0 }' /etc/shadow)
        (( viejas > 0 )) && det+=("$viejas cuentas con contraseña ya existentes siguen sin vencimiento de 365 días (rige solo para cuentas nuevas; se cambian con chage)")
    fi
    if (( mal )); then nocumple "$(unir '; ' "${det[@]}")"; else cumple "$(unir '; ' "${det[@]}")"; fi
}
aplicar_lh29() {
    local max min warn
    max=$(logindefs_valor PASS_MAX_DAYS); min=$(logindefs_valor PASS_MIN_DAYS); warn=$(logindefs_valor PASS_WARN_AGE)
    if ! [[ $max =~ ^[0-9]+$ ]] || (( 10#$max < 1 || 10#$max > 365 )); then p_logindefs PASS_MAX_DAYS 365 || return 1; fi
    if ! [[ $min =~ ^[0-9]+$ ]] || (( 10#$min < 1 )); then p_logindefs PASS_MIN_DAYS 1 || return 1; fi
    if ! [[ $warn =~ ^[0-9]+$ ]] || (( 10#$warn < 7 )); then p_logindefs PASS_WARN_AGE 7 || return 1; fi
    motivo "rige para las cuentas que se creen desde ahora; las existentes no cambian"
}

# --- Solo auditoría --------------------------------------------------------
leer_lh30() {
    local opts falta=() o
    opts=$(awk '$2 == "/tmp" { o = $4 } END { print o }' /proc/self/mounts 2>/dev/null)
    if [[ -z $opts ]]; then nocumple "/tmp no está montado aparte (vive en la raíz), así que no puede llevar nodev, nosuid ni noexec"; return 0; fi
    for o in nodev nosuid noexec; do [[ ",$opts," == *",$o,"* ]] || falta+=("$o"); done
    if (( ${#falta[@]} == 0 )); then cumple "/tmp montado con $opts"
    else nocumple "/tmp montado sin $(unir ', ' "${falta[@]}") (opciones: $opts)"; fi
}

leer_lh31() {
    local bin=""
    for bin in /sbin/auditd /usr/sbin/auditd; do [[ -x $bin ]] && break; bin=""; done
    if [[ -z $bin ]]; then nocumple "auditd no está instalado (no se instala nada: queda para el administrador)"; return 0; fi
    if servicio_activo auditd; then cumple "auditd instalado y activo"
    else nocumple "auditd instalado pero no está activo"; fi
}

leer_lh32() {
    local cfg
    case $FAMILIA in
        debian)
            if ! dpkg-query -W -f='${Status}' unattended-upgrades 2>/dev/null | grep -q 'install ok installed'; then
                nocumple "unattended-upgrades no está instalado"; return 0
            fi
            cfg=$(apt-config dump 2>/dev/null | grep -E '^APT::Periodic::Unattended-Upgrade ' | tail -n 1)
            if [[ $cfg == *'"1"'* ]]; then cumple "unattended-upgrades instalado y habilitado (APT::Periodic::Unattended-Upgrade 1)"
            else nocumple "unattended-upgrades instalado pero APT::Periodic::Unattended-Upgrade no está en 1"; fi ;;
        rhel)
            if rpm -q dnf-automatic >/dev/null 2>&1; then
                local t
                for t in dnf-automatic-install.timer dnf-automatic.timer; do
                    if servicio_activo "$t"; then
                        local ap; ap=$(awk -F= '/^[ \t]*apply_updates/ { gsub(/[ \t]/, "", $2); print $2 }' /etc/dnf/automatic.conf 2>/dev/null)
                        if [[ $t == dnf-automatic-install.timer || ${ap,,} == yes ]]; then cumple "$t activo e instala las actualizaciones"
                        else nocumple "$t activo pero apply_updates no está en yes: solo descarga o avisa"; fi
                        return 0
                    fi
                done
                nocumple "dnf-automatic instalado pero sin timer activo"
            elif rpm -q yum-cron >/dev/null 2>&1; then
                if servicio_activo yum-cron; then cumple "yum-cron activo"; else nocumple "yum-cron instalado pero no activo"; fi
            else
                nocumple "No hay dnf-automatic ni yum-cron instalados"
            fi ;;
        *) noaplica "Distribución no reconocida: no se sabe qué herramienta de actualizaciones usa" ;;
    esac
}

leer_lh33() {
    local activos=() reglas
    if hay ufw; then
        if (( ES_ROOT )); then ufw status 2>/dev/null | grep -q '^Status: active' && activos+=("ufw")
        elif grep -Eqs '^ENABLED=yes' /etc/ufw/ufw.conf; then activos+=("ufw (según ufw.conf)"); fi
    fi
    servicio_activo firewalld && activos+=("firewalld")
    if hay nft && (( ES_ROOT )); then
        reglas=$(nft list ruleset 2>/dev/null | grep -c 'hook input')
        (( reglas > 0 )) && activos+=("nftables ($reglas cadenas de entrada)")
    elif servicio_activo nftables; then
        activos+=("servicio nftables activo")
    fi
    if hay iptables && (( ES_ROOT )); then
        if iptables -S INPUT 2>/dev/null | grep -Eq '^-A INPUT|^-P INPUT (DROP|REJECT)'; then activos+=("iptables con reglas de entrada"); fi
    fi
    if (( ${#activos[@]} > 0 )); then cumple "Firewall: $(unir ', ' "${activos[@]}"). Solo se audita: el script nunca activa un firewall"
    elif (( ! ES_ROOT )); then no_leido "reglas de nftables/iptables"; fallo "Sin root no se pueden leer las reglas de nftables ni iptables: corré con sudo"
    else nocumple "No se encontró firewall activo (ufw, firewalld, nftables o iptables). Solo se audita: activarlo puede cortar el SSH en uso"; fi
}

leer_lh34() {
    local extra
    extra=$(awk -F: '$3 == 0 && $1 != "root" { printf "%s ", $1 }' /etc/passwd 2>/dev/null)
    if [[ -z $extra ]]; then cumple "Solo root tiene UID 0"
    else nocumple "Cuentas con UID 0 además de root: $extra"; fi
}

leer_lh35() {
    local vacias
    vacias=$(awk -F: '$2 == "" { printf "%s ", $1 }' /etc/passwd 2>/dev/null)
    if [[ ! -r /etc/shadow ]]; then
        no_leido /etc/shadow
        if [[ -n $vacias ]]; then nocumple "Cuentas con contraseña vacía en /etc/passwd: $vacias (además, /etc/shadow necesita root)"
        else fallo "Sin permisos para leer /etc/shadow: corré con sudo"; fi
        return 0
    fi
    vacias+=$(awk -F: '$2 == "" { printf "%s ", $1 }' /etc/shadow)
    if [[ -z $vacias ]]; then cumple "No hay cuentas sin contraseña"
    else nocumple "Cuentas sin contraseña: $vacias"; fi
}

leer_lh36() {
    local lista n muestra lim=""
    hay timeout && lim="timeout 300"
    lista=$($lim find / -xdev -type d -perm -0002 ! -perm -1000 -print 2>/dev/null)
    (( ES_ROOT )) || no_leido "carpetas sin permiso de lectura al buscar world-writable"
    if [[ -z $lista ]]; then cumple "No hay carpetas con escritura para todos sin sticky bit en / $( (( ES_ROOT )) || echo '(sin root se revisó solo lo legible)')"; return 0; fi
    n=$(wc -l <<<"$lista")
    muestra=$(head -n 15 <<<"$lista" | tr '\n' ' ')
    nocumple "$n carpetas con escritura para todos y sin sticky bit: $muestra$( (( n > 15 )) && echo '...')"
}

leer_lh37() {
    local lista
    if hay ss; then
        lista=$(ss -tuln 2>/dev/null | awk 'NR > 1 { print $1 " " $5 }' | sort -u | tr '\n' ',' | sed 's/,$//; s/,/, /g')
        if (( ES_ROOT )); then
            local procs; procs=$(ss -tulnp 2>/dev/null | grep -oE 'users:\(\("[^"]+"' | cut -d'"' -f2 | sort -u | tr '\n' ' ')
            [[ -n $procs ]] && lista+=". Procesos: $procs"
        fi
    elif hay netstat; then
        lista=$(netstat -tuln 2>/dev/null | awk 'NR > 2 { print $1 " " $4 }' | sort -u | tr '\n' ',' | sed 's/,$//; s/,/, /g')
    else
        fallo "No están ss ni netstat"; return 0
    fi
    informativo "En escucha: ${lista:-nada}. Revisar que cada servicio tenga razón de estar (solo se informa)"
}

# =============================================================================
# Registro de controles
#   id | título | categoría | por qué | esperado | riesgo | qué puede romper |
#   revertible | función de lectura | función de aplicación
# =============================================================================
control() {
    local id=$1
    CONTROLES+=("$id")
    CT_TITULO[$id]=$2; CT_CATEGORIA[$id]=$3; CT_PORQUE[$id]=$4; CT_ESPERADO[$id]=$5
    CT_RIESGO[$id]=$6; CT_RIESGO_DET[$id]=$7; CT_REVERTIBLE[$id]=$8
    CT_LEER[$id]=$9; CT_APLICAR[$id]=${10}
}

registrar_controles() {
control LH-01 "Filtrado de ruta inversa (rp_filter)" "Red" \
    "Descarta paquetes con dirección de origen falsificada." \
    "rp_filter = 1 en all y default" medio \
    "Puede cortar tráfico con ruteo asimétrico: equipos con varias placas, VPN o balanceo." "sí" leer_lh01 aplicar_lh01
control LH-02 "No aceptar redirecciones ICMP" "Red" \
    "Evita que un tercero cambie las rutas del equipo con ICMP redirect." \
    "accept_redirects y secure_redirects = 0 (IPv4 e IPv6)" bajo \
    "Casi nunca rompe nada en servidores con ruta por defecto fija." "sí" leer_lh02 aplicar_lh02
control LH-03 "No enviar redirecciones ICMP" "Red" \
    "Un servidor que no es router no tiene por qué mandar redirects." \
    "send_redirects = 0" bajo "Un router real deja de sugerir rutas mejores a sus clientes." "sí" leer_lh03 aplicar_lh03
control LH-04 "No aceptar enrutamiento de origen" "Red" \
    "El source route deja que el emisor elija el camino y saltee controles." \
    "accept_source_route = 0 (IPv4 e IPv6)" bajo "Nada en uso normal." "sí" leer_lh04 aplicar_lh04
control LH-05 "SYN cookies" "Red" \
    "Ayuda a resistir inundaciones de SYN." "tcp_syncookies = 1" bajo \
    "Nada en uso normal; bajo ataque se pierden algunas opciones TCP." "sí" leer_lh05 aplicar_lh05
control LH-06 "Registrar paquetes marcianos" "Red" \
    "Deja rastro en el registro de paquetes con direcciones imposibles." "log_martians = 1" bajo \
    "Más líneas en el registro del kernel." "sí" leer_lh06 aplicar_lh06
control LH-07 "Ignorar ICMP a broadcast y respuestas erróneas" "Red" \
    "Evita que el equipo participe de ataques smurf y llene el registro." \
    "icmp_echo_ignore_broadcasts = 1, icmp_ignore_bogus_error_responses = 1" bajo \
    "Deja de responder ping a broadcast." "sí" leer_lh07 aplicar_lh07
control LH-08 "Reenvío de paquetes (ip_forward)" "Red" \
    "Si el equipo no es router, no debería reenviar tráfico entre redes." \
    "ip_forward = 0 salvo que sea router o tenga contenedores" ninguno \
    "Solo se audita: apagarlo rompe Docker, Kubernetes, VPN y routers." "solo auditoría" leer_lh08 ""
control LH-09 "Ocultar punteros del kernel" "Kernel" \
    "Dificulta explotar fallas del kernel ocultando sus direcciones." "kptr_restrict >= 1" bajo \
    "Herramientas de perfilado sin root ven ceros en lugar de direcciones." "sí" leer_lh09 aplicar_lh09
control LH-10 "Restringir dmesg" "Kernel" \
    "El registro del kernel puede filtrar direcciones y datos del hardware." "dmesg_restrict = 1" bajo \
    "Usuarios sin root dejan de poder leer dmesg." "sí" leer_lh10 aplicar_lh10
control LH-11 "Restringir ptrace (Yama)" "Kernel" \
    "Un proceso comprometido no puede leer la memoria de otros del mismo usuario." "ptrace_scope >= 1" medio \
    "gdb o strace -p sobre procesos ajenos y algunos agentes de monitoreo dejan de funcionar sin root." "sí" leer_lh11 aplicar_lh11
control LH-12 "Aleatorización de memoria (ASLR)" "Kernel" \
    "Hace más difícil explotar desbordes de memoria." "randomize_va_space = 2" bajo \
    "Nada en uso normal (es el valor por defecto)." "sí" leer_lh12 aplicar_lh12
control LH-13 "Protección de enlaces duros y simbólicos" "Kernel" \
    "Corta ataques de carrera con enlaces en carpetas compartidas como /tmp." \
    "protected_hardlinks = 1, protected_symlinks = 1" bajo "Nada en uso normal (es el valor por defecto)." "sí" leer_lh13 aplicar_lh13
control LH-14 "Volcados de memoria limitados" "Kernel" \
    "Un volcado de un programa con privilegios puede dejar contraseñas o claves en disco." \
    "fs.suid_dumpable = 0 y '* hard core 0'" bajo \
    "Los programas dejan de generar core dumps para depurar." "sí" leer_lh14 aplicar_lh14
control LH-15 "Sistemas de archivos poco usados" "Módulos" \
    "Menos código del kernel cargable, menos superficie de ataque." \
    "cramfs, freevxfs, hfs, hfsplus, jffs2 y udf no se pueden cargar" bajo \
    "No se pueden montar esos formatos (udf: DVD y la imagen de aprovisionamiento de Azure). Si alguno está cargado, se saltea." "sí" leer_lh15 aplicar_lh15
control LH-16 "Almacenamiento USB" "Módulos" \
    "Evita copiar datos o meter software por memorias USB." "usb-storage no se puede cargar" medio \
    "Dejan de andar memorias y discos USB, incluidos los de respaldo." "sí" leer_lh16 aplicar_lh16
control LH-17 "Protocolos de red poco usados" "Módulos" \
    "dccp, sctp, rds y tipc tuvieron fallas graves y casi nadie los usa." \
    "dccp, sctp, rds y tipc no se pueden cargar" bajo \
    "sctp lo usan algunas centrales telefónicas y telecomunicaciones. Si está cargado, se saltea." "sí" leer_lh17 aplicar_lh17
control LH-18 "SSH: acceso de root" "SSH" \
    "Root no debería entrar por SSH con contraseña." "PermitRootLogin no o prohibit-password" medio \
    "Root deja de entrar con contraseña por SSH (con clave sigue). Solo se aplica si hay otro administrador que pueda entrar." "sí" leer_lh18 aplicar_lh18
control LH-19 "SSH: ingreso con contraseña" "SSH" \
    "Con solo claves, la fuerza bruta de contraseñas deja de servir." "PasswordAuthentication no" alto \
    "Quien entra con contraseña queda afuera. Solo se aplica si un usuario con sudo/wheel tiene authorized_keys válido." "sí" leer_lh19 aplicar_lh19
control LH-20 "SSH: intentos por conexión" "SSH" \
    "Frena la fuerza bruta dentro de una misma conexión." "MaxAuthTries 4 o menos" bajo \
    "Quien tiene muchas claves cargadas en el agente puede ser rechazado antes de probar la correcta." "sí" leer_lh20 aplicar_lh20
control LH-21 "SSH: reenvío X11" "SSH" \
    "El reenvío gráfico abre un canal de ataque hacia el cliente." "X11Forwarding no" bajo \
    "No se pueden abrir programas gráficos remotos por SSH." "sí" leer_lh21 aplicar_lh21
control LH-22 "SSH: contraseñas vacías" "SSH" \
    "Una cuenta sin contraseña no debe poder entrar." "PermitEmptyPasswords no" bajo "Nada en uso normal." "sí" leer_lh22 aplicar_lh22
control LH-23 "SSH: tiempo para autenticarse" "SSH" \
    "Menos conexiones colgadas ocupando lugar." "LoginGraceTime 60 o menos" bajo \
    "Enlaces muy lentos o doble factor demorado pueden quedar cortos." "sí" leer_lh23 aplicar_lh23
control LH-24 "SSH: detección de sesiones muertas" "SSH" \
    "Cierra las sesiones cuyo cliente ya no responde." "ClientAliveInterval 300 o menos, ClientAliveCountMax 3 o menos" bajo \
    "Solo corta clientes que no responden; una sesión inactiva pero viva sigue." "sí" leer_lh24 aplicar_lh24
control LH-25 "Permisos de /etc/shadow y /etc/gshadow" "Archivos" \
    "Ahí están los hashes de las contraseñas." "640 o menos, root:root o root:shadow" bajo "Nada en uso normal." "sí" leer_lh25 aplicar_lh25
control LH-26 "Permisos de /etc/passwd y /etc/group" "Archivos" \
    "Nadie más que root debería poder modificarlos." "644 o menos, root:root" bajo "Nada en uso normal." "sí" leer_lh26 aplicar_lh26
control LH-27 "Permisos de cron" "Archivos" \
    "Si alguien puede escribir en cron, ejecuta como root." "/etc/crontab 600 y /etc/cron.* 700, root:root" bajo \
    "Usuarios sin root dejan de poder ver las tareas del sistema." "sí" leer_lh27 aplicar_lh27
control LH-28 "umask por defecto" "Cuentas" \
    "Los archivos nuevos no quedan legibles para cualquiera." "UMASK 027 en /etc/login.defs" medio \
    "Archivos que otros usuarios o servicios necesitaban leer (por ejemplo contenido web) pueden quedar cerrados." "sí" leer_lh28 aplicar_lh28
control LH-29 "Vencimiento de contraseñas" "Cuentas" \
    "Limita cuánto sirve una contraseña filtrada." "PASS_MAX_DAYS 365 o menos, PASS_MIN_DAYS 1 o más, PASS_WARN_AGE 7 o más" medio \
    "Las cuentas nuevas con contraseña (incluidas las de servicio) vencen al año si nadie la cambia." "sí" leer_lh29 aplicar_lh29
control LH-30 "/tmp separado con nodev, nosuid y noexec" "Particiones" \
    "Impide ejecutar programas o dispositivos dejados en /tmp." "/tmp montado con nodev,nosuid,noexec" ninguno \
    "Solo se audita: cambiar el montaje necesita una ventana y puede romper instaladores." "solo auditoría" leer_lh30 ""
control LH-31 "auditd instalado y activo" "Registro" \
    "Sin auditd no queda rastro detallado de quién hizo qué." "auditd instalado y activo" ninguno \
    "Solo se audita: el script no instala paquetes." "solo auditoría" leer_lh31 ""
control LH-32 "Actualizaciones automáticas de seguridad" "Mantenimiento" \
    "Los parches de seguridad llegan sin esperar a nadie." "unattended-upgrades o dnf-automatic activos" ninguno \
    "Solo se audita: activarlo es decisión del administrador." "solo auditoría" leer_lh32 ""
control LH-33 "Firewall activo" "Red" \
    "Sin firewall, cualquier servicio que se abra queda expuesto." "ufw, firewalld o nftables con reglas" ninguno \
    "Solo se audita: activar un firewall puede cortar el SSH en uso." "solo auditoría" leer_lh33 ""
control LH-34 "Cuentas con UID 0 además de root" "Cuentas" \
    "Una cuenta extra con UID 0 es root con otro nombre." "solo root con UID 0" ninguno \
    "Solo se audita." "solo auditoría" leer_lh34 ""
control LH-35 "Cuentas sin contraseña" "Cuentas" \
    "Una cuenta con contraseña vacía es una puerta abierta." "ninguna cuenta con contraseña vacía" ninguno \
    "Solo se audita." "solo auditoría" leer_lh35 ""
control LH-36 "Carpetas con escritura para todos sin sticky bit" "Archivos" \
    "Cualquiera puede borrar o reemplazar archivos ajenos ahí." "ninguna en /" ninguno \
    "Solo se audita." "solo auditoría" leer_lh36 ""
control LH-37 "Servicios en escucha" "Red" \
    "Cada puerto abierto es superficie de ataque." "solo los servicios necesarios" ninguno \
    "Solo se informa: no entra en el puntaje." "solo auditoría" leer_lh37 ""
}

# =============================================================================
# Motor: lectura, aplicación, informes
# =============================================================================
evaluar() {
    local id=$1 rc estado detalle
    : >"$RES_FILE"
    ( "${CT_LEER[$id]}" ) 2>>"$LOG"
    rc=$?
    { IFS= read -r estado; IFS= read -r detalle; } <"$RES_FILE"
    if [[ -z ${estado:-} ]]; then
        estado="Error"; detalle="La lectura falló (código $rc). Ver registro.log"
    fi
    RES_ESTADO[$id]=$estado
    RES_DETALLE[$id]=${detalle:-}
    registrar "$id [$estado] ${detalle:-}"
}

color_estado() {
    case $1 in
        "Cumple") printf '%s' "$K_VERDE" ;;
        "No cumple") printf '%s' "$K_ROJO" ;;
        "Error") printf '%s' "$K_AMAR" ;;
        "Informativo") printf '%s' "$K_AZULT" ;;
        *) printf '%s' "$K_GRIS" ;;
    esac
}

mostrar_resultado() {
    local id=$1 e=${RES_ESTADO[$1]:-}
    printf '  %s%-6s%s %s%-11s%s %s %s(riesgo %s)%s\n' "$K_NEG" "$id" "$K_FIN" "$(color_estado "$e")" "$e" "$K_FIN" \
        "${CT_TITULO[$id]}" "$K_GRIS" "${CT_RIESGO[$id]}" "$K_FIN"
    printf '         %s%s%s\n' "$K_GRIS" "${RES_DETALLE[$id]:-}" "$K_FIN"
    [[ -n ${RES_ACCION[$id]:-} ]] && printf '         %s%s%s\n' "$K_AZULT" "${RES_ACCION[$id]}" "$K_FIN"
    return 0
}

auditar_seleccion() {
    local id
    seccion "Auditoría ($( (( ES_ROOT )) && echo 'con root' || echo 'sin root: lo que no se pueda leer queda avisado'))"
    for id in "${SELECCION[@]}"; do
        evaluar "$id"
        mostrar_resultado "$id"
    done
}

puntaje() {
    local id c=0 n=0
    for id in "${SELECCION[@]}"; do
        case ${RES_ESTADO[$id]:-} in
            "Cumple") c=$((c + 1)); n=$((n + 1)) ;;
            "No cumple") n=$((n + 1)) ;;
        esac
    done
    if (( n == 0 )); then printf '0 0 0'; else printf '%s %s %s' $(( (c * 100 + n / 2) / n )) "$c" "$n"; fi
}

contar() {
    local id k=0
    for id in "${SELECCION[@]}"; do [[ ${RES_ESTADO[$id]:-} == "$1" ]] && k=$((k + 1)); done
    printf '%s' "$k"
}

csv_campo() { local v=${1//\"/\"\"}; printf '"%s"' "$v"; }

generar_csv() {
    local f="$RUN_DIR/informe.csv" id
    {
        printf 'id;titulo;categoria;riesgo;revertible;estado;detalle;accion;esperado\n'
        for id in "${SELECCION[@]}"; do
            printf '%s;%s;%s;%s;%s;%s;%s;%s;%s\n' "$id" "$(csv_campo "${CT_TITULO[$id]}")" \
                "$(csv_campo "${CT_CATEGORIA[$id]}")" "${CT_RIESGO[$id]}" "$(csv_campo "${CT_REVERTIBLE[$id]}")" \
                "$(csv_campo "${RES_ESTADO[$id]:-}")" "$(csv_campo "${RES_DETALLE[$id]:-}")" \
                "$(csv_campo "${RES_ACCION[$id]:-}")" "$(csv_campo "${CT_ESPERADO[$id]}")"
        done
    } >"$f"
}

html() {
    local s=$1
    s=${s//&/&amp;}; s=${s//</&lt;}; s=${s//>/&gt;}; s=${s//\"/&quot;}; s=${s//\'/&#39;}
    printf '%s' "$s"
}

clase_estado() {
    case $1 in
        "Cumple") printf 'ok' ;; "No cumple") printf 'mal' ;; "Error") printf 'err' ;;
        "Informativo") printf 'inf' ;; *) printf 'na' ;;
    esac
}

generar_html() {
    local f="$RUN_DIR/informe.html" id p c n fecha modo_txt
    read -r p c n < <(puntaje)
    fecha=$(date '+%d/%m/%Y %H:%M')
    case $1 in
        auditar) modo_txt="Auditoría (sin cambios)" ;;
        simular) modo_txt="Simulación (sin cambios)" ;;
        aplicar) modo_txt="Aplicación" ;;
        *) modo_txt=$1 ;;
    esac
    {
        cat <<EOF
<!DOCTYPE html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>AllSafe · Gjallarhorn · Hardening de Linux · $(html "$EQUIPO")</title>
<style>
:root { --azul: #2f6fe4; --azul-texto: #1d4fb8; --tinta: #1b2330; --gris: #5b6472; --linea: #dfe3ea; --fondo: #f5f7fa; }
* { box-sizing: border-box; }
body { margin: 0; font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; font-size: 14px; color: var(--tinta); background: var(--fondo); line-height: 1.45; }
header { background: #0f1724; color: #fff; padding: 28px 32px 24px; }
header .marca { font-size: 13px; letter-spacing: .12em; text-transform: uppercase; color: #8fb3ff; font-weight: 600; }
header h1 { margin: 6px 0 4px; font-size: 24px; font-weight: 650; }
header p { margin: 0; color: #c4ccd8; font-size: 13px; }
main { max-width: 1180px; margin: 0 auto; padding: 24px 32px 40px; }
.resumen { display: flex; flex-wrap: wrap; gap: 16px; margin-bottom: 24px; }
.tarjeta { background: #fff; border: 1px solid var(--linea); border-radius: 8px; padding: 16px 20px; min-width: 150px; }
.tarjeta .num { font-size: 30px; font-weight: 700; }
.tarjeta .eti { font-size: 12px; color: var(--gris); text-transform: uppercase; letter-spacing: .06em; }
.tarjeta.puntaje .num { color: var(--azul-texto); font-size: 40px; }
table { width: 100%; border-collapse: collapse; background: #fff; border: 1px solid var(--linea); border-radius: 8px; overflow: hidden; }
th { text-align: left; font-size: 12px; text-transform: uppercase; letter-spacing: .05em; color: var(--gris); background: #eef1f6; padding: 10px 12px; }
td { padding: 10px 12px; border-top: 1px solid var(--linea); vertical-align: top; font-size: 13px; }
td.id { font-weight: 700; white-space: nowrap; color: var(--azul-texto); }
td .det { color: var(--gris); font-size: 12px; margin-top: 4px; word-break: break-word; }
td .acc { color: var(--azul-texto); font-size: 12px; margin-top: 4px; }
.estado { display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 12px; font-weight: 600; white-space: nowrap; }
.ok { background: #e3f4e8; color: #17622f; } .mal { background: #fde7e7; color: #a11a1a; }
.err { background: #fff1d6; color: #7a4a00; } .na { background: #eceff3; color: #4a525e; } .inf { background: #e5eefc; color: #1d4fb8; }
footer { color: var(--gris); font-size: 12px; margin-top: 24px; }
</style>
</head>
<body>
<header>
<div class="marca">AllSafe · Gjallarhorn</div>
<h1>$(html "$SUBTITULO")</h1>
<p>Equipo $(html "$EQUIPO") · $(html "$DISTRO_NOMBRE") · kernel $(html "$KVER") · $(html "$modo_txt") · $(html "$fecha") · versión $(html "$VERSION")</p>
</header>
<main>
<section class="resumen">
<div class="tarjeta puntaje"><div class="num">$p %</div><div class="eti">Puntaje ($c de $n evaluables)</div></div>
<div class="tarjeta"><div class="num">$(contar "Cumple")</div><div class="eti">Cumple</div></div>
<div class="tarjeta"><div class="num">$(contar "No cumple")</div><div class="eti">No cumple</div></div>
<div class="tarjeta"><div class="num">$(contar "No aplica")</div><div class="eti">No aplica</div></div>
<div class="tarjeta"><div class="num">$(contar "Error")</div><div class="eti">Error</div></div>
<div class="tarjeta"><div class="num">$(contar "Informativo")</div><div class="eti">Informativo</div></div>
</section>
<table>
<thead><tr><th>Id</th><th>Control</th><th>Categoría</th><th>Riesgo</th><th>Revertible</th><th>Estado</th></tr></thead>
<tbody>
EOF
        for id in "${SELECCION[@]}"; do
            printf '<tr><td class="id">%s</td><td><strong>%s</strong><div class="det">%s</div><div class="det">Esperado: %s</div><div class="det">%s</div>' \
                "$(html "$id")" "$(html "${CT_TITULO[$id]}")" "$(html "${CT_PORQUE[$id]}")" \
                "$(html "${CT_ESPERADO[$id]}")" "$(html "${RES_DETALLE[$id]:-}")"
            [[ -n ${RES_ACCION[$id]:-} ]] && printf '<div class="acc">%s</div>' "$(html "${RES_ACCION[$id]}")"
            printf '</td><td>%s</td><td>%s<div class="det">%s</div></td><td>%s</td><td><span class="estado %s">%s</span></td></tr>\n' \
                "$(html "${CT_CATEGORIA[$id]}")" "$(html "${CT_RIESGO[$id]}")" "$(html "${CT_RIESGO_DET[$id]}")" \
                "$(html "${CT_REVERTIBLE[$id]}")" "$(clase_estado "${RES_ESTADO[$id]:-}")" "$(html "${RES_ESTADO[$id]:-}")"
        done
        cat <<EOF
</tbody>
</table>
<footer>
<p>El puntaje cuenta solo los controles que se pudieron evaluar (Cumple y No cumple). No aplica, Error e Informativo quedan afuera.</p>
<p>Carpeta de la corrida: $(html "$RUN_DIR")</p>
<p>AllSafe Security Solutions · Gjallarhorn. Controles basados en líneas base públicas de seguridad de la industria.</p>
</footer>
</main>
</body>
</html>
EOF
    } >"$f"
}

cerrar_informes() {
    local modo=$1 p c n
    generar_csv
    generar_html "$modo"
    read -r p c n < <(puntaje)
    seccion "Resumen"
    printf '  Puntaje: %s%s %%%s (%s de %s controles evaluables cumplen)\n' "$K_AZUL" "$p" "$K_FIN" "$c" "$n"
    printf '  Cumple %s · No cumple %s · No aplica %s · Error %s · Informativo %s\n' \
        "$(contar 'Cumple')" "$(contar 'No cumple')" "$(contar 'No aplica')" "$(contar 'Error')" "$(contar 'Informativo')"
    if [[ -s $NOLEIDO_FILE ]]; then
        printf '  %sNo se pudo leer:%s %s\n' "$K_AMAR" "$K_FIN" "$(sort -u "$NOLEIDO_FILE" | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
        (( ES_ROOT )) || printf '  Corré con sudo para una auditoría completa.\n'
    fi
    printf '  Informe: %s\n  Planilla: %s\n  Registro: %s\n' "$RUN_DIR/informe.html" "$RUN_DIR/informe.csv" "$LOG"
    registrar "Puntaje $p% ($c de $n)"
}

preparar_corrida() {
    local modo=$1 ts n=1
    if [[ -n $SALIDA_BASE ]]; then BASE_DIR=$SALIDA_BASE
    elif (( ES_ROOT )); then BASE_DIR=/var/backups/allsafe-gjallarhorn/hardening
    else BASE_DIR="${HOME:-/tmp}/.local/share/allsafe-gjallarhorn/hardening"; fi
    if ! mkdir -p -- "$BASE_DIR"; then error "No se pudo crear $BASE_DIR"; return 1; fi
    BASE_DIR=$(ruta_real "$BASE_DIR")
    ts=$(date +%Y-%m-%d_%H%M%S)
    RUN_DIR="$BASE_DIR/$ts"
    while ! mkdir -- "$RUN_DIR" 2>/dev/null; do
        RUN_DIR="$BASE_DIR/${ts}_$n"; n=$((n + 1))
        (( n > 50 )) && { error "No se pudo crear la carpeta de la corrida en $BASE_DIR"; return 1; }
    done
    chmod 700 "$RUN_DIR"
    TRABAJO="$RUN_DIR/.trabajo"; mkdir -p -- "$TRABAJO"
    LOG="$RUN_DIR/registro.log"; : >"$LOG"
    RES_FILE="$TRABAJO/resultado"; MOTIVO_FILE="$TRABAJO/motivos"; NOLEIDO_FILE="$TRABAJO/no-leido"
    : >"$NOLEIDO_FILE"; : >"$TRABAJO/respaldados"
    TX_DIR="$TRABAJO/tx"
    MANIFIESTO=""
    RES_ESTADO=(); RES_DETALLE=(); RES_ACCION=(); FALLAS=0; SSH_CAMBIO=0
    if [[ $modo == aplicar ]]; then
        mkdir -p -- "$RUN_DIR/respaldo"
        MANIFIESTO="$RUN_DIR/manifiesto"
        {
            printf '# %s · manifiesto de hardening v1\n' "$MARCA"
            printf '# equipo=%s distro=%s version=%s fecha=%s\n' "$EQUIPO" "$DISTRO_NOMBRE" "$VERSION" "$ts"
            printf '# tipo\truta\texistia\tmodo\tuid\tgid\tcopia   |   permisos\truta\tmodo\tuid\tgid   |   sysctl\tclave\tvalor_anterior\n'
        } >"$MANIFIESTO"
    fi
    registrar "$PRODUCTO $VERSION · modo $modo · equipo $EQUIPO · $DISTRO_NOMBRE ($FAMILIA) · kernel $KVER · usuario $(id -un 2>/dev/null) · root=$ES_ROOT"
    registrar "Controles: $(unir ',' "${SELECCION[@]}")"
    return 0
}

bloquear() {
    hay flock || return 0
    exec 9>"$BASE_DIR/.bloqueo" || return 0
    if ! flock -n 9; then error "Ya hay otra corrida de aplicar o restaurar en curso"; return 1; fi
    return 0
}

hay_terminal() { [[ -t 0 && -r /dev/tty ]]; }

confirmar() {
    local r
    (( SI )) && return 0
    hay_terminal || return 1
    read -r -p "$1 (s/n): " r </dev/tty || return 1
    [[ $r == [sS]* ]]
}

requiere_root() {
    if (( ! ES_ROOT )); then
        error "Este modo cambia el sistema y necesita root. Corré con sudo."
        return 1
    fi
}

al_interrumpir() {
    trap - INT TERM HUP
    if (( TX_ACTIVA )); then
        aviso "Interrumpido: vuelvo atrás el control en curso."
        tx_revertir
    fi
    [[ -n $MANIFIESTO && -s $MANIFIESTO ]] && aviso "Para deshacer lo ya aplicado: $SCRIPT_NOMBRE restaurar $RUN_DIR"
    exit 130
}

leer_motivos() { [[ -s $MOTIVO_FILE ]] && paste -sd '|' "$MOTIVO_FILE" | sed 's/|/; /g'; return 0; }

simular_control() {
    local id=$1 rc
    : >"$MOTIVO_FILE"
    ( SIMULAR=1; "${CT_APLICAR[$id]}" ) 2>>"$LOG"
    rc=$?
    return $rc
}

aplicar_control() {
    local id=$1 rc motivos
    if ! tx_iniciar; then RES_ACCION[$id]="Falló: no se pudo preparar el respaldo"; FALLAS=$((FALLAS + 1)); return; fi
    : >"$MOTIVO_FILE"
    TX_ACTIVA=1
    registrar "Aplicando $id"
    ( SIMULAR=0; "${CT_APLICAR[$id]}" ) 2>>"$LOG"
    rc=$?
    motivos=$(leer_motivos)
    case $rc in
        0|3)
            evaluar "$id"
            if [[ ${RES_ESTADO[$id]} == "Cumple" ]] || (( rc == 3 )); then
                if (( rc == 3 )); then RES_ACCION[$id]="Aplicado en parte: $motivos"
                else RES_ACCION[$id]="Aplicado: $motivos"; fi
                [[ ${CT_CATEGORIA[$id]} == SSH ]] && SSH_CAMBIO=1
            else
                tx_revertir; evaluar "$id"
                RES_ACCION[$id]="Se aplicó pero no quedó como se esperaba; se volvió atrás. $motivos"
                FALLAS=$((FALLAS + 1))
            fi ;;
        2)
            tx_revertir
            RES_ACCION[$id]="Omitido: $motivos" ;;
        *)
            tx_revertir; evaluar "$id"
            RES_ACCION[$id]="Falló y se volvió atrás: $motivos"
            FALLAS=$((FALLAS + 1)) ;;
    esac
    TX_ACTIVA=0
    registrar "$id: ${RES_ACCION[$id]}"
    mostrar_resultado "$id"
}

ejecutar_auditoria() {
    preparar_corrida auditar || return 1
    auditar_seleccion
    cerrar_informes auditar
}

ejecutar_simulacion() {
    local id rc m
    preparar_corrida simular || return 1
    (( ES_ROOT )) || aviso "Sin root la simulación no puede validar SSH ni leer las claves de otros usuarios."
    auditar_seleccion
    seccion "Simulación: qué haría aplicar (no se cambia nada)"
    for id in "${SELECCION[@]}"; do
        [[ ${RES_ESTADO[$id]} == "No cumple" && -n ${CT_APLICAR[$id]} ]] || continue
        printf '  %s%s%s %s %s(riesgo %s%s)%s\n' "$K_NEG" "$id" "$K_FIN" "${CT_TITULO[$id]}" "$K_GRIS" "${CT_RIESGO[$id]}" \
            "$([[ ${CT_RIESGO[$id]} != bajo ]] && echo ', solo uno por uno')" "$K_FIN"
        simular_control "$id"; rc=$?
        m=$(leer_motivos)
        case $rc in
            0|3) RES_ACCION[$id]="Simulación: aplicar haría: $m" ;;
            2)   RES_ACCION[$id]="Simulación: se omitiría: $m"; printf '    %sse omitiría:%s %s\n' "$K_AMAR" "$K_FIN" "$m" ;;
            *)   RES_ACCION[$id]="Simulación: fallaría: $m"; printf '    %sfallaría:%s %s\n' "$K_ROJO" "$K_FIN" "$m" ;;
        esac
        [[ ${CT_RIESGO[$id]} != bajo ]] && RES_ACCION[$id]+=" (riesgo ${CT_RIESGO[$id]}: solo uno por uno)"
    done
    cerrar_informes simular
}

ejecutar_aplicacion() {
    local id cand=() fuera=() rc m
    requiere_root || return 2
    if (( ! SI )) && ! hay_terminal; then
        error "No hay terminal para confirmar. Para correr sin preguntas usá --si."
        return 1
    fi
    preparar_corrida aplicar || return 1
    bloquear || return 1
    trap al_interrumpir INT TERM HUP
    auditar_seleccion

    for id in "${SELECCION[@]}"; do
        [[ ${RES_ESTADO[$id]} == "No cumple" && -n ${CT_APLICAR[$id]} ]] || continue
        if [[ ${CT_RIESGO[$id]} != bajo ]] && (( ! UNO_POR_UNO && ! SEL_EXPLICITA )); then
            fuera+=("$id")
            RES_ACCION[$id]="No se aplicó: riesgo ${CT_RIESGO[$id]}, va solo uno por uno (menú opción 4 o --controles $id)"
            continue
        fi
        cand+=("$id")
    done

    if (( ${#fuera[@]} > 0 )); then
        seccion "Quedan afuera por riesgo (solo uno por uno)"
        for id in "${fuera[@]}"; do printf '  %s %s (riesgo %s): %s\n' "$id" "${CT_TITULO[$id]}" "${CT_RIESGO[$id]}" "${CT_RIESGO_DET[$id]}"; done
    fi
    if (( ${#cand[@]} == 0 )); then
        info ""
        info "No hay controles para aplicar en esta selección."
        cerrar_informes aplicar
        trap - INT TERM HUP
        return 0
    fi

    if (( UNO_POR_UNO )); then
        seccion "Aplicar uno por uno"
        for id in "${cand[@]}"; do
            printf '\n  %s%s %s%s\n' "$K_AZUL" "$id" "${CT_TITULO[$id]}" "$K_FIN"
            printf '  Por qué: %s\n  Hoy: %s\n  Riesgo %s: %s\n  Revertible: %s\n' "${CT_PORQUE[$id]}" "${RES_DETALLE[$id]}" \
                "${CT_RIESGO[$id]}" "${CT_RIESGO_DET[$id]}" "${CT_REVERTIBLE[$id]}"
            simular_control "$id"; rc=$?
            if (( rc == 2 )); then
                m=$(leer_motivos); RES_ACCION[$id]="Omitido: $m"
                printf '    %sse omite:%s %s\n' "$K_AMAR" "$K_FIN" "$m"
                continue
            fi
            if confirmar "  Aplicar $id"; then aplicar_control "$id"
            else RES_ACCION[$id]="No se aplicó: lo rechazó el operador"; registrar "$id rechazado por el operador"; fi
        done
    else
        seccion "Se van a aplicar ${#cand[@]} controles"
        for id in "${cand[@]}"; do printf '  %s %s (riesgo %s)\n' "$id" "${CT_TITULO[$id]}" "${CT_RIESGO[$id]}"; done
        printf '  Cada archivo se respalda antes en %s\n' "$RUN_DIR"
        if ! confirmar "Continuar"; then
            info "Cancelado. No se cambió nada."
            for id in "${cand[@]}"; do RES_ACCION[$id]="No se aplicó: cancelado"; done
            cerrar_informes aplicar
            trap - INT TERM HUP
            return 0
        fi
        seccion "Aplicando"
        for id in "${cand[@]}"; do
            if [[ ${CT_RIESGO[$id]} != bajo ]] && (( ! SI )); then
                printf '  %s es de riesgo %s: %s\n' "$id" "${CT_RIESGO[$id]}" "${CT_RIESGO_DET[$id]}"
                if ! confirmar "  Aplicar $id igual"; then RES_ACCION[$id]="No se aplicó: lo rechazó el operador"; continue; fi
            fi
            aplicar_control "$id"
        done
    fi

    if (( SSH_CAMBIO )); then
        seccion "SSH"
        if ssh_validar; then ssh_recargar
        else error "sshd -t falla con la configuración final: NO se recarga. Revisá registro.log o restaurá con: $SCRIPT_NOMBRE restaurar $RUN_DIR"
            FALLAS=$((FALLAS + 1)); fi
    fi
    trap - INT TERM HUP
    cerrar_informes aplicar
    printf '  %sPara volver atrás todo lo de esta corrida:%s sudo %s restaurar %s\n' "$K_AZUL" "$K_FIN" "$SCRIPT_NOMBRE" "$RUN_DIR"
    printf '  No se reinició nada. Algunos cambios (límites de sesión, login.defs) rigen en las sesiones o cuentas nuevas.\n'
    (( FALLAS == 0 )) || return 4
    return 0
}

# ---------------------------------------------------------------------------
# Restaurar
# ---------------------------------------------------------------------------
ejecutar_restauracion() {
    local carpeta=$1 man ts pre tipo ruta a b c d e n_arch=0 n_perm=0 n_sys=0 ssh_toco=0 errores=0
    requiere_root || return 2
    carpeta=$(ruta_real "$carpeta")
    man="$carpeta/manifiesto"
    if [[ ! -f $man ]]; then error "No hay manifiesto en $carpeta"; return 1; fi
    # El manifiesto lo lee root para escribir en /etc: tiene que ser de root y no escribible por otros.
    local s
    for s in "$carpeta" "$man"; do
        if [[ $(stat -c '%u' -- "$s") != 0 ]] || (( (8#$(stat -c '%a' -- "$s") & 8#022) != 0 )); then
            error "$s no es de root o lo pueden modificar otros: no se usa para restaurar"
            return 1
        fi
    done
    while IFS=$'\t' read -r tipo ruta _; do
        case $tipo in archivo) n_arch=$((n_arch + 1)) ;; permisos) n_perm=$((n_perm + 1)) ;; sysctl) n_sys=$((n_sys + 1)) ;; esac
    done <"$man"
    ts=$(date +%Y-%m-%d_%H%M%S)
    LOG="$carpeta/restauracion_$ts.log"; : >"$LOG"
    TRABAJO="$carpeta/.trabajo"; mkdir -p -- "$TRABAJO"
    BASE_DIR=${carpeta%/*}
    bloquear || return 1
    seccion "Restaurar desde $carpeta"
    printf '  %s archivos, %s cambios de permisos y %s valores de sysctl.\n' "$n_arch" "$n_perm" "$n_sys"
    printf '  Antes de pisar nada, el estado actual se copia en %s\n' "$carpeta/pre-restauracion_$ts"
    if (( n_arch + n_perm + n_sys == 0 )); then info "El manifiesto no tiene cambios. Nada que hacer."; return 0; fi
    if ! confirmar "Restaurar"; then info "Cancelado. No se cambió nada."; return 0; fi
    pre="$carpeta/pre-restauracion_$ts"
    mkdir -p -- "$pre"
    registrar "Restauración desde $man"
    while IFS=$'\t' read -r tipo ruta a b c d e; do
        [[ -z ${tipo:-} || $tipo == \#* ]] && continue
        case $tipo in
            archivo)
                if [[ $ruta != /etc/* || $ruta == *..* ]]; then error "Ruta fuera de /etc en el manifiesto, se saltea: $ruta"; errores=$((errores + 1)); continue; fi
                if [[ -e $ruta ]]; then mkdir -p -- "$pre${ruta%/*}" && cp -a -- "$ruta" "$pre$ruta"; fi
                if [[ $a == si ]]; then
                    if [[ $e != respaldo/* || $e == *..* || ! -f $carpeta/$e || -L $carpeta/$e ]] || \
                        ! [[ $b =~ ^[0-7]+$ && $c =~ ^[0-9]+$ && $d =~ ^[0-9]+$ ]]; then error "Falta o es inválida la copia de $ruta"; errores=$((errores + 1)); continue; fi
                    if cp -a -- "$carpeta/$e" "$ruta" && chmod "$b" "$ruta" && chown "$c:$d" "$ruta"; then
                        hay restorecon && restorecon "$ruta" >/dev/null 2>&1
                        info "  Restaurado $ruta"
                    else error "No se pudo restaurar $ruta"; errores=$((errores + 1)); fi
                else
                    if [[ -f $ruta ]]; then rm -f -- "$ruta" && info "  Quitado $ruta (no existía antes)"
                    elif [[ -e $ruta ]]; then error "$ruta no existía antes pero ahora no es un archivo común: no se toca"; errores=$((errores + 1)); fi
                fi
                [[ $ruta == /etc/ssh/* ]] && ssh_toco=1 ;;
            permisos)
                if [[ $ruta != /etc/* || $ruta == *..* || ! -e $ruta ]]; then error "Permisos: ruta inválida o inexistente, se saltea: $ruta"; errores=$((errores + 1)); continue; fi
                if [[ $a =~ ^[0-7]+$ && $b =~ ^[0-9]+$ && $c =~ ^[0-9]+$ ]] && chmod "$a" "$ruta" && chown "$b:$c" "$ruta"; then
                    info "  Permisos de $ruta vueltos a $a $b:$c"
                else error "No se pudieron volver los permisos de $ruta"; errores=$((errores + 1)); fi ;;
            sysctl)
                if [[ ! $ruta =~ ^[a-z0-9_.-]+$ || -z ${a:-} ]]; then error "Clave de sysctl inválida: $ruta"; errores=$((errores + 1)); continue; fi
                if sysctl_escribir "$ruta" "$a"; then info "  $ruta = $a"
                else error "No se pudo volver $ruta a $a"; errores=$((errores + 1)); fi ;;
        esac
    done < <(tac "$man")
    if (( ssh_toco )); then
        ssh_detectar
        if [[ -n $SSHD_BIN ]]; then
            if ssh_validar; then ssh_recargar
            else error "sshd -t falla con la configuración restaurada: NO se recarga. Revisá $LOG"; errores=$((errores + 1)); fi
        fi
    fi
    seccion "Restauración terminada"
    printf '  Errores: %s. Registro: %s\n' "$errores" "$LOG"
    (( errores == 0 )) || return 4
}

listar_corridas() {
    local base d i=0
    local -a lista=()
    for base in /var/backups/allsafe-gjallarhorn/hardening ${SALIDA_BASE:+"$SALIDA_BASE"}; do
        [[ -d $base ]] || continue
        for d in "$base"/*/; do [[ -f $d/manifiesto ]] && lista+=("${d%/}"); done
    done
    if (( ${#lista[@]} == 0 )); then printf '  No se encontraron corridas con manifiesto.\n'; CORRIDA_ELEGIDA=""; return; fi
    mapfile -t lista < <(printf '%s\n' "${lista[@]}" | sort -r | head -n 15)
    for d in "${lista[@]}"; do i=$((i + 1)); printf '  %2d) %s\n' "$i" "$d"; done
    local r
    read -r -p "Número de corrida o ruta completa: " r </dev/tty || r=""
    if [[ $r =~ ^[0-9]+$ ]] && (( r >= 1 && r <= ${#lista[@]} )); then CORRIDA_ELEGIDA=${lista[$((r - 1))]}
    else CORRIDA_ELEGIDA=$r; fi
}

# ---------------------------------------------------------------------------
# Menú y argumentos
# ---------------------------------------------------------------------------
menu() {
    local op
    while true; do
        pantalla_inicio
        cat <<EOF

  1) Auditar (no cambia nada)
  2) Simular (muestra qué haría, no cambia nada)
  3) Aplicar los de riesgo bajo
  4) Aplicar uno por uno, con confirmación
  5) Restaurar una corrida anterior
  6) Salir

EOF
        read -r -p "Opción: " op </dev/tty || return 0
        case $op in
            1) ejecutar_auditoria ;;
            2) ejecutar_simulacion ;;
            3) UNO_POR_UNO=0; ejecutar_aplicacion ;;
            4) UNO_POR_UNO=1; ejecutar_aplicacion; UNO_POR_UNO=0 ;;
            5) if requiere_root; then
                   CORRIDA_ELEGIDA=""; listar_corridas
                   [[ -n $CORRIDA_ELEGIDA ]] && ejecutar_restauracion "$CORRIDA_ELEGIDA"
               fi ;;
            6|q|Q|"") return 0 ;;
            *) printf 'Opción inválida.\n' ;;
        esac
        read -r -p $'\nEnter para volver al menú...' _ </dev/tty || return 0
    done
}

error_uso() { error "$1"; printf 'Probá: %s --ayuda\n' "$SCRIPT_NOMBRE" >&2; exit 1; }

armar_seleccion() {
    local -a pedidos
    local p ok
    SELECCION=()
    if [[ -z $SEL_TEXTO ]]; then SELECCION=("${CONTROLES[@]}"); return 0; fi
    SEL_EXPLICITA=1
    IFS=, read -r -a pedidos <<<"${SEL_TEXTO// /}"
    for p in "${pedidos[@]+"${pedidos[@]}"}"; do
        [[ -n $p ]] || continue
        p=${p^^}
        [[ $p =~ ^LH-?([0-9]{1,2})$ ]] && p=$(printf 'LH-%02d' "$((10#${BASH_REMATCH[1]}))")
        ok=0
        [[ -n ${CT_TITULO[$p]:-} ]] && ok=1
        (( ok )) || error_uso "No existe el control $p"
        [[ " ${SELECCION[*]+${SELECCION[*]}} " == *" $p "* ]] || SELECCION+=("$p")
    done
    (( ${#SELECCION[@]} > 0 )) || error_uso "--controles quedó vacío"
}

principal() {
    while (( $# > 0 )); do
        case $1 in
            auditar|simular|aplicar)
                [[ -z $MODO ]] || error_uso "Elegí un solo modo"
                MODO=$1 ;;
            restaurar)
                [[ -z $MODO ]] || error_uso "Elegí un solo modo"
                MODO=restaurar
                (( $# >= 2 )) || error_uso "restaurar necesita la carpeta de la corrida"
                CARPETA_REST=$2; shift ;;
            --controles)
                (( $# >= 2 )) || error_uso "--controles necesita una lista, por ejemplo LH-01,LH-05"
                SEL_TEXTO=$2; shift ;;
            --controles=*) SEL_TEXTO=${1#*=} ;;
            --salida)
                (( $# >= 2 )) || error_uso "--salida necesita una carpeta"
                SALIDA_BASE=$2; shift ;;
            --salida=*) SALIDA_BASE=${1#*=} ;;
            --si|-y) SI=1 ;;
            -h|--ayuda|--help) detectar_distro; uso; exit 0 ;;
            -V|--version) printf '%s\n%s\nVersión %s\n' "$PRODUCTO" "$SUBTITULO" "$VERSION"; exit 0 ;;
            *) error_uso "Argumento desconocido: $1" ;;
        esac
        shift
    done

    detectar_distro
    ssh_detectar
    registrar_controles
    armar_seleccion

    if [[ -z $MODO ]]; then
        if [[ -t 0 && -t 1 ]]; then menu; exit 0; fi
        MODO=auditar
    fi

    pantalla_inicio
    case $MODO in
        auditar)   ejecutar_auditoria ;;
        simular)   ejecutar_simulacion ;;
        aplicar)   ejecutar_aplicacion ;;
        restaurar) ejecutar_restauracion "$CARPETA_REST" ;;
    esac
}

principal "$@"
