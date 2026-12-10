SELECT 'categorias' AS tabla, COUNT(*) AS total FROM categorias
UNION ALL SELECT 'productos', COUNT(*) FROM productos
UNION ALL SELECT 'clientes', COUNT(*) FROM clientes
UNION ALL SELECT 'ventas', COUNT(*) FROM ventas
UNION ALL SELECT 'detalle_venta', COUNT(*) FROM detalle_venta
UNION ALL SELECT 'staging_ventas', COUNT(*) FROM staging_ventas
UNION ALL SELECT 'bitacora_operaciones', COUNT(*) FROM bitacora_operaciones;

SELECT
    COUNT(*) AS total_lineas,
    SUM(cantidad) AS total_unidades,
    SUM(cantidad * precio_unitario) AS monto_total_vendido
FROM detalle_venta;

SELECT COUNT(*) AS pares_duplicados
FROM (
    SELECT id_venta, id_producto
    FROM detalle_venta
    GROUP BY id_venta, id_producto
    HAVING COUNT(*) > 1
) t;

SELECT id_evento, fecha_hora, tipo_operacion, tabla_afectada, descripcion
FROM bitacora_operaciones
ORDER BY id_evento DESC
LIMIT 5;