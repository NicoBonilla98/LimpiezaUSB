#!/usr/bin/env bash

# usb-intake-station
# Herramienta de terminal para analizar, respaldar, clasificar y formatear
# memorias USB o discos externos en MX Linux.

set -o nounset
set -o pipefail

BASE_DIR="${HOME}/USB_ARCHIVO"
REPORTES_DIR="${BASE_DIR}/00_REPORTES"
CLASIFICADO_DIR="${BASE_DIR}/01_CLASIFICADO"
ORIGINALES_DIR="${BASE_DIR}/08_USB_ORIGINALES"
LOGS_DIR="${BASE_DIR}/99_LOGS"

USB_RESPALDADA_EN_ESTA_EJECUCION=false
USB_COPIA_ACTUAL=""
RESPALDO_SELECCIONADO=""

DISPOSITIVO=""
DEV_BASENAME=""
MONTAJE=""
ETIQUETA=""
FSTYPE=""
TAMANO_TOTAL=""
ESPACIO_USADO=""

CLASES=("IMAGENES" "VIDEOS" "DOCUMENTOS" "AUDIO" "COMPRIMIDOS" "PROGRAMAS" "OTROS")

mostrar_error() {
    printf '\nERROR: %s\n' "$*" >&2
}

mostrar_aviso() {
    printf '\n%s\n' "$*"
}

pausar() {
    printf '\nPresione Enter para continuar... '
    read -r _
}

comando_existe() {
    command -v "$1" >/dev/null 2>&1
}

