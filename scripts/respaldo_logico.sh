#!/usr/bin/env bash

set -u

CONTENEDOR="pg_principal"
DB_USER="postgres"
DB_ORIGEN="ventas_db"
DB_RESTAURADA="ventas_restaurada"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
EVIDENCIAS_DIR="$PROJECT_DIR/docs/evidencias"

mkdir -p "$PROJECT_DIR/backups/logico" "$EVIDENCIAS_DIR"

echo "1. Guardando snapshot de $DB_ORIGEN antes del respaldo..."
docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_ORIGEN" -v ON_ERROR_STOP=1 \
    -f /sql/verificacion.sql > "$EVIDENCIAS_DIR/snapshot_pre_dump.txt"

echo "2. Generando respaldo logico (formato custom -Fc)..."
docker exec "$CONTENEDOR" pg_dump -U "$DB_USER" -d "$DB_ORIGEN" -Fc \
    -f /backups/logico/ventas_db.dump

echo "3. Insertando venta posterior al respaldo en $DB_ORIGEN..."
docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_ORIGEN" -v ON_ERROR_STOP=1 \
    -c "CALL sp_registrar_venta('CLI-00001', 'PROD-0002', 4, 15.90);"

echo "4. Creando base de datos $DB_RESTAURADA..."
docker exec "$CONTENEDOR" psql -U "$DB_USER" -d postgres -v ON_ERROR_STOP=1 \
    -c "DROP DATABASE IF EXISTS $DB_RESTAURADA;"
docker exec "$CONTENEDOR" psql -U "$DB_USER" -d postgres -v ON_ERROR_STOP=1 \
    -c "CREATE DATABASE $DB_RESTAURADA;"

echo "5. Restaurando respaldo con pg_restore en $DB_RESTAURADA..."
docker exec "$CONTENEDOR" pg_restore -U "$DB_USER" -d "$DB_RESTAURADA" \
    /backups/logico/ventas_db.dump

echo "6. Verificando tablas, objetos y datos restaurados..."
{
    echo "=== CONTEOS Y TOTALES EN $DB_RESTAURADA ==="
    docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_RESTAURADA" -f /sql/verificacion.sql

    echo "=== TABLAS EN $DB_RESTAURADA ==="
    docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_RESTAURADA" -c "\dt"

    echo "=== PROCEDIMIENTOS Y FUNCIONES EN $DB_RESTAURADA ==="
    docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_RESTAURADA" -c "\df"

    echo "=== TRIGGERS EN $DB_RESTAURADA ==="
    docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_RESTAURADA" \
        -c "SELECT trigger_name, event_manipulation, event_object_table FROM information_schema.triggers ORDER BY trigger_name;"

    echo "=== PRUEBA DE MOMENTO DEL RESPALDO (ultimas 2 ventas) ==="
    echo "-- En $DB_ORIGEN (incluye la venta posterior al pg_dump):"
    docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_ORIGEN" \
        -c "SELECT id_venta, fecha_venta, id_cliente FROM ventas ORDER BY id_venta DESC LIMIT 2;"
    echo "-- En $DB_RESTAURADA (NO incluye la venta posterior al pg_dump):"
    docker exec "$CONTENEDOR" psql -U "$DB_USER" -d "$DB_RESTAURADA" \
        -c "SELECT id_venta, fecha_venta, id_cliente FROM ventas ORDER BY id_venta DESC LIMIT 2;"
} > "$EVIDENCIAS_DIR/verificacion_restaurada.txt"

echo "Listo. Evidencias guardadas en $EVIDENCIAS_DIR"~