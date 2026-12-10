# Práctica 1

|             |                                             |
| :---------- | :------------------------------------------ |
| Universidad | Universidad de San Carlos de Guatemala      |
| Facultad    | Facultad de Ingeniería                      |
| Curso       | Laboratorio de Sistemas de Bases de Datos 2 |
| Estudiante  | Luis Mario Ramírez Chiquival                |
| Carné       | 202202331                                   |

## 1. Descripción

Este programa administra las operaciones de ventas provenientes de archivos csv, utilizando PostgreSQL 17.12 dentro de contenedores Docker sobre Linux, SQL/PLpgSQL, herramientas nativas de PostgreSQL y scripts en Bash, sin aplicaciones externas.

Se levantaron dos servicios en [`docker-compose.yml`](docker-compose.yml):

- `pg_principal`: es instancia principal de PostgreSQL 17 expuesta en el puerto local 5434, con volumen persistente pg_data_principal y base de datos ventas_db.
- `pg_recovery`: es la segunda instancia de PostgreSQL 17 bajo el perfil recovery, configurada para escuchar en el puerto 5435 y levantar la recuperación física generada con pg_basebackup.

### Estructura del repositorio

| Ruta                       | Propósito                                                                                   |
| :------------------------- | :------------------------------------------------------------------------------------------ |
| docker-compose.yml         | Definición de las instancias pg_principal y pg_recovery                                     |
| sql/esquema.sql            | Creación de las 5 tablas normalizadas, bitacora_operaciones e índices sobre llaves foraneas |
| sql/carga_masiva.sql       | Tabla temporal de preparación y procedimiento de carga masiva                               |
| sql/auditoria.sql          | Trigger en productos, procedimiento de registro de ventas y función para consultar bitacora |
| sql/verificacion.sql       | Consultas de conteos, totales, detección de duplicados y revisión de bitácora               |
| sql/replicacion.sql        | Creación del rol replicador con privilegio de replicacion                                   |
| scripts/carga_masiva.sh    | Automatización de carga CSV, ejecución del procedimiento y generación de logs del SO        |
| scripts/respaldo_logico.sh | Flujo de respaldo y restauración en ventas_restaurada                                       |
| scripts/respaldo_fisico.sh | Configuración de pg_hba.conf, copia con pg_basebackup y arranque de pg_recovery             |
| data/muestra_prueba.csv    | Muestra de 5 registros para probar carga e idempotencia rápida                              |
| logs/                      | Archivos log generados por el script de carga masiva                                        |
| docs/evidencias/           | Salidas reales de verificación del respaldo lógico y del respaldo físico                    |

### Pasos de ejecución

1. Levantar la instancia principal

```bash
docker compose up -d
```

2. Cargar esquema, objetos de carga masiva y auditoria

```bash
docker exec pg_principal psql -U postgres -d ventas_db -v ON_ERROR_STOP=1 -f /sql/esquema.sql
docker exec pg_principal psql -U postgres -d ventas_db -v ON_ERROR_STOP=1 -f /sql/carga_masiva.sql
docker exec pg_principal psql -U postgres -d ventas_db -v ON_ERROR_STOP=1 -f /sql/auditoria.sql
```

3. Ejecutar carga masiva automatizada

```bash
./scripts/carga_masiva.sh data/ventas.csv
```

4. Ejecutar respaldo y recuperacion logica

```bash
./scripts/respaldo_logico.sh
```

5. Ejecutar respaldo y recuperacion fisica

```bash
./scripts/respaldo_fisico.sh
```

---

## 2. Modelo entidad-relación y normalización

El archivo de entrada almacena en una sola tabla plana cada línea de venta junto con los datos repetidos del cliente, el producto y su categoría. El siguiente diagrama representa el modelo normalizado resultado de un analisis de la logica de los datos:

```mermaid
erDiagram
    categorias ||--o{ productos : clasifica
    clientes ||--o{ ventas : realiza
    ventas ||--o{ detalle_venta : contiene
    productos ||--o{ detalle_venta : aparece_en

    categorias {
        int id_categoria PK
        varchar nombre_categoria UK
    }

    productos {
        int id_producto PK
        varchar codigo_producto UK
        varchar nombre_producto
        int id_categoria FK
    }

    clientes {
        int id_cliente PK
        varchar codigo_cliente UK
        varchar nombre_cliente
        varchar correo_cliente UK
    }

    ventas {
        int id_venta PK
        date fecha_venta
        int id_cliente FK
    }

    detalle_venta {
        int id_detalle PK
        int id_venta FK
        int id_producto FK
        int cantidad
        numeric precio_unitario
    }
```

#### Normalización aplicada

- Cada fila del CSV tiene valores atómicos en sus 11 columnas y un identificador único, sin grupos repetitivos en una misma celda. Sin embargo, los datos de cliente, venta, producto y categoría se repiten miles de veces.