verificar_dependencias_basicas() {
    local faltantes=()
    local cmd

    for cmd in lsblk findmnt blkid rsync find du awk sed sort head umount; do
        if ! comando_existe "$cmd"; then
            faltantes+=("$cmd")
        fi
    done

    if ((${#faltantes[@]} > 0)); then
        mostrar_error "Faltan herramientas necesarias: ${faltantes[*]}"
        mostrar_error "Instale los paquetes necesarios antes de continuar."
        exit 1
    fi
}

crear_estructura_base() {
    local clase

    mkdir -p "$REPORTES_DIR" "$ORIGINALES_DIR" "$LOGS_DIR"
    for clase in "${CLASES[@]}"; do
        mkdir -p "${CLASIFICADO_DIR}/${clase}"
    done
}

limpiar_nombre() {
    local valor="${1:-SIN_ETIQUETA}"
    valor="$(printf '%s' "$valor" | sed 's/[^A-Za-z0-9._-]/_/g; s/__*/_/g; s/^_//; s/_$//')"
    if [[ -z "$valor" ]]; then
        valor="SIN_ETIQUETA"
    fi
    printf '%s' "$valor"
}

normalizar_dispositivo() {
    local entrada="$1"
    entrada="$(printf '%s' "$entrada" | awk '{$1=$1; print}')"

    if [[ "$entrada" != /dev/* ]]; then
        entrada="/dev/${entrada}"
    fi

    printf '%s' "$entrada"
}

mostrar_unidades() {
    clear 2>/dev/null || true
    printf 'usb-intake-station\n'
    printf '==================\n\n'
    printf 'Unidades y particiones detectadas:\n\n'
    lsblk -o NAME,TYPE,SIZE,FSTYPE,LABEL,MOUNTPOINTS,MODEL,TRAN
    printf '\nPuntos de montaje detectados por findmnt:\n\n'
    findmnt -rn -o SOURCE,TARGET,FSTYPE,SIZE,USED,AVAIL | sort
    printf '\n'
}

seleccionar_usb() {
    local entrada

    mostrar_unidades
    printf 'Escriba la particion USB a procesar, por ejemplo /dev/sdb1 o sdb1: '
    read -r entrada

    if [[ -z "${entrada// }" ]]; then
        mostrar_error "No se selecciono ningun dispositivo."
        exit 1
    fi

    DISPOSITIVO="$(normalizar_dispositivo "$entrada")"
    DEV_BASENAME="$(basename "$DISPOSITIVO")"

    if [[ ! -b "$DISPOSITIVO" ]]; then
        mostrar_error "El dispositivo '$DISPOSITIVO' no existe o no es una particion valida."
        exit 1
    fi

    cargar_datos_dispositivo
    verificar_montado
}

cargar_datos_dispositivo() {
    MONTAJE="$(findmnt -rn -S "$DISPOSITIVO" -o TARGET | head -n 1 || true)"
    ETIQUETA="$(blkid -s LABEL -o value "$DISPOSITIVO" 2>/dev/null || true)"
    FSTYPE="$(blkid -s TYPE -o value "$DISPOSITIVO" 2>/dev/null || true)"
    TAMANO_TOTAL="$(lsblk -dn -o SIZE "$DISPOSITIVO" 2>/dev/null | awk '{$1=$1; print}' || true)"

    if [[ -n "$MONTAJE" ]]; then
        ESPACIO_USADO="$(df -h --output=used "$MONTAJE" 2>/dev/null | awk 'NR==2 {print $1}' || true)"
    else
        ESPACIO_USADO="NO_MONTADA"
    fi

    [[ -n "$ETIQUETA" ]] || ETIQUETA="SIN_ETIQUETA"
    [[ -n "$FSTYPE" ]] || FSTYPE="DESCONOCIDO"
    [[ -n "$TAMANO_TOTAL" ]] || TAMANO_TOTAL="DESCONOCIDO"
    [[ -n "$ESPACIO_USADO" ]] || ESPACIO_USADO="DESCONOCIDO"
}

verificar_montado() {
    if [[ -z "$MONTAJE" || ! -d "$MONTAJE" ]]; then
        mostrar_error "La particion '$DISPOSITIVO' no esta montada."
        mostrar_error "Monte la USB desde el sistema o con mount y vuelva a ejecutar el script."
        exit 1
    fi
}

es_dispositivo_critico() {
    local dev="$1"
    local montaje
    local tran
    local root_source
    local home_source

    root_source="$(findmnt -rn -o SOURCE / 2>/dev/null | head -n 1 || true)"
    home_source="$(findmnt -rn -o SOURCE /home 2>/dev/null | head -n 1 || true)"

    if [[ "$dev" == "$root_source" || "$dev" == "$home_source" ]]; then
        return 0
    fi

    while IFS= read -r montaje; do
        case "$montaje" in
            /|/home|/boot|/boot/*|/usr|/var|/etc|/opt|/srv)
                return 0
                ;;
        esac
    done < <(findmnt -rn -S "$dev" -o TARGET 2>/dev/null || true)

    # En muchas instalaciones el disco interno principal es sda. Se rechaza
    # por seguridad, incluso si parece extraible.
    case "$(basename "$dev")" in
        sda|sda[0-9]*|nvme0n1|nvme0n1p[0-9]*|mmcblk0|mmcblk0p[0-9]*)
            return 0
            ;;
    esac

    tran="$(lsblk -dn -o TRAN "$dev" 2>/dev/null | awk '{$1=$1; print}' || true)"
    if [[ -n "$tran" && "$tran" != "usb" ]]; then
        return 0
    fi

    return 1
}

obtener_directorio_unico_usb() {
    local fecha etiqueta_limpia base destino contador
    fecha="$(date '+%Y-%m-%d_%H%M')"
    etiqueta_limpia="$(limpiar_nombre "$ETIQUETA")"
    base="${ORIGINALES_DIR}/USB_${fecha}_${etiqueta_limpia}_${DEV_BASENAME}"
    destino="$base"
    contador=1

    while [[ -e "$destino" ]]; do
        destino="${base}_${contador}"
        contador=$((contador + 1))
    done

    printf '%s' "$destino"
}

contar_archivos() {
    local origen="$1"
    find "$origen" -type f -printf '.' 2>/dev/null | wc -c | awk '{$1=$1; print}'
}

contar_carpetas() {
    local origen="$1"
    find "$origen" -type d -printf '.' 2>/dev/null | wc -c | awk '{$1=$1; print}'
}

tamano_copia() {
    local origen="$1"
    du -sh "$origen" 2>/dev/null | awk '{print $1}'
}

imprimir_conteo_extensiones() {
    local origen="$1"

    find "$origen" -type f -printf '%f\n' 2>/dev/null \
        | awk '
            BEGIN { FS="." }
            NF > 1 {
                ext=tolower($NF)
                if (ext != "") conteo[ext]++
            }
            NF <= 1 { conteo["SIN_EXTENSION"]++ }
            END {
                for (ext in conteo) print conteo[ext], ext
            }
        ' \
        | sort -rn \
        | awk '{printf "%8d  %s\n", $1, $2}'
}

imprimir_archivos_grandes() {
    local origen="$1"

    find "$origen" -type f -printf '%s\t%p\n' 2>/dev/null \
        | sort -rn \
        | head -n 20 \
        | awk -F '\t' '{printf "%12d bytes  %s\n", $1, $2}'
}

generar_reporte() {
    local origen="$1"
    local modo="$2"
    local fecha_archivo fecha_legible reporte total_archivos total_carpetas tamano
    local etiqueta_limpia

    fecha_archivo="$(date '+%Y-%m-%d_%H%M%S')"
    fecha_legible="$(date '+%Y-%m-%d %H:%M:%S')"
    etiqueta_limpia="$(limpiar_nombre "$ETIQUETA")"
    reporte="${REPORTES_DIR}/REPORTE_${fecha_archivo}_${etiqueta_limpia}_${DEV_BASENAME}_${modo}.txt"

    total_archivos="$(contar_archivos "$origen")"
    total_carpetas="$(contar_carpetas "$origen")"
    tamano="$(tamano_copia "$origen")"

    {
        printf 'REPORTE USB - usb-intake-station\n'
        printf '=================================\n\n'
        printf 'Fecha y hora del reporte: %s\n' "$fecha_legible"
        printf 'Modo: %s\n' "$modo"
        printf 'Dispositivo seleccionado: %s\n' "$DISPOSITIVO"
        printf 'Nombre del dispositivo: %s\n' "$DEV_BASENAME"
        printf 'Punto de montaje: %s\n' "$MONTAJE"
        printf 'Etiqueta: %s\n' "$ETIQUETA"
        printf 'Sistema de archivos: %s\n' "$FSTYPE"
        printf 'Tamano total de la USB: %s\n' "$TAMANO_TOTAL"
        printf 'Espacio usado en la USB: %s\n' "$ESPACIO_USADO"
        printf 'Origen analizado: %s\n' "$origen"
        printf 'Cantidad total de archivos: %s\n' "$total_archivos"
        printf 'Cantidad total de carpetas: %s\n' "$total_carpetas"
        printf 'Tamano total analizado/copiado: %s\n\n' "$tamano"

        printf 'CONTEO DE ARCHIVOS POR EXTENSION\n'
        printf '--------------------------------\n'
        imprimir_conteo_extensiones "$origen"

        printf '\n20 ARCHIVOS MAS GRANDES\n'
        printf '-----------------------\n'
        imprimir_archivos_grandes "$origen"
    } > "$reporte"

    printf '\nReporte generado:\n%s\n' "$reporte"
}

copiar_usb_completa() {
    local destino log_file
    destino="$(obtener_directorio_unico_usb)"
    log_file="${LOGS_DIR}/rsync_$(date '+%Y-%m-%d_%H%M%S')_${DEV_BASENAME}.log"

    mkdir -p "$destino"

    printf '\nCopiando contenido completo de:\n%s\nhacia:\n%s\n\n' "$MONTAJE" "$destino"
    if ! rsync -aHAX --info=progress2 --log-file="$log_file" "${MONTAJE}/" "${destino}/"; then
        mostrar_error "La copia con rsync fallo. Revise el log: $log_file"
        return 1
    fi

    USB_RESPALDADA_EN_ESTA_EJECUCION=true
    USB_COPIA_ACTUAL="$destino"

    printf '\nCopia completada correctamente.\n'
    printf 'Log de rsync: %s\n' "$log_file"
    return 0
}

clasificar_archivo() {
    local archivo="$1"
    local ext clase destino nombre base sufijo

    nombre="$(basename "$archivo")"
    ext="${nombre##*.}"
    if [[ "$nombre" == "$ext" ]]; then
        ext=""
    else
        ext="$(printf '%s' "$ext" | tr '[:upper:]' '[:lower:]')"
    fi

    case "$ext" in
        jpg|jpeg|png|gif|webp|heic|bmp|tiff) clase="IMAGENES" ;;
        mp4|mov|avi|mkv|webm|3gp|m4v) clase="VIDEOS" ;;
        pdf|doc|docx|xls|xlsx|ppt|pptx|txt|odt|ods|odp|csv) clase="DOCUMENTOS" ;;
        mp3|wav|flac|m4a|ogg|aac) clase="AUDIO" ;;
        zip|rar|7z|tar|gz|bz2|xz) clase="COMPRIMIDOS" ;;
        exe|msi|apk|deb|iso|appimage) clase="PROGRAMAS" ;;
        *) clase="OTROS" ;;
    esac

    destino="${CLASIFICADO_DIR}/${clase}/${nombre}"
    if [[ -e "$destino" ]]; then
        base="${nombre%.*}"
        if [[ "$base" == "$nombre" ]]; then
            base="$nombre"
            ext=""
        fi
        sufijo="$(date '+%Y%m%d%H%M%S')_$RANDOM"
        if [[ -n "$ext" ]]; then
            destino="${CLASIFICADO_DIR}/${clase}/${base}_${sufijo}.${ext}"
        else
            destino="${CLASIFICADO_DIR}/${clase}/${base}_${sufijo}"
        fi
    fi

    cp -p "$archivo" "$destino"
}

clasificar_respaldo() {
    local origen="$1"
    local total=0

    if [[ ! -d "$origen" ]]; then
        mostrar_error "La carpeta '$origen' no existe."
        return 1
    fi

    printf '\nClasificando una copia de los archivos desde:\n%s\n\n' "$origen"
    while IFS= read -r -d '' archivo; do
        if clasificar_archivo "$archivo"; then
            total=$((total + 1))
        fi
    done < <(find "$origen" -type f -print0 2>/dev/null)

    printf 'Clasificacion completada. Archivos copiados a 01_CLASIFICADO: %s\n' "$total"
}

seleccionar_respaldo_existente() {
    local opciones=()
    local item seleccion indice
    RESPALDO_SELECCIONADO=""

    if [[ ! -d "$ORIGINALES_DIR" ]]; then
        mostrar_error "No existe la carpeta de respaldos: $ORIGINALES_DIR"
        return 1
    fi

    while IFS= read -r -d '' item; do
        opciones+=("$item")
    done < <(find "$ORIGINALES_DIR" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)

    if ((${#opciones[@]} == 0)); then
        mostrar_error "No hay respaldos existentes en $ORIGINALES_DIR"
        return 1
    fi

    printf '\nRespaldos disponibles:\n'
    for indice in "${!opciones[@]}"; do
        printf '%2d) %s\n' "$((indice + 1))" "$(basename "${opciones[$indice]}")"
    done

    printf '\nSeleccione un respaldo por numero: '
    read -r seleccion

    if ! [[ "$seleccion" =~ ^[0-9]+$ ]] || ((seleccion < 1 || seleccion > ${#opciones[@]})); then
        mostrar_error "Seleccion invalida."
        return 1
    fi

    RESPALDO_SELECCIONADO="${opciones[$((seleccion - 1))]}"
    return 0
}

mostrar_resumen_formateo() {
    cargar_datos_dispositivo
    printf '\nATENCION: se va a FORMATEAR esta particion.\n'
    printf 'Dispositivo:       %s\n' "$DISPOSITIVO"
    printf 'Nombre:            %s\n' "$DEV_BASENAME"
    printf 'Tamano:            %s\n' "$TAMANO_TOTAL"
    printf 'Etiqueta:          %s\n' "$ETIQUETA"
    printf 'Sistema archivos:  %s\n' "$FSTYPE"
    printf 'Punto de montaje:  %s\n' "${MONTAJE:-NO_MONTADA}"
}

formatear_usb() {
    local confirmacion1 confirmacion2 sin_respaldo umount_target

    if es_dispositivo_critico "$DISPOSITIVO"; then
        mostrar_error "Por seguridad se rechaza formatear '$DISPOSITIVO'. Parece ser un disco del sistema o interno critico."
        return 1
    fi

    if [[ "$USB_RESPALDADA_EN_ESTA_EJECUCION" != true ]]; then
        printf '\nADVERTENCIA FUERTE\n'
        printf 'No se hizo una copia de esta USB durante esta ejecucion.\n'
        printf 'Formatear puede destruir informacion de forma permanente.\n'
        printf 'Para continuar sin respaldo escriba exactamente: BORRAR SIN RESPALDO\n> '
        read -r sin_respaldo
        if [[ "$sin_respaldo" != "BORRAR SIN RESPALDO" ]]; then
            printf 'Formateo cancelado.\n'
            return 0
        fi
    fi

    if ! comando_existe mkfs.exfat; then
        mostrar_error "mkfs.exfat no esta instalado."
        printf 'Instalelo con:\n\n  sudo apt install exfatprogs\n\n'
        return 1
    fi

    mostrar_resumen_formateo
    printf '\nPrimera confirmacion: escriba exactamente FORMATEAR\n> '
    read -r confirmacion1
    if [[ "$confirmacion1" != "FORMATEAR" ]]; then
        printf 'Formateo cancelado.\n'
        return 0
    fi

    printf '\nSegunda confirmacion: escriba exactamente el nombre del dispositivo (%s)\n> ' "$DEV_BASENAME"
    read -r confirmacion2
    if [[ "$confirmacion2" != "$DEV_BASENAME" ]]; then
        printf 'Formateo cancelado.\n'
        return 0
    fi

    cargar_datos_dispositivo
    if [[ -n "$MONTAJE" ]]; then
        umount_target="$DISPOSITIVO"
        printf '\nDesmontando %s...\n' "$DISPOSITIVO"
        if ! sudo umount "$umount_target"; then
            mostrar_error "No se pudo desmontar $DISPOSITIVO. Cierre archivos abiertos e intente de nuevo."
            return 1
        fi
    fi

    printf '\nFormateando %s como exFAT...\n' "$DISPOSITIVO"
    if ! sudo mkfs.exfat -n USB_LIMPIA "$DISPOSITIVO"; then
        mostrar_error "El formateo fallo."
        return 1
    fi

    printf '\nFormateo completado correctamente.\n'
}

mostrar_menu() {
    printf '\nMenu principal para %s (%s)\n' "$DISPOSITIVO" "$MONTAJE"
    printf '========================================\n'
    printf '1. Analizar USB sin copiar\n'
    printf '2. Copiar USB completa\n'
    printf '3. Copiar USB completa y clasificar\n'
    printf '4. Clasificar respaldo existente\n'
    printf '5. Formatear USB\n'
    printf '6. Salir\n'
    printf '\nSeleccione una opcion: '
}

ejecutar_menu() {
    local opcion respaldo

    while true; do
        mostrar_menu
        read -r opcion

        case "$opcion" in
            1)
                cargar_datos_dispositivo
                verificar_montado
                generar_reporte "$MONTAJE" "ANALISIS_SIN_COPIA"
                pausar
                ;;
            2)
                cargar_datos_dispositivo
                verificar_montado
                if copiar_usb_completa; then
                    generar_reporte "$USB_COPIA_ACTUAL" "COPIA_COMPLETA"
                fi
                pausar
                ;;
            3)
                cargar_datos_dispositivo
                verificar_montado
                if copiar_usb_completa; then
                    clasificar_respaldo "$USB_COPIA_ACTUAL"
                    generar_reporte "$USB_COPIA_ACTUAL" "COPIA_Y_CLASIFICACION"
                fi
                pausar
                ;;
            4)
                if seleccionar_respaldo_existente; then
                    respaldo="$RESPALDO_SELECCIONADO"
                    clasificar_respaldo "$respaldo"
                    generar_reporte "$respaldo" "CLASIFICACION_RESPALDO_EXISTENTE"
                fi
                pausar
                ;;
            5)
                formatear_usb
                pausar
                ;;
            6)
                printf '\nSaliendo.\n'
                exit 0
                ;;
            *)
                mostrar_error "Opcion invalida."
                pausar
                ;;
        esac
    done
}

main() {
    verificar_dependencias_basicas
    crear_estructura_base
    seleccionar_usb
    ejecutar_menu
}

main "$@"
