# usb-intake-station

Herramienta de terminal para MX Linux que permite analizar, respaldar, clasificar y, opcionalmente, formatear memorias USB o discos externos.

El script principal es:

```bash
procesar_usb.sh
```

No usa interfaz grafica. Esta pensado para terminal local o SSH.

## Funciones principales

- Muestra unidades y particiones disponibles con `lsblk` y `findmnt`.
- Permite seleccionar manualmente una particion, por ejemplo `/dev/sdb1`.
- Verifica que la particion seleccionada este montada.
- Puede analizar una USB sin copiar datos.
- Puede copiar la USB completa con `rsync`.
- Puede clasificar una copia de los archivos por extension.
- Genera reportes `.txt`.
- Puede formatear la USB en exFAT solo con confirmaciones manuales estrictas.
- Rechaza particiones criticas del sistema como `/`, `/home`, `/boot` y dispositivos internos comunes como `/dev/sda1`.

## Estructura creada

Al ejecutar el script se crea esta estructura en el usuario actual:

```text
~/USB_ARCHIVO/
├── 00_REPORTES/
├── 01_CLASIFICADO/
│   ├── IMAGENES/
│   ├── VIDEOS/
│   ├── DOCUMENTOS/
│   ├── AUDIO/
│   ├── COMPRIMIDOS/
│   ├── PROGRAMAS/
│   └── OTROS/
├── 08_USB_ORIGINALES/
└── 99_LOGS/
```

Cada respaldo completo se guarda en una carpeta unica dentro de:

```text
~/USB_ARCHIVO/08_USB_ORIGINALES/
```

Ejemplo:

```text
~/USB_ARCHIVO/08_USB_ORIGINALES/USB_2026-05-17_1530_KINGSTON_sdb1/
```

## Requisitos

Herramientas comunes necesarias:

- `bash`
- `lsblk`
- `findmnt`
- `blkid`
- `rsync`
- `find`
- `du`
- `awk`
- `sed`
- `sort`
- `head`
- `umount`

Para formatear en exFAT se necesita:

- `mkfs.exfat`

En MX Linux/Debian puede instalarse con:

```bash
sudo apt update
sudo apt install rsync exfatprogs
```

## Instalacion

Entre al directorio del proyecto:

```bash
cd usb-intake-station
```

Dar permiso de ejecucion:

```bash
chmod +x procesar_usb.sh
```

Ejecutar:

```bash
./procesar_usb.sh
```

## Uso

1. Conecte la memoria USB.
2. Asegurese de que este montada.
3. Ejecute el script:

```bash
./procesar_usb.sh
```

4. Revise la lista de unidades.
5. Escriba la particion que quiere procesar, por ejemplo:

```text
/dev/sdb1
```

Tambien puede escribir solo:

```text
sdb1
```

6. Elija una opcion del menu principal.

## Menu principal

### 1. Analizar USB sin copiar

No modifica ni copia archivos. Solo genera un reporte en:

```text
~/USB_ARCHIVO/00_REPORTES/
```

El reporte incluye:

- fecha y hora
- dispositivo seleccionado
- punto de montaje
- etiqueta
- sistema de archivos
- tamano total
- espacio usado
- cantidad de archivos
- cantidad de carpetas
- tamano analizado
- conteo por extension
- 20 archivos mas grandes

### 2. Copiar USB completa

Copia todo el contenido con `rsync` hacia:

```text
~/USB_ARCHIVO/08_USB_ORIGINALES/
```

La estructura original queda intacta. Despues genera un reporte sobre la copia.

### 3. Copiar USB completa y clasificar

Primero copia la USB completa. Luego clasifica una copia de los archivos hacia:

```text
~/USB_ARCHIVO/01_CLASIFICADO/
```

La carpeta original respaldada en `08_USB_ORIGINALES` no se borra ni se modifica.

### 4. Clasificar respaldo existente

Permite elegir una carpeta existente dentro de:

```text
~/USB_ARCHIVO/08_USB_ORIGINALES/
```

Luego copia sus archivos clasificados en:

```text
~/USB_ARCHIVO/01_CLASIFICADO/
```

### 5. Formatear USB

Formatea la particion seleccionada como exFAT.

Esta opcion es peligrosa y borra datos. El script solo recomienda usarla si la USB fue copiada durante la misma ejecucion.

Si no se hizo una copia durante la ejecucion actual, el usuario debe escribir exactamente:

```text
BORRAR SIN RESPALDO
```

Luego siempre se piden dos confirmaciones:

1. Escribir exactamente:

```text
FORMATEAR
```

2. Escribir exactamente el nombre del dispositivo, por ejemplo:

```text
sdb1
```

Antes de formatear, el script muestra:

- dispositivo
- tamano
- etiqueta
- sistema de archivos
- punto de montaje

Si `mkfs.exfat` no esta instalado, mostrara:

```bash
sudo apt install exfatprogs
```

### 6. Salir

Cierra el programa.

## Clasificacion por extensiones

Los archivos se copian a estas categorias:

| Categoria | Extensiones |
|---|---|
| IMAGENES | jpg, jpeg, png, gif, webp, heic, bmp, tiff |
| VIDEOS | mp4, mov, avi, mkv, webm, 3gp, m4v |
| DOCUMENTOS | pdf, doc, docx, xls, xlsx, ppt, pptx, txt, odt, ods, odp, csv |
| AUDIO | mp3, wav, flac, m4a, ogg, aac |
| COMPRIMIDOS | zip, rar, 7z, tar, gz, bz2, xz |
| PROGRAMAS | exe, msi, apk, deb, iso, appimage |
| OTROS | cualquier otro archivo |

## Seguridad

Lea esto antes de formatear:

- Verifique varias veces que la particion seleccionada sea la USB correcta.
- No seleccione discos internos.
- El script rechaza particiones montadas como `/`, `/home`, `/boot`, `/usr`, `/var`, `/etc`, `/opt` o `/srv`.
- El script tambien rechaza nombres internos comunes como `/dev/sda1`, `/dev/nvme0n1p1` y `/dev/mmcblk0p1`.
- El formateo usa `sudo umount` y `sudo mkfs.exfat`, por lo que pedira la contrasena del usuario si corresponde.
- Ningun sistema automatico de proteccion reemplaza revisar cuidadosamente el dispositivo elegido.

## Notas

- La variable interna `USB_RESPALDADA_EN_ESTA_EJECUCION` empieza en `false`.
- Cambia a `true` solamente cuando una copia completa termina correctamente durante la ejecucion actual.
- La clasificacion nunca mueve ni borra archivos desde la copia original.
- Si hay archivos con el mismo nombre en una categoria, el script agrega un sufijo para evitar sobrescribir.
- Los logs de `rsync` se guardan en `~/USB_ARCHIVO/99_LOGS/`.
