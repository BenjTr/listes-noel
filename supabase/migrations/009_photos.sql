-- Migration 009 : photo facultative par idée.
-- Pour une base où schema.sql et les migrations 001 à 008 ont DÉJÀ été
-- exécutés. Peut être relancé sans dégât. Additive : nouvelle colonne
-- (nullable), nouveau bucket, nouvelles politiques.

begin;

alter table public.items
  add column if not exists image_path text
  check (image_path is null or char_length(image_path) <= 200);

-- Bucket public en lecture (URL publique) ; JPEG redimensionné par le site, 2 Mo max.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('item-images', 'item-images', true, 2097152, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Écriture seulement dans le dossier à mon nom (<auth.uid()>/…).
-- select est nécessaire à la suppression par l'API Storage.
drop policy if exists "item_images_select_own" on storage.objects;
create policy "item_images_select_own" on storage.objects
  for select to authenticated
  using (bucket_id = 'item-images' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "item_images_insert_own" on storage.objects;
create policy "item_images_insert_own" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'item-images' and (select public.is_member())
    and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "item_images_update_own" on storage.objects;
create policy "item_images_update_own" on storage.objects
  for update to authenticated
  using (bucket_id = 'item-images' and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'item-images' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "item_images_delete_own" on storage.objects;
create policy "item_images_delete_own" on storage.objects
  for delete to authenticated
  using (bucket_id = 'item-images' and (storage.foldername(name))[1] = (select auth.uid())::text);

commit;
