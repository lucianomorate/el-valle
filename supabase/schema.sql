-- El Valle · Tienda + panel · Esquema inicial (Supabase / PostgreSQL)
-- Correr en un proyecto NUEVO de Supabase (organización El Valle). No usar en ningún otro proyecto.
-- Un solo stock para la web y el local de la casa: todo movimiento pasa por mover_stock().

create extension if not exists "pgcrypto";

-- ───────────── Catálogo ─────────────
create table categorias (
  id      text primary key,               -- 'blanqueria', 'cocina', ...
  nombre  text not null,
  orden   int  not null default 0
);

create table productos (
  id           text primary key,          -- slug para la URL: 'cortina-blackout-140x220'
  nombre       text not null,
  categoria_id text references categorias(id),
  descripcion  text not null default '',
  precio       int  not null check (precio >= 0),      -- en pesos, sin decimales
  precio_antes int  check (precio_antes is null or precio_antes > precio), -- para mostrar oferta
  foto_amb     text,                       -- foto de ambiente (ruta en Storage)
  pausado      boolean not null default false,
  creado       timestamptz not null default now(),
  actualizado  timestamptz not null default now()
);

-- Una fila por producto + color (igual que el Excel). Productos sin color: una sola variante con color = ''.
create table variantes (
  id          uuid primary key default gen_random_uuid(),
  producto_id text not null references productos(id) on delete cascade,
  color       text not null default '',
  hex         text,                        -- color del circulito
  stock       int  not null default 0 check (stock >= 0),
  foto        text,                        -- foto de ese color (ruta en Storage)
  foto_aprobada boolean not null default false,
  orden       int  not null default 0,
  unique (producto_id, color)
);

-- ───────────── Envíos ─────────────
create table zonas (
  id      text primary key,                -- 'anisacate'
  nombre  text not null,
  costo   int  not null default 0,          -- 0 = gratis (cerca); 2000 = más de 15 km
  demora  text not null default '',
  propia  boolean not null default true,    -- reparto propio (true) o encomienda (false)
  activa  boolean not null default true,
  orden   int not null default 0
);

insert into zonas (id,nombre,costo,demora,propia,orden) values
 ('anisacate','Anisacate',0,'Mañana',true,1),
 ('alta-gracia','Alta Gracia',0,'En 1 a 2 días',true,2),
 ('la-quintana','La Quintana',2000,'En 1 a 2 días',true,3),
 ('despenaderos','Despeñaderos',2000,'En 2 días',true,4),
 ('otra','Otra localidad (encomienda)',9500,'En 3 a 6 días',false,5);  -- precio de ejemplo, a definir

-- ───────────── Pedidos ─────────────
create sequence pedido_numero start 1001;

create table pedidos (
  id        uuid primary key default gen_random_uuid(),
  numero    int  not null unique default nextval('pedido_numero'),
  canal     text not null check (canal in ('web','local')),
  cliente   text,
  telefono  text,
  zona_id   text references zonas(id),
  direccion text,
  pago      text not null check (pago in ('mp','transferencia','efectivo','tarjeta')),
  subtotal  int  not null,
  envio     int  not null default 0,
  total     int  not null,
  estado    text not null default 'nuevo'
            check (estado in ('nuevo','pagado','preparando','en_camino','entregado','cancelado')),
  mp_preference_id text,                    -- Mercado Pago
  mp_payment_id    text,
  creado    timestamptz not null default now()
);

create table pedido_items (
  id          uuid primary key default gen_random_uuid(),
  pedido_id   uuid not null references pedidos(id) on delete cascade,
  variante_id uuid not null references variantes(id),
  nombre      text not null,                -- copia del nombre al momento de la compra
  color       text not null default '',
  cantidad    int  not null check (cantidad > 0),
  precio      int  not null                 -- precio unitario al momento de la compra
);

-- ───────────── Movimientos de stock (historial) ─────────────
create table movimientos (
  id          uuid primary key default gen_random_uuid(),
  variante_id uuid not null references variantes(id),
  cambio      int  not null,                -- negativo = sale, positivo = entra
  motivo      text not null check (motivo in ('venta_web','venta_local','ingreso','ajuste','cancelacion')),
  pedido_id   uuid references pedidos(id),
  nota        text,
  usuario     uuid,                         -- auth.uid() del dueño que lo hizo
  creado      timestamptz not null default now()
);

-- Único lugar donde cambia el stock: bloquea la fila, valida que alcance y deja el movimiento.
create or replace function mover_stock(p_variante uuid, p_cambio int, p_motivo text,
                                       p_pedido uuid default null, p_nota text default null)
returns int language plpgsql security definer set search_path = public as $$
declare nuevo int;
begin
  if not (es_dueno() or coalesce(auth.role(),'') = 'service_role') then
    raise exception 'No autorizado';
  end if;
  update variantes set stock = stock + p_cambio
   where id = p_variante and stock + p_cambio >= 0
   returning stock into nuevo;
  if nuevo is null then
    raise exception 'Sin stock suficiente para la variante %', p_variante;
  end if;
  insert into movimientos (variante_id,cambio,motivo,pedido_id,nota,usuario)
  values (p_variante,p_cambio,p_motivo,p_pedido,p_nota,auth.uid());
  return nuevo;
end $$;

-- ───────────── Dueños (acceso al panel) ─────────────
-- Se crean los usuarios en Supabase Auth y se agregan acá a mano.
create table duenos (user_id uuid primary key references auth.users(id) on delete cascade, nombre text);

create or replace function es_dueno() returns boolean language sql stable security definer
set search_path = public as $$ select exists (select 1 from duenos where user_id = auth.uid()) $$;

-- ───────────── Seguridad (RLS) ─────────────
-- Clientes (anónimos): solo leen catálogo y zonas activas. Pedidos web se crean desde una función
-- del servidor (Vercel) con la service key, nunca directo desde el navegador.
alter table categorias   enable row level security;
alter table productos    enable row level security;
alter table variantes    enable row level security;
alter table zonas        enable row level security;
alter table pedidos      enable row level security;
alter table pedido_items enable row level security;
alter table movimientos  enable row level security;
alter table duenos       enable row level security;

create policy "catalogo publico"  on categorias for select using (true);
create policy "productos activos" on productos  for select using (not pausado or es_dueno());
create policy "variantes publicas" on variantes for select using (true);
create policy "zonas activas"     on zonas      for select using (activa or es_dueno());

create policy "duenos categorias" on categorias   for all using (es_dueno()) with check (es_dueno());
create policy "duenos productos"  on productos    for all using (es_dueno()) with check (es_dueno());
create policy "duenos variantes"  on variantes    for all using (es_dueno()) with check (es_dueno());
create policy "duenos zonas"      on zonas        for all using (es_dueno()) with check (es_dueno());
create policy "duenos pedidos"    on pedidos      for all using (es_dueno()) with check (es_dueno());
create policy "duenos items"      on pedido_items for all using (es_dueno()) with check (es_dueno());
create policy "duenos movs"       on movimientos  for select using (es_dueno());
create policy "duenos ven duenos" on duenos       for select using (es_dueno());

-- mover_stock solo para dueños (panel) y el servidor (service role)
revoke execute on function mover_stock(uuid,int,text,uuid,text) from public, anon;
grant  execute on function mover_stock(uuid,int,text,uuid,text) to authenticated;

create index on variantes (producto_id);
create index on pedidos (creado desc);
create index on movimientos (variante_id, creado desc);
