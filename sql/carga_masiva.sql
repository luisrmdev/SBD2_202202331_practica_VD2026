CREATE TABLE IF NOT EXISTS staging_ventas (
    id_detalle INT,
    id_venta INT,
    fecha_venta DATE,
    codigo_cliente VARCHAR(20),
    nombre_cliente VARCHAR(100),
    correo_cliente VARCHAR(100),
    codigo_producto VARCHAR(20),
    nombre_producto VARCHAR(100),
    categoria VARCHAR(50),
    cantidad INT,
    precio_unitario NUMERIC(10, 2)
);

CREATE OR REPLACE PROCEDURE sp_procesar_carga_masiva()
LANGUAGE plpgsql
AS $$
DECLARE
    v_total_staging INT := 0;
    v_categorias    INT := 0;
    v_productos     INT := 0;
    v_clientes      INT := 0;
    v_ventas        INT := 0;
    v_detalles      INT := 0;
BEGIN
    SELECT COUNT(*) INTO v_total_staging FROM staging_ventas;

    INSERT INTO categorias (nombre_categoria)
    SELECT DISTINCT categoria
    FROM staging_ventas
    ON CONFLICT (nombre_categoria) DO NOTHING;
    GET DIAGNOSTICS v_categorias = ROW_COUNT;

    INSERT INTO productos (codigo_producto, nombre_producto, id_categoria)
    SELECT DISTINCT s.codigo_producto, s.nombre_producto, c.id_categoria
    FROM staging_ventas s
    JOIN categorias c ON c.nombre_categoria = s.categoria
    ON CONFLICT (codigo_producto) DO NOTHING;
    GET DIAGNOSTICS v_productos = ROW_COUNT;

    INSERT INTO clientes (codigo_cliente, nombre_cliente, correo_cliente)
    SELECT DISTINCT codigo_cliente, nombre_cliente, correo_cliente
    FROM staging_ventas
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_clientes = ROW_COUNT;

    INSERT INTO ventas (id_venta, fecha_venta, id_cliente)
    SELECT DISTINCT s.id_venta, s.fecha_venta, cl.id_cliente
    FROM staging_ventas s
    JOIN clientes cl ON cl.codigo_cliente = s.codigo_cliente
    ON CONFLICT (id_venta) DO NOTHING;
    GET DIAGNOSTICS v_ventas = ROW_COUNT;

    INSERT INTO detalle_venta (id_detalle, id_venta, id_producto, cantidad, precio_unitario)
    SELECT s.id_detalle, s.id_venta, p.id_producto, s.cantidad, s.precio_unitario
    FROM staging_ventas s
    JOIN productos p ON p.codigo_producto = s.codigo_producto
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_detalles = ROW_COUNT;

    -- Sincronizar secuencias
    PERFORM setval(
        pg_get_serial_sequence('ventas', 'id_venta'),
        COALESCE((SELECT MAX(id_venta) FROM ventas), 1),
        EXISTS (SELECT 1 FROM ventas)
    );
    PERFORM setval(
        pg_get_serial_sequence('detalle_venta', 'id_detalle'),
        COALESCE((SELECT MAX(id_detalle) FROM detalle_venta), 1),
        EXISTS (SELECT 1 FROM detalle_venta)
    );

    -- Registrar en bitacora
    INSERT INTO bitacora_operaciones (tipo_operacion, tabla_afectada, descripcion)
    VALUES (
        'CARGA_MASIVA',
        'categorias, productos, clientes, ventas, detalle_venta',
        format(
            'Staging leido: %s | Nuevos -> categorias: %s, productos: %s, clientes: %s, ventas: %s, detalle_venta: %s',
            v_total_staging, v_categorias, v_productos, v_clientes, v_ventas, v_detalles
        )
    );

    TRUNCATE TABLE staging_ventas;

    RAISE NOTICE 'Carga completada. Staging: %, Nuevos -> cat: %, prod: %, cli: %, ven: %, det: %',
        v_total_staging, v_categorias, v_productos, v_clientes, v_ventas, v_detalles;
END;
$$;
