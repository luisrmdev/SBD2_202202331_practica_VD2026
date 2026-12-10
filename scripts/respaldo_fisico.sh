#!/usr/bin/env bash

set -u

CONTENEDOR_PRINCIPAL="pg_principal"
CONTENEDOR_RECOVERY="pg_recovery"
DB_USER="postgres"
REPL_USER="replicador"
REPL_PASS="replicador123"
RECOVERY_PORT="5435"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
EVIDENCIAS_DIR="$PROJECT_DIR/docs/evidencias"

mkdir -p "$PROJECT_DIR/backups/fisico" "$EVIDENCIAS_DIR"

echo "1. Creando rol de replicacion..."
docker exec "$CONTENEDOR_PRINCIPAL" psql -U "$DB_USER" -d postgres -v ON_ERROR_STOP=1 \
    -f /sql/replicacion.sql

echo "2. Configurando pg_hba.conf (linea 1) y recargando configuracion..."
docker exec "$CONTENEDOR_PRINCIPAL" bash -c '
    HBA="$PGDATA/pg_hba.conf"
    REGLA="host replication replicador all scram-sha-256"
    if ! grep -qxF "$REGLA" "$HBA"; then
        sed -i "1i $REGLA" "$HBA"
    fi
'
docker exec "$CONTENEDOR_PRINCIPAL" psql -U "$DB_USER" -d postgres -v ON_ERROR_STOP=1 \
    -c "SELECT pg_reload_conf();"

echo "3. Deteniendo instancia recovery (si existe) y limpiando destino..."
docker compose -f "$PROJECT_DIR/docker-compose.yml" --profile recovery stop "$CONTENEDOR_RECOVERY" >/dev/null 2>&1 || true
docker exec "$CONTENEDOR_PRINCIPAL" rm -rf /backups/fisico/pgdata_recovery

echo "4. Ejecutando pg_basebackup por TCP con usuario $REPL_USER..."
docker exec -e PGPASSWORD="$REPL_PASS" "$CONTENEDOR_PRINCIPAL" \
    pg_basebackup -h localhost -U "$REPL_USER" \
    -D /backups/fisico/pgdata_recovery -Fp -Xs -P -c fast

echo "5. Levantando segunda instancia PostgreSQL 17 en puerto $RECOVERY_PORT..."
docker compose -f "$PROJECT_DIR/docker-compose.yml" --profile recovery up -d "$CONTENEDOR_RECOVERY"

echo "   Esperando a que $CONTENEDOR_RECOVERY acepte conexiones..."
for i in $(seq 1 20); do
    if docker exec "$CONTENEDOR_RECOVERY" pg_isready -p "$RECOVERY_PORT" -U "$DB_USER" >/dev/null 2>&1; then
        break
    fi
    sleep 1
done

echo "6. Verificando datos recuperados en $CONTENEDOR_RECOVERY (puerto $RECOVERY_PORT)..."
{
    echo "=== INSTANCIAS ACTIVAS EN DOCKER ==="
    docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Ports}}\t{{.Status}}"

    echo ""
    echo "=== VERIFICACION DE pg_hba.conf Y wal_level EN $CONTENEDOR_PRINCIPAL ==="
    docker exec "$CONTENEDOR_PRINCIPAL" psql -U "$DB_USER" -d postgres \
        -c "SHOW wal_level;" \
        -c "SELECT line_number, type, database, user_name, address, auth_method FROM pg_hba_file_rules ORDER BY line_number LIMIT 5;"

    echo ""
    echo "=== PUERTO, VERSION Y BASES DE DATOS EN $CONTENEDOR_RECOVERY ==="
    docker exec "$CONTENEDOR_RECOVERY" psql -p "$RECOVERY_PORT" -U "$DB_USER" -d ventas_db \
        -c "SHOW port;" \
        -c "SELECT version();" \
        -c "\l"

    echo ""
    echo "=== CONTEOS Y ULTIMAS VENTAS EN $CONTENEDOR_RECOVERY (ventas_db) ==="
    docker exec "$CONTENEDOR_RECOVERY" psql -p "$RECOVERY_PORT" -U "$DB_USER" -d ventas_db \
        -c "SELECT 'categorias' AS tabla, COUNT(*) AS total FROM categorias
            UNION ALL SELECT 'productos', COUNT(*) FROM productos
            UNION ALL SELECT 'clientes', COUNT(*) FROM clientes
            UNION ALL SELECT 'ventas', COUNT(*) FROM ventas
            UNION ALL SELECT 'detalle_venta', COUNT(*) FROM detalle_venta
            UNION ALL SELECT 'bitacora_operaciones', COUNT(*) FROM bitacora_operaciones;" \
        -c "SELECT id_venta, fecha_venta, id_cliente FROM ventas ORDER BY id_venta DESC LIMIT 3;"
} > "$EVIDENCIAS_DIR/verificacion_fisica.txt"

echo "Listo. Evidencia guardada en $EVIDENCIAS_DIR/verificacion_fisica.txt"