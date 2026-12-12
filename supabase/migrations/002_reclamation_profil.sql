-- Migration 002 : réclamation du Profil et E-mails autorisés
-- (REQ-19 à REQ-23, REQ-25).
-- Pour une base où supabase/schema.sql (ancienne version) et la migration 001
-- ont DÉJÀ été exécutés. À coller dans Supabase > SQL Editor, puis "Run".
-- Peut être relancé sans dégât. (Une nouvelle installation n'en a pas besoin :
-- schema.sql l'inclut.)
--
-- Après cette migration :
--   - une ligne dans profiles = un Profil réclamé par un compte ;
--   - les prénoms (family_members) et les e-mails autorisés (allowed_emails)
--     sont saisis par l'Organisateur dans SQL Editor (voir README) ;
--   - un compte sans Profil ne voit aucune Liste.

begin;

-- ---------------------------------------------------------------
-- 1. Plus de profil créé automatiquement à l'inscription
-- ---------------------------------------------------------------

drop trigger if exists on_auth_user_created on auth.users;
drop function if exists public.handle_new_user();

-- ---------------------------------------------------------------
-- 2. Profils (prénoms) créés à l'avance par l'Organisateur
-- ---------------------------------------------------------------

create table if not exists public.family_members (
  id bigint generated always as identity primary key,
  display_name text not null unique check (char_length(display_name) between 1 and 50),
  claimed_by uuid unique references auth.users (id) on delete set null
);

-- Les profils déjà existants deviennent des prénoms déjà réclamés.
insert into public.family_members (display_name, claimed_by)
select p.display_name, p.id from public.profiles p
on conflict do nothing;

-- Un membre connecté peut lire seulement id + prénom des Profils libres.
revoke all on public.family_members from anon, authenticated;
grant select (id, display_name) on public.family_members to authenticated;
alter table public.family_members enable row level security;

drop policy if exists "family_members_select_unclaimed" on public.family_members;
create policy "family_members_select_unclaimed" on public.family_members
  for select to authenticated
  using (claimed_by is null);

-- ---------------------------------------------------------------
-- 3. E-mails autorisés : invisibles depuis le site
-- ---------------------------------------------------------------

create table if not exists public.allowed_emails (
  email text primary key
);

revoke all on public.allowed_emails from anon, authenticated;
alter table public.allowed_emails enable row level security;   -- aucune politique : rien n'est lisible

-- Refuse la création d'un compte dont l'e-mail n'est pas autorisé (REQ-25).
create or replace function public.check_allowed_email()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.allowed_emails a
    where lower(a.email) = lower(new.email)
  ) then
    raise exception 'E-mail non autorisé';
  end if;
  return new;
end;
$$;

revoke execute on function public.check_allowed_email() from public, anon, authenticated;

drop trigger if exists on_auth_user_check_email on auth.users;
create trigger on_auth_user_check_email
  before insert on auth.users
  for each row execute function public.check_allowed_email();

-- ---------------------------------------------------------------
-- 4. Réclamer un Profil (REQ-20 à REQ-22)
-- ---------------------------------------------------------------

create or replace function public.is_member()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.profiles where id = auth.uid());
$$;

revoke execute on function public.is_member() from public, anon;
grant execute on function public.is_member() to authenticated;

create or replace function public.claim_member(member_id bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  member_name text;
begin
  if uid is null then
    raise exception 'Non connecté.' using errcode = '42501';
  end if;
  if exists (select 1 from public.profiles where id = uid) then
    raise exception 'Ce compte a déjà un profil.';
  end if;
  -- Mise à jour conditionnelle : verrouille la ligne, une seule réclamation gagne.
  update public.family_members
  set claimed_by = uid
  where id = member_id and claimed_by is null
  returning display_name into member_name;
  if member_name is null then
    raise exception 'Ce prénom n''est plus disponible.';
  end if;
  insert into public.profiles (id, display_name) values (uid, member_name);
end;
$$;

revoke execute on function public.claim_member(bigint) from public, anon;
grant execute on function public.claim_member(bigint) to authenticated;

-- ---------------------------------------------------------------
-- 5. Rien sans Profil (REQ-23) : lecture et ajout réservés aux membres
-- ---------------------------------------------------------------

drop policy if exists "profiles_select" on public.profiles;
create policy "profiles_select" on public.profiles
  for select to authenticated using ((select public.is_member()));

drop policy if exists "items_select" on public.items;
create policy "items_select" on public.items
  for select to authenticated using ((select public.is_member()));

drop policy if exists "items_insert_own" on public.items;
create policy "items_insert_own" on public.items
  for insert to authenticated
  with check ((select public.is_member()) and owner_id = (select auth.uid()));

drop policy if exists "reservations_select_not_my_items" on public.reservations;
create policy "reservations_select_not_my_items" on public.reservations
  for select to authenticated
  using (
    (select public.is_member())
    and exists (
      select 1 from public.items i
      where i.id = reservations.item_id
        and i.owner_id <> (select auth.uid())
    )
  );

drop policy if exists "reservations_insert_self_not_my_items" on public.reservations;
create policy "reservations_insert_self_not_my_items" on public.reservations
  for insert to authenticated
  with check (
    (select public.is_member())
    and reserved_by = (select auth.uid())
    and exists (
      select 1 from public.items i
      where i.id = reservations.item_id
        and i.owner_id <> (select auth.uid())
    )
  );

drop policy if exists "extra_gifts_select_not_for_me" on public.extra_gifts;
create policy "extra_gifts_select_not_for_me" on public.extra_gifts
  for select to authenticated
  using ((select public.is_member()) and recipient_id <> (select auth.uid()));

drop policy if exists "extra_gifts_insert_self_not_for_me" on public.extra_gifts;
create policy "extra_gifts_insert_self_not_for_me" on public.extra_gifts
  for insert to authenticated
  with check (
    (select public.is_member())
    and author_id = (select auth.uid())
    and recipient_id <> (select auth.uid())
  );

commit;
