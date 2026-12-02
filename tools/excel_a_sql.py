"""Genera supabase/seed-productos.sql a partir del Excel de productos (hoja "Productos").
Uso: python3 tools/excel_a_sql.py "El Valle - productos para la web.xlsx" supabase/seed-productos.sql
Productos sin precio, sin stock o con stock por color sin completar se cargan PAUSADOS (no se ven en la tienda)."""
import sys,re,unicodedata,openpyxl
src,out=sys.argv[1],sys.argv[2]
ws=openpyxl.load_workbook(src,data_only=True)['Productos']
CATS=[('ropa-blanca','Ropa blanca y cortinas'),('bazar','Bazar y cocina'),('mates-termos','Mates, termos y botellas'),('electro','Electrodomésticos'),
 ('tecnologia','Tecnología y electrónica'),('juguetes','Juguetes'),('cuidado-personal','Cuidado personal'),('hogar','Hogar y organización'),('deportes','Deportes y aire libre')]
CID={n:i for i,n in CATS}
HEX={'blanco':'#F4F1EA','negro':'#2B2725','gris':'#9A9893','gris oscuro':'#55524E','beige':'#D9C6A5','marrón':'#7A4B2A','rojo':'#B3261E','rosa':'#E8A0B4',
 'rosa claro':'#F4CCD6','durazno':'#F2B48C','salmón':'#F08C72','violeta':'#7B5BA6','lila':'#B9A3D6','azul':'#2F5D9E','celeste':'#8CC3E8','turquesa':'#2BB3B1',
 'verde':'#4E8A4A','verde claro':'#9CCB8C','verde lima':'#B5D334','verde militar':'#5B5F3A','madera':'#A0703F','terracota':'#B8461F'}
def q(v): return 'null' if v is None or v=='' else "'"+str(v).replace("'","''")+"'"
def slug(s):
    s=unicodedata.normalize('NFD',s.lower());s=''.join(c for c in s if unicodedata.category(c)!='Mn')
    return re.sub(r'[^a-z0-9]+','-',s).strip('-')
prods={};order=[]
for r in ws.iter_rows(min_row=2,values_only=True):
    cat,nombre,color,stock,precio,desc,pid=r[:7]
    if not nombre: continue
    pid=pid or slug(nombre)
    if pid not in prods:
        prods[pid]=dict(cat=CID[cat],nombre=nombre,precio=precio,desc=desc or '',vars=[]);order.append(pid)
    prods[pid]['vars'].append((color or '',stock))
L=['-- Generado por tools/excel_a_sql.py desde el Excel de productos. Se puede correr más de una vez:',
   '-- borra y vuelve a crear el catálogo (solo si todavía no hay pedidos).','begin;',
   "do $$ begin if exists (select 1 from pedido_items) then raise exception 'Ya hay pedidos: no se puede recargar el catálogo desde el Excel'; end if; end $$;",
   'delete from movimientos; delete from variantes; delete from productos; delete from categorias;']
for i,(cid,n) in enumerate(CATS,1): L.append(f"insert into categorias (id,nombre,orden) values ({q(cid)},{q(n)},{i});")
pausados=[]
for pid in order:
    p=prods[pid];faltan=[]
    if not isinstance(p['precio'],(int,float)): faltan.append('precio')
    if any(s is None for _,s in p['vars']): faltan.append('stock')
    elif sum(s for _,s in p['vars'])==0: faltan.append('sin stock')
    paus=bool(faltan)
    if paus: pausados.append((p['nombre'],', '.join(faltan)))
    precio=int(p['precio']) if isinstance(p['precio'],(int,float)) else 0
    L.append(f"insert into productos (id,nombre,categoria_id,descripcion,precio,pausado) values ({q(pid)},{q(p['nombre'])},{q(p['cat'])},{q(p['desc']) if p['desc'] else "''"},{precio},{'true' if paus else 'false'});")
    for k,(c,s) in enumerate(p['vars']):
        L.append(f"insert into variantes (producto_id,color,hex,stock,orden) values ({q(pid)},{q(c) if c else "''"},{q(HEX.get(c.lower()) if c else None)},{int(s or 0)},{k});")
L.append('commit;')
open(out,'w').write('\n'.join(L)+'\n')
print(f'{len(order)} productos, {sum(len(p["vars"]) for p in prods.values())} variantes, {len(pausados)} pausados')
for n,f in pausados: print('  pausado:',n,'—',f)
