-- El Valle · Paso 3: lo que usan la tienda y el panel conectados a la base.
-- Correr en el SQL Editor después de schema.sql, 002-fotos.sql y seed-productos.sql.
-- Se puede correr más de una vez.

alter table productos add column if not exists stock_min int not null default 3 check (stock_min >= 0);
alter table variantes add column if not exists oculta boolean not null default false; -- color que se sacó pero tiene historial
alter table pedidos   add column if not exists mail text;
alter table pedidos   add column if not exists referencia text;

-- ───────────── Pedido desde la web (lo llama el navegador del cliente) ─────────────
-- Toma precios y envío de la base (nunca del navegador), valida stock y lo descuenta, todo junto.
create or replace function crear_pedido(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  z zonas; ped_id uuid; ped_num int; it jsonb; v record; cant int; sub int := 0; pago text := p->>'pago';
begin
  if length(trim(coalesce(p->>'cliente',''))) < 2 then raise exception 'Falta el nombre'; end if;
  if length(regexp_replace(coalesce(p->>'telefono',''),'\D','','g')) < 8 then raise exception 'Falta un celular válido'; end if;
  if length(trim(coalesce(p->>'direccion',''))) < 3 then raise exception 'Falta la dirección'; end if;
  select * into z from zonas where id = p->>'zona' and activa;
  if not found then raise exception 'Elegí una localidad válida'; end if;
  if pago is null or pago not in ('mp','transferencia','efectivo') then raise exception 'Medio de pago no válido'; end if;
  if pago = 'efectivo' and not z.propia then raise exception 'Efectivo solo con entrega propia'; end if;
  if jsonb_typeof(p->'items') <> 'array' or jsonb_array_length(p->'items') not between 1 and 30 then
    raise exception 'El carrito está vacío';
  end if;

  insert into pedidos (canal,cliente,telefono,mail,zona_id,direccion,referencia,pago,subtotal,envio,total)
  values ('web', left(trim(p->>'cliente'),120), left(p->>'telefono',40), nullif(left(trim(coalesce(p->>'mail','')),120),''),
          z.id, left(trim(p->>'direccion'),200), nullif(left(trim(coalesce(p->>'referencia','')),200),''),
          pago, 0, z.costo, 0)
  returning id, numero into ped_id, ped_num;

  for it in select * from jsonb_array_elements(p->'items') loop
    cant := (it->>'cantidad')::int;
    if cant is null or cant < 1 or cant > 50 then raise exception 'Cantidad no válida'; end if;
    select va.id, va.color, pr.nombre, pr.precio into v
      from variantes va join productos pr on pr.id = va.producto_id
     where va.id = (it->>'variante')::uuid and not pr.pausado and not va.oculta and pr.precio > 0;
    if not found then raise exception 'Un producto del carrito ya no está disponible'; end if;
    update variantes set stock = stock - cant where id = v.id and stock >= cant;
    if not found then
      raise exception 'SIN_STOCK: %', v.nombre || case when v.color <> '' then ' (' || v.color || ')' else '' end;
    end if;
    insert into pedido_items (pedido_id,variante_id,nombre,color,cantidad,precio) values (ped_id,v.id,v.nombre,v.color,cant,v.precio);
    insert into movimientos (variante_id,cambio,motivo,pedido_id) values (v.id,-cant,'venta_web',ped_id);
    sub := sub + v.precio * cant;
  end loop;

  update pedidos set subtotal = sub, total = sub + z.costo where id = ped_id;
  return jsonb_build_object('numero', ped_num, 'subtotal', sub, 'envio', z.costo, 'total', sub + z.costo);
end $$;

-- ───────────── Venta en el local (panel) ─────────────
create or replace function venta_local(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare ped_id uuid; ped_num int; it jsonb; v record; cant int; sub int := 0; pago text := p->>'pago';
begin
  if not es_dueno() then raise exception 'No autorizado'; end if;
  if pago is null or pago not in ('efectivo','transferencia','tarjeta') then raise exception 'Medio de pago no válido'; end if;
  if jsonb_typeof(p->'items') <> 'array' or jsonb_array_length(p->'items') = 0 then raise exception 'La venta está vacía'; end if;
  insert into pedidos (canal,cliente,pago,subtotal,envio,total,estado)
  values ('local','Venta en el local',pago,0,0,0,'entregado') returning id, numero into ped_id, ped_num;
  for it in select * from jsonb_array_elements(p->'items') loop
    cant := (it->>'cantidad')::int;
    if cant is null or cant < 1 then raise exception 'Cantidad no válida'; end if;
    select va.id, va.color, pr.nombre, pr.precio into v
      from variantes va join productos pr on pr.id = va.producto_id where va.id = (it->>'variante')::uuid;
    if not found then raise exception 'Producto no encontrado'; end if;
    update variantes set stock = stock - cant where id = v.id and stock >= cant;
    if not found then raise exception 'SIN_STOCK: %', v.nombre || case when v.color <> '' then ' (' || v.color || ')' else '' end; end if;
    insert into pedido_items (pedido_id,variante_id,nombre,color,cantidad,precio) values (ped_id,v.id,v.nombre,v.color,cant,v.precio);
    insert into movimientos (variante_id,cambio,motivo,pedido_id,usuario) values (v.id,-cant,'venta_local',ped_id,auth.uid());
    sub := sub + v.precio * cant;
  end loop;
  update pedidos set subtotal = sub, total = sub where id = ped_id;
  return jsonb_build_object('numero', ped_num, 'total', sub);
end $$;

-- ───────────── Cambiar estado de un pedido (panel). Cancelar devuelve el stock ─────────────
create or replace function cambiar_estado(p_pedido uuid, p_estado text) returns void
language plpgsql security definer set search_path = public as $$
declare ant text; it record;
begin
  if not es_dueno() then raise exception 'No autorizado'; end if;
  select estado into ant from pedidos where id = p_pedido for update;
  if not found then raise exception 'Pedido no encontrado'; end if;
  if ant = 'cancelado' then raise exception 'El pedido ya está cancelado'; end if;
  update pedidos set estado = p_estado where id = p_pedido;
  if p_estado = 'cancelado' then
    for it in select variante_id, cantidad from pedido_items where pedido_id = p_pedido loop
      update variantes set stock = stock + it.cantidad where id = it.variante_id;
      insert into movimientos (variante_id,cambio,motivo,pedido_id,usuario) values (it.variante_id,it.cantidad,'cancelacion',p_pedido,auth.uid());
    end loop;
  end if;
end $$;

-- ───────────── Crear o editar un producto con sus colores (panel) ─────────────
-- p = {id?, nombre, categoria_id, descripcion, precio, precio_antes?, pausado, stock_min, foto_amb?,
--      variantes: [{color:'' | 'Gris', hex?, stock}]}
-- Los cambios de stock quedan en movimientos como ajuste (o ingreso si es un alta).
create or replace function guardar_producto(p jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare
  pid text := nullif(p->>'id',''); nuevo boolean := pid is null; base text; k int := 2;
  v jsonb; col text; act variantes; st int; colores text[] := '{}'; i int := 0; ant record;
begin
  if not es_dueno() then raise exception 'No autorizado'; end if;
  if length(trim(coalesce(p->>'nombre',''))) < 2 then raise exception 'Falta el nombre'; end if;
  if jsonb_typeof(p->'variantes') <> 'array' or jsonb_array_length(p->'variantes') = 0 then raise exception 'Faltan las variantes'; end if;

  if nuevo then
    base := trim(both '-' from regexp_replace(lower(translate(trim(p->>'nombre'),
              'áéíóúüñÁÉÍÓÚÜÑ','aeiouunAEIOUUN')), '[^a-z0-9]+', '-', 'g'));
    base := coalesce(nullif(left(base,60),''),'producto'); pid := base;
    while exists (select 1 from productos where id = pid) loop pid := base || '-' || k; k := k + 1; end loop;
    insert into productos (id,nombre,categoria_id,descripcion,precio,precio_antes,pausado,stock_min,foto_amb)
    values (pid, trim(p->>'nombre'), p->>'categoria_id', coalesce(p->>'descripcion',''), (p->>'precio')::int,
            nullif(p->>'precio_antes','')::int, coalesce((p->>'pausado')::boolean,false),
            coalesce((p->>'stock_min')::int,3), nullif(p->>'foto_amb',''));
  else
    update productos set nombre = trim(p->>'nombre'), categoria_id = p->>'categoria_id',
           descripcion = coalesce(p->>'descripcion',''), precio = (p->>'precio')::int,
           precio_antes = nullif(p->>'precio_antes','')::int,
           pausado = coalesce((p->>'pausado')::boolean, pausado),
           stock_min = coalesce((p->>'stock_min')::int, stock_min),
           foto_amb = case when p ? 'foto_amb' then nullif(p->>'foto_amb','') else foto_amb end,
           actualizado = now()
     where id = pid;
    if not found then raise exception 'Producto no encontrado'; end if;
  end if;

  for v in select * from jsonb_array_elements(p->'variantes') loop
    col := coalesce(trim(v->>'color'),''); st := greatest(0, coalesce((v->>'stock')::int,0));
    colores := colores || col;
    select * into act from variantes where producto_id = pid and color = col;
    if not found then
      insert into variantes (producto_id,color,hex,stock,orden) values (pid,col,nullif(v->>'hex',''),0,i) returning * into act;
    else
      update variantes set oculta = false, orden = i, hex = coalesce(nullif(v->>'hex',''),hex) where id = act.id;
    end if;
    if st <> act.stock then
      update variantes set stock = st where id = act.id;
      insert into movimientos (variante_id,cambio,motivo,nota,usuario)
      values (act.id, st - act.stock, case when nuevo then 'ingreso' else 'ajuste' end,
              case when nuevo then 'Alta de producto' else 'Edición' end, auth.uid());
    end if;
    i := i + 1;
  end loop;

  -- Colores que se sacaron: stock a 0 y se borran (si tienen historial, quedan ocultos).
  for ant in select * from variantes where producto_id = pid and not (color = any(colores)) and not oculta loop
    if ant.stock <> 0 then
      update variantes set stock = 0 where id = ant.id;
      insert into movimientos (variante_id,cambio,motivo,nota,usuario) values (ant.id,-ant.stock,'ajuste','Color quitado',auth.uid());
    end if;
    if exists (select 1 from movimientos where variante_id = ant.id) or exists (select 1 from pedido_items where variante_id = ant.id) then
      update variantes set oculta = true where id = ant.id;
    else
      delete from variantes where id = ant.id;
    end if;
  end loop;
  return pid;
end $$;

-- Permisos: el pedido web lo puede crear cualquiera; lo demás solo los dueños (y se vuelve a chequear adentro).
revoke execute on function crear_pedido(jsonb)            from public;
revoke execute on function venta_local(jsonb)             from public, anon;
revoke execute on function cambiar_estado(uuid,text)      from public, anon;
revoke execute on function guardar_producto(jsonb)        from public, anon;
grant  execute on function crear_pedido(jsonb)            to anon, authenticated;
grant  execute on function venta_local(jsonb)             to authenticated;
grant  execute on function cambiar_estado(uuid,text)      to authenticated;
grant  execute on function guardar_producto(jsonb)        to authenticated;
grant  execute on function es_dueno()                     to authenticated;
