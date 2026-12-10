#!/usr/bin/env bash

CONTENEDOR="pg_principal"
DB_USER="postgres"
DB_NAME="ventas_db"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LOG_DIR="$PROJECT_DIR/logs"
mkdir -p "$LOG_DIR"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="$LOG_DIR/carga_masiva_${TIMESTAMP}.log"

log() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $1"
    echo "$msg"
    echo "$msg" >> "$LOG_FILE"
}

CSV_PATH="${1:-}"

log "INICIO - Proceso de carga masiva"
log "Archivo recibido: ${CSV_PATH:-<ninguno>}"
log "Archivo de log: $LOG_FILE"

if [ -z "$CSV_PATH" ]; then
    log "ERROR: Debe indicar la ruta del archivo CSV. Uso: $0 <ruta_archivo.csv>"
    log "ESTADO: ERROR"
    exit 1
fi

if [ ! -f "$CSV_PATH" ]; then
    log "ERROR: El archivo no existe o no es un archivo regular: $CSV_PATH"
    log "ESTADO: ERROR"
    exit 1
fi

if [ ! -r "$CSV_PATH" ]; then
    log "ERROR: El archivo no es legible (sin permisos de lectura): $CSV_PATH"
    log "ESTADO: ERROR"
    exit 1
fi

log "Paso 1/3: Limpiando staging_ventas..."
if ! docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 \
    -c "TRUNCATE TABLE staging_ventas;" >> "$LOG_FILE" 2>&1; then
    log "ERROR: Fallo al limpiar staging_ventas."
    log "ESTADO: ERROR"
    exit 1
fi

log "Paso 2/3: Cargando CSV hacia staging_ventas..."
if ! docker exec -i "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 \
    -c "\copy staging_ventas(id_detalle, id_venta, fecha_venta, codigo_cliente, nombre_cliente, correo_cliente, codigo_producto, nombre_producto, categoria, cantidad, precio_unitario) FROM STDIN WITH (FORMAT csv, HEADER true, DELIMITER ',');" \
    < "$CSV_PATH" >> "$LOG_FILE" 2>&1; then
    log "ERROR: Fallo durante la carga masiva (\copy)."
    log "ESTADO: ERROR"
    exit 1
fi

log "Paso 3/3: Ejecutando sp_procesar_carga_masiva()..."
if ! docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 \
    -c "CALL sp_procesar_carga_masiva();" >> "$LOG_FILE" 2>&1; then
    log "ERROR: Fallo al ejecutar sp_procesar_carga_masiva()."
    log "ESTADO: ERROR"
    exit 1
fi

log "Resultado actual en la base de datos:"
RESULTADO=$(docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 -c "
SELECT 'categorias' AS tabla, COUNT(*) AS total FROM categorias
UNION ALL SELECT 'productos', COUNT(*) FROM productos
UNION ALL SELECT 'clientes', COUNT(*) FROM clientes
UNION ALL SELECT 'ventas', COUNT(*) FROM ventas
UNION ALL SELECT 'detalle_venta', COUNT(*) FROM detalle_venta
UNION ALL SELECT 'bitacora_operaciones', COUNT(*) FROM bitacora_operaciones;
")
echo "$RESULTADO"
echo "$RESULTADO" >> "$LOG_FILE"

log "ESTADO: EXITO - Carga masiva finalizada correctamente."
exit 0