- Se eliminaron dependencias parciales separando las entidades propias:
  - `clientes`: nombre_cliente y correo_cliente dependen únicamente de codigo_cliente.
  - `ventas`: fecha_venta y el cliente dependen de id_venta, no de cada línea de detalle.
  - `productos`: nombre_producto depende de codigo_producto.
  - `detalle_venta`: conserva cantidad y precio_unitario. Un mismo producto cambia de precio entre ventas, por lo que precio_unitario pertenece al detalle histórico de la venta y no a productos.

- Se eliminan dependencias transitivas. En la tabla original existía la cadena id_detalle -> codigo_producto -> categoria. Al extraer categorias y referenciarla mediante id_categoria en productos, ningún atributo no llave depende de otro atributo no llave.

### Restricciones

- Llaves primarias enteras con generated by default as identity en todas las tablas.
- Llaves foráneas con comportamiento on delete restrict para impedir eliminar categorías, clientes o productos con historial asociado.
- Restricciones unique en nombre_categoria, codigo_producto, codigo_cliente, correo_cliente y el par (id_venta, id_producto).

---

## 3. Descripción de procedimientos, funciones y triggers

|                                                      | Archivo                | Descripción                                                                                                                                                                                                                                                                                              |
| :--------------------------------------------------- | :--------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `sp_procesar_carga_masiva()`                         | `sql/carga_masiva.sql` | Lee staging_ventas e inserta por conjuntos en orden de dependencias usando select distinct para evitar duplicados. Sincroniza las secuencias de ventas y detalle_venta con setval, registra un evento de carga masiva en la bitacora con las filas nuevas por tabla y limpia staging_ventas con truncate |
| `fn_auditar_productos()` y `trg_auditoria_productos` | `sql/auditoria.sql`    | Trigger sobre productos, al actualizar guarda el nombre y categoría anterior y nueva, al eliminar guarda los datos del producto borrado. Al ejecutarse después de la operación, solo registra cambios que pasaron las restricciones de integridad.                                                       |
| `sp_registrar_venta()`                               | `sql/auditoria.sql`    | Recibe código de cliente, código de producto, cantidad, precio unitario y fecha. Valida que cliente y producto existan, inserta en ventas obteniendo el nuevo id_venta con returning, inserta la línea en detalle_venta y registra un evento insert en la bitacora.                                      |
| `fn_consultar_bitacora()`                            | `sql/auditoria.sql`    | Consulta bitacora_operaciones ordenada del evento más reciente al más antiguo, aceptando filtros opcionales por tipo_operacion, fecha_desde y fecha_hasta.                                                                                                                                               |

---

## 4. Conclusión

En esta práctica se trabajaron ambos tipos de respaldo sobre ventas_db y se comprobaron sus diferencias principales:

- El respaldo lógico guarda únicamente una base de datos específica en forma de estructura y datos. Es más liviano y portable entre versiones, por lo que conviene para copias puntuales, migraciones o restauraciones parciales, pero no incluye roles globales ni otras bases del servidor. Para recuperarlo se debe usar un formato compatible con pg_restore y contar con una base de datos destino limpia como ventas_restaurada.

- El respaldo físico realizado copia a nivel de archivos el clúster completo de postgresql, incluyendo todas las bases de datos, usuarios y configuración. Resulta más rápido para levantar instancias completas y útil ante fallos del servidor, aunque exige la misma versión mayor del motor y no permite restaurar una tabla aislada. Para ejecutarlo y recuperarlo es necesario contar con un usuario con permisos de replicación, ubicar su regla de autenticación antes de las reglas trust locales, usar un directorio destino vacío incluyendo los segmentos para consistencia y levantar la segunda instancia en un puerto distinto como con los permisos adecuados sobre el directorio de datos.

Ambos mecanismos se complementan, el respaldo lógico es ideal para mover o restaurar bases de datos puntuales, mientras que el respaldo físico es el adecuado para recuperar una instancia completa ante un fallo del sistema.

---

## 5. Descripcion de los scripts

El archivo scripts/carga_masiva.sh automatiza la importación masiva desde cualquier archivo CSV del sistema operativo hacia ventas_db:

1. Recibe la ruta del CSV en $1 y verifica que se haya enviado, que el archivo exista y que tenga permisos de lectura.
2. Limpia staging_ventas con truncate y ejecuta mediante docker exec -i.
3. Solo si la función de copiado finaliza sin errores, invoca a la función de carga masiva.
4. Cada comando se evalúa para capturar el código de salida real, registrar fecha y hora de cada paso, marcar el estado segun si funciono o no y guardar la salida en los logs. Al finalizar con éxito imprime y guarda los conteos actualizados de la base de datos.
