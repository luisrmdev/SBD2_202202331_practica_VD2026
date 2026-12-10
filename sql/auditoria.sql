CREATE OR REPLACE FUNCTION fn_auditar_productos()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        INSERT INTO bitacora_operaciones (tipo_operacion, tabla_afectada, descripcion)
        VALUES (
            'UPDATE',
            'productos',
            format(
                'Producto %s (id=%s) actualizado: nombre [%s -> %s], id_categoria [%s -> %s]',
                OLD.codigo_producto, OLD.id_producto,
                OLD.nombre_producto, NEW.nombre_producto,
                OLD.id_categoria, NEW.id_categoria
            )
        );
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        INSERT INTO bitacora_operaciones (tipo_operacion, tabla_afectada, descripcion)
        VALUES (
            'DELETE',
            'productos',
            format(
                'Producto eliminado: %s (id=%s, nombre=%s, id_categoria=%s)',
                OLD.codigo_producto, OLD.id_producto,
                OLD.nombre_producto, OLD.id_categoria
            )
        );
        RETURN OLD;
    END IF;

    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_auditoria_productos ON productos;
CREATE TRIGGER trg_auditoria_productos
AFTER UPDATE OR DELETE ON productos
FOR EACH ROW
EXECUTE FUNCTION fn_auditar_productos();

CREATE OR REPLACE PROCEDURE sp_registrar_venta(
    p_codigo_cliente VARCHAR,
    p_codigo_producto VARCHAR,
    p_cantidad INT,
    p_precio_unitario NUMERIC(10, 2),
    p_fecha_venta DATE DEFAULT CURRENT_DATE
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_id_cliente  INT;
    v_id_producto INT;
    v_id_venta    INT;
BEGIN
    SELECT id_cliente INTO v_id_cliente
    FROM clientes
    WHERE codigo_cliente = p_codigo_cliente;

    IF v_id_cliente IS NULL THEN
        RAISE EXCEPTION 'Cliente no encontrado: %', p_codigo_cliente;
    END IF;

    SELECT id_producto INTO v_id_producto
    FROM productos
    WHERE codigo_producto = p_codigo_producto;

    IF v_id_producto IS NULL THEN
        RAISE EXCEPTION 'Producto no encontrado: %', p_codigo_producto;
    END IF;

    INSERT INTO ventas (fecha_venta, id_cliente)
    VALUES (p_fecha_venta, v_id_cliente)
    RETURNING id_venta INTO v_id_venta;

    INSERT INTO detalle_venta (id_venta, id_producto, cantidad, precio_unitario)
    VALUES (v_id_venta, v_id_producto, p_cantidad, p_precio_unitario);

    INSERT INTO bitacora_operaciones (tipo_operacion, tabla_afectada, descripcion)
    VALUES (
        'INSERT',
        'ventas, detalle_venta',
        format(
            'Nueva venta id=%s | cliente=%s | producto=%s | cantidad=%s | precio_unitario=%s',
            v_id_venta, p_codigo_cliente, p_codigo_producto, p_cantidad, p_precio_unitario
        )
    );

    RAISE NOTICE 'Venta registrada con id_venta=%', v_id_venta;
END;
$$;

CREATE OR REPLACE FUNCTION fn_consultar_bitacora(
    p_tipo_operacion VARCHAR DEFAULT NULL,
    p_fecha_desde TIMESTAMPTZ DEFAULT NULL,
    p_fecha_hasta TIMESTAMPTZ DEFAULT NULL
)
RETURNS TABLE (
    id_evento INT,
    fecha_hora TIMESTAMPTZ,
    tipo_operacion VARCHAR,
    tabla_afectada VARCHAR,
    descripcion TEXT
)
LANGUAGE sql
AS $$
    SELECT b.id_evento, b.fecha_hora, b.tipo_operacion, b.tabla_afectada, b.descripcion
    FROM bitacora_operaciones b
    WHERE (p_tipo_operacion IS NULL OR b.tipo_operacion = p_tipo_operacion)
      AND (p_fecha_desde IS NULL OR b.fecha_hora >= p_fecha_desde)
      AND (p_fecha_hasta IS NULL OR b.fecha_hora <= p_fecha_hasta)
    ORDER BY b.id_evento DESC;
$$;
