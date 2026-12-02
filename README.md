# El Valle · Tienda online + panel de los dueños

Tienda de El Valle (Anisacate, Córdoba) con panel para que los dueños manejen productos,
stock (uno solo para la web y el local) y pedidos.

**Stack:** página estática en Vercel · base de datos, login y fotos en Supabase · cobros con Mercado Pago.

> Este proyecto usa su **propia** organización de Supabase y su **propio** proyecto de Vercel.
> No comparte nada con otros proyectos.

## Estado

| Parte | Estado |
|---|---|
| Tienda y panel (`public/index.html`) | Conectados a Supabase. Con `?demo` en la dirección se ve el prototipo con datos de ejemplo |
| Base de datos (`supabase/schema.sql`) | Lista y probada en PostgreSQL local |
| Fotos (`supabase/002-fotos.sql`) | Bucket público, solo los dueños suben |
| Productos del Excel (`supabase/seed-productos.sql`) | 203 productos, 246 variantes; 23 pausados por datos faltantes |
| Copia de seguridad diaria (`.github/workflows/backup.yml`) | Lista, falta el secret |
| Pedidos web, venta del local, precios, stock y fotos (`supabase/003-tienda.sql`) | Listo, probado contra una copia local de la base |
| Mercado Pago, avisos de pedidos, SEO, dominio | Pendiente |

## Puesta en marcha

1. **Supabase** (cuenta de la empresa): crear un proyecto nuevo (región São Paulo).
   En *SQL Editor* ejecutar, en este orden: `supabase/schema.sql`, `supabase/002-fotos.sql`
   `supabase/seed-productos.sql` (los productos del Excel) y `supabase/003-tienda.sql`.
   Para recargar los productos después de corregir el Excel:
   `python3 tools/excel_a_sql.py "<excel>" supabase/seed-productos.sql` y volver a ejecutarlo
   (solo funciona mientras no haya pedidos).
2. **Dueños**: en *Authentication → Users* crear el usuario de cada dueño y agregarlo a la tabla
   `duenos` (`insert into duenos values ('<user id>', 'Nombre');`). Entran al panel en `/admin`
   con su usuario (o mail) y contraseña. Si en Supabase el mail es `nombre@elvalle.local`, alcanza con escribir `nombre`.
3. **Backups**: en GitHub → *Settings → Secrets and variables → Actions* crear `SUPABASE_DB_URL`
   con la cadena de conexión de Supabase. Probar con *Actions → Backup base de datos → Run workflow*.
4. **Vercel**: importar este repo, carpeta de salida `public`. Cargar las variables de `.env.example`.
5. **Dominio**: registrar el `.com.ar` en NIC Argentina y conectarlo en Vercel → *Domains*.

## Reglas del negocio

- Envío gratis cerca de Anisacate; pueblos a más de 15 km: $ 2.000 (tabla `zonas`).
- Sin descuentos por medio de pago.
- Productos con color: una fila por producto + color, con su stock y su foto (tabla `variantes`).
- El stock solo cambia desde funciones de la base (`mover_stock`, `crear_pedido`, `venta_local`,
  `cambiar_estado`, `guardar_producto`), que validan que alcance y registran el movimiento.
- Los precios y el envío de un pedido web los calcula la base, nunca el navegador.
- Cancelar un pedido devuelve el stock.
