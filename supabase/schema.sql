-- Liste de Noël familiale : schéma + sécurité (RLS)
-- À exécuter une fois dans Supabase > SQL Editor.

-- ---------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 50)
);

create table public.items (
  id bigint generated always as identity primary key,
  owner_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  title text not null check (char_length(title) between 1 and 200),
  url text check (url is null or url ~* '^https?://'),
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now()
);

-- Une seule réservation par cadeau : item_id est la clé primaire.
create table public.reservations (
  item_id bigint primary key references public.items (id) on delete cascade,
  reserved_by uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now()
);

-- Cadeau hors liste : un membre (author) prévoit pour un autre (recipient)
-- un cadeau surprise qui n'est pas sur sa liste. Pas de limite de nombre.
create table public.extra_gifts (
  id bigint generated always as identity primary key,
  recipient_id uuid not null references public.profiles (id) on delete cascade,
  author_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now(),
  check (recipient_id <> author_id)
);

create index items_owner_id_idx on public.items (owner_id);
create index reservations_reserved_by_idx on public.reservations (reserved_by);
create index extra_gifts_recipient_id_idx on public.extra_gifts (recipient_id);
create index extra_gifts_author_id_idx on public.extra_gifts (author_id);

-- ---------------------------------------------------------------
-- Profil créé automatiquement à la création d'un compte.
-- Nom affiché par défaut = partie de l'e-mail avant le @ ;
-- à corriger ensuite dans Table Editor > profiles.
-- ---------------------------------------------------------------

create function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data ->> 'display_name', ''), split_part(new.email, '@', 1))
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------
-- Droits : rien pour les visiteurs non connectés (anon).
-- Pas d'UPDATE sur les réservations, pas d'écriture sur profiles
-- depuis le site (le propriétaire du projet les modifie dans le dashboard).
-- ---------------------------------------------------------------

revoke all on public.profiles, public.items, public.reservations, public.extra_gifts from anon;
revoke all on public.profiles, public.items, public.reservations, public.extra_gifts from authenticated;
grant select on public.profiles to authenticated;
grant select, insert, update, delete on public.items to authenticated;
grant select, insert, delete on public.reservations to authenticated;
grant select, insert, delete on public.extra_gifts to authenticated;
grant update (note) on public.extra_gifts to authenticated;   -- seule la note est modifiable

-- ---------------------------------------------------------------
-- RLS : activée sur toutes les tables
-- ---------------------------------------------------------------

alter table public.profiles enable row level security;
alter table public.items enable row level security;
alter table public.reservations enable row level security;
alter table public.extra_gifts enable row level security;

-- profiles : lecture par tout utilisateur connecté
create policy "profiles_select" on public.profiles
  for select to authenticated using (true);

-- items : lecture par tous, écriture par le propriétaire uniquement
create policy "items_select" on public.items
  for select to authenticated using (true);

create policy "items_insert_own" on public.items
  for insert to authenticated
  with check (owner_id = (select auth.uid()));

create policy "items_update_own" on public.items
  for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));   -- impossible de "donner" un cadeau à quelqu'un d'autre

create policy "items_delete_own" on public.items
  for delete to authenticated
  using (owner_id = (select auth.uid()));

-- reservations : LE point important.
-- Visible seulement si le cadeau n'est PAS à moi. La politique lit items,
-- dont les politiques ne lisent jamais reservations => pas de récursion.
-- Comme la RLS filtre la table elle-même, aucune jointure / embed PostgREST
-- (items -> reservations) ne peut révéler une réservation au propriétaire.
-- Ne créez pas de VUE sur reservations : une vue contourne la RLS par défaut.
create policy "reservations_select_not_my_items" on public.reservations
  for select to authenticated
  using (
    exists (
      select 1 from public.items i
      where i.id = reservations.item_id
        and i.owner_id <> (select auth.uid())
    )
  );

-- Réserver : en mon nom, sur un cadeau qui n'est pas à moi.
-- (La vérification RLS a lieu avant la contrainte d'unicité : le propriétaire
-- reçoit une erreur RLS, jamais "déjà réservé", donc pas de fuite par erreur.)
create policy "reservations_insert_self_not_my_items" on public.reservations
  for insert to authenticated
  with check (
    reserved_by = (select auth.uid())
    and exists (
      select 1 from public.items i
      where i.id = reservations.item_id
        and i.owner_id <> (select auth.uid())
    )
  );

-- Annuler : seulement ma propre réservation.
create policy "reservations_delete_own" on public.reservations
  for delete to authenticated
  using (reserved_by = (select auth.uid()));

-- extra_gifts (cadeaux hors liste) : même secret que les réservations.
-- Le destinataire ne voit JAMAIS ce qui est prévu pour lui, ni en lecture
-- directe ni par jointure (la RLS filtre la table elle-même).
-- Ne créez pas de VUE sur extra_gifts : une vue contourne la RLS par défaut.
create policy "extra_gifts_select_not_for_me" on public.extra_gifts
  for select to authenticated
  using (recipient_id <> (select auth.uid()));

-- Déclarer : en mon nom, pour quelqu'un d'autre que moi.
create policy "extra_gifts_insert_self_not_for_me" on public.extra_gifts
  for insert to authenticated
  with check (
    author_id = (select auth.uid())
    and recipient_id <> (select auth.uid())
  );

-- Modifier / annuler : seulement l'auteur.
create policy "extra_gifts_update_own" on public.extra_gifts
  for update to authenticated
  using (author_id = (select auth.uid()))
  with check (author_id = (select auth.uid()));

create policy "extra_gifts_delete_own" on public.extra_gifts
  for delete to authenticated
  using (author_id = (select auth.uid()));
