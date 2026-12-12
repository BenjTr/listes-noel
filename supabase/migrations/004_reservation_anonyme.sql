-- Migration 004 : Réservation anonyme (REQ-33, REQ-34).
-- Pour une base où supabase/schema.sql (ancienne version) et les migrations 001
-- à 003 ont DÉJÀ été exécutés. À coller dans Supabase > SQL Editor, puis "Run".
-- Peut être relancé sans dégât. (Une nouvelle installation n'en a pas besoin :
-- schema.sql l'inclut.)
--
-- Après cette migration, le site ne lit plus la table reservations directement :
-- il appelle public.visible_reservations(), qui applique le même filtre que
-- l'ancienne politique (membre, pas sur mes propres Idées) et renvoie
-- reserved_by = null pour une Réservation anonyme d'un autre Membre.

begin;

alter table public.reservations
  add column if not exists anonymous boolean not null default false;

-- Plus de lecture directe : reserved_by d'une Réservation anonyme fuiterait.
-- Seule exception : item_id de MES Réservations, nécessaire pour que
-- « Annuler » (DELETE ... WHERE item_id = ...) trouve la ligne.
revoke select on public.reservations from authenticated;
grant select (item_id) on public.reservations to authenticated;

drop policy if exists "reservations_select_not_my_items" on public.reservations;
drop policy if exists "reservations_select_own" on public.reservations;
create policy "reservations_select_own" on public.reservations
  for select to authenticated
  using (reserved_by = (select auth.uid()));

-- Lecture des Réservations par le site : même filtre que l'ancienne politique
-- de lecture (is_member(), pas sur mes propres Idées) ; nom masqué si anonyme.
create or replace function public.visible_reservations()
returns table (item_id bigint, reserved_by uuid, anonymous boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select r.item_id,
         case when r.anonymous and r.reserved_by <> auth.uid() then null else r.reserved_by end,
         r.anonymous
  from public.reservations r
  join public.items i on i.id = r.item_id
  where public.is_member()
    and i.owner_id <> auth.uid();
$$;

revoke execute on function public.visible_reservations() from public, anon;
grant execute on function public.visible_reservations() to authenticated;

-- Insert et delete inchangés : la politique d'ajout ne contraint pas
-- anonymous, et le droit insert (par table) couvre la nouvelle colonne.

commit;
