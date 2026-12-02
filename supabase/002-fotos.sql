-- Fotos de productos en Supabase Storage (bucket público "fotos").
-- Correr una vez, después de schema.sql. Cualquiera puede VER las fotos; solo los dueños suben, cambian o borran.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos', 'fotos', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create policy "fotos: ver todos"      on storage.objects for select using (bucket_id = 'fotos');
create policy "fotos: duenos suben"   on storage.objects for insert to authenticated with check (bucket_id = 'fotos' and public.es_dueno());
create policy "fotos: duenos cambian" on storage.objects for update to authenticated using (bucket_id = 'fotos' and public.es_dueno());
create policy "fotos: duenos borran"  on storage.objects for delete to authenticated using (bucket_id = 'fotos' and public.es_dueno());
