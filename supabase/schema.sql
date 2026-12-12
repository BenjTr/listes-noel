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
  price_eur numeric(8,2) check (price_eur is null or price_eur >= 0),   -- prix estimé (REQ-31)
  category text check (category is null or category in (                -- catégorie (REQ-32)
    'Livres', 'Mangas & BD', 'Lego', 'Jeux de société', 'Jeux vidéo',
    'Vêtements & accessoires', 'Sport & plein air', 'Sorties & expériences',
    'Maison & tech', 'Cuisine', 'Loisirs créatifs', 'Beauté & bien-être', 'Autre'
  )),
  image_path text check (image_path is null or char_length(image_path) <= 200),  -- photo (bucket item-images)
  image_url text check (image_url is null or (image_url like 'https://%' and char_length(image_url) <= 1000)),  -- image du lien (fonction link-image)
  created_at timestamptz not null default now()
);

-- Une seule réservation par cadeau : item_id est la clé primaire.
create table public.reservations (
  item_id bigint primary key references public.items (id) on delete cascade,
  reserved_by uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  anonymous boolean not null default false,   -- Réservation anonyme (REQ-33, REQ-34)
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
-- Profils (prénoms) et e-mails autorisés, saisis par l'Organisateur
-- dans SQL Editor (voir README). Une ligne dans profiles = un Profil
-- réclamé par un compte ; il n'y a plus de profil créé automatiquement.
-- ---------------------------------------------------------------

create table public.family_members (
  id bigint generated always as identity primary key,
  display_name text not null unique check (char_length(display_name) between 1 and 50),
  claimed_by uuid unique references auth.users (id) on delete set null
);

create table public.allowed_emails (
  email text primary key
);

-- Refuse la création d'un compte dont l'e-mail n'est pas autorisé (REQ-25).
create function public.check_allowed_email()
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

create trigger on_auth_user_check_email
  before insert on auth.users
  for each row execute function public.check_allowed_email();

-- Le compte connecté a-t-il réclamé un Profil ? (security definer :
-- évite la récursion de la RLS de profiles)
create function public.is_member()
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

-- Réclamer un Profil (REQ-20 à REQ-22) : une seule fois par compte,
-- un prénom déjà réclamé est refusé.
create function public.claim_member(member_id bigint)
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
-- Droits : rien pour les visiteurs non connectés (anon).
-- Pas d'UPDATE sur les réservations, pas d'écriture sur profiles
-- depuis le site (le propriétaire du projet les modifie dans le dashboard).
-- ---------------------------------------------------------------

revoke all on public.profiles, public.items, public.reservations, public.extra_gifts from anon;
revoke all on public.profiles, public.items, public.reservations, public.extra_gifts from authenticated;
grant select on public.profiles to authenticated;
grant select, insert, update, delete on public.items to authenticated;
-- reservations : pas de lecture directe (sauf item_id de mes Réservations, pour
-- « Annuler ») ; le site lit par public.visible_reservations().
grant insert, delete on public.reservations to authenticated;
grant select (item_id) on public.reservations to authenticated;
grant select, insert, delete on public.extra_gifts to authenticated;
grant update (note) on public.extra_gifts to authenticated;   -- seule la note est modifiable
-- Prénoms : seulement id + prénom des Profils libres. E-mails autorisés : rien.
revoke all on public.family_members, public.allowed_emails from anon, authenticated;
grant select (id, display_name) on public.family_members to authenticated;

-- ---------------------------------------------------------------
-- RLS : activée sur toutes les tables
-- ---------------------------------------------------------------

alter table public.profiles enable row level security;
alter table public.items enable row level security;
alter table public.reservations enable row level security;
alter table public.extra_gifts enable row level security;
alter table public.family_members enable row level security;
alter table public.allowed_emails enable row level security;   -- aucune politique : rien n'est lisible

-- family_members : un membre connecté ne voit que les Profils libres
create policy "family_members_select_unclaimed" on public.family_members
  for select to authenticated
  using (claimed_by is null);

-- REQ-23 : sans Profil réclamé, aucune lecture ni ajout (is_member()).

-- profiles : lecture par tout membre (compte avec Profil)
create policy "profiles_select" on public.profiles
  for select to authenticated using ((select public.is_member()));

-- items : lecture par tous, écriture par le propriétaire uniquement
create policy "items_select" on public.items
  for select to authenticated using ((select public.is_member()));

create policy "items_insert_own" on public.items
  for insert to authenticated
  with check ((select public.is_member()) and owner_id = (select auth.uid()));

create policy "items_update_own" on public.items
  for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));   -- impossible de "donner" un cadeau à quelqu'un d'autre

create policy "items_delete_own" on public.items
  for delete to authenticated
  using (owner_id = (select auth.uid()));

-- reservations : LE point important.
-- Pas de lecture directe (droit select limité à item_id, et à mes propres
-- Réservations) : le site passe par visible_reservations(), qui renvoie les
-- Réservations seulement si le cadeau n'est PAS à moi, et masque le nom de
-- l'auteur d'une Réservation anonyme (REQ-34). Aucune jointure / embed
-- PostgREST (items -> reservations) ne peut donc rien révéler au propriétaire.
-- Ne créez pas de VUE sur reservations : une vue contourne la RLS par défaut.
create policy "reservations_select_own" on public.reservations
  for select to authenticated
  using (reserved_by = (select auth.uid()));

create function public.visible_reservations()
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

-- Activité récente des AUTRES, jamais sur ma liste ni pour moi :
-- même secret que visible_reservations() ; auteur masqué si anonyme.
create function public.recent_activity(since timestamptz)
returns table (kind text, created_at timestamptz, actor_id uuid, recipient_id uuid, item_title text)
language sql
stable
security definer
set search_path = ''
as $$
  select * from (
    select 'reservation'::text, r.created_at,
           case when r.anonymous then null else r.reserved_by end,
           i.owner_id, i.title
    from public.reservations r
    join public.items i on i.id = r.item_id
    where r.created_at > since
      and i.owner_id <> auth.uid()
      and r.reserved_by <> auth.uid()
    union all
    select 'extra', e.created_at, e.author_id, e.recipient_id, null
    from public.extra_gifts e
    where e.created_at > since
      and e.recipient_id <> auth.uid()
      and e.author_id <> auth.uid()
  ) a
  where public.is_member()
  order by 2 desc
  limit 50;
$$;

revoke execute on function public.recent_activity(timestamptz) from public, anon;
grant execute on function public.recent_activity(timestamptz) to authenticated;

-- Réserver : en mon nom, sur un cadeau qui n'est pas à moi.
-- (La vérification RLS a lieu avant la contrainte d'unicité : le propriétaire
-- reçoit une erreur RLS, jamais "déjà réservé", donc pas de fuite par erreur.)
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
  using ((select public.is_member()) and recipient_id <> (select auth.uid()));

-- Déclarer : en mon nom, pour quelqu'un d'autre que moi.
create policy "extra_gifts_insert_self_not_for_me" on public.extra_gifts
  for insert to authenticated
  with check (
    (select public.is_member())
    and author_id = (select auth.uid())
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

-- ---------------------------------------------------------------
-- Activité récente avec les idées ajoutées par les autres (migration 006).
-- ---------------------------------------------------------------

-- Comme recent_activity(), plus kind = 'item' : idée ajoutée par un autre
-- Membre (actor_id = recipient_id = son propriétaire). Jamais mes propres idées.
create or replace function public.recent_activity_v2(since timestamptz)
returns table (kind text, created_at timestamptz, actor_id uuid, recipient_id uuid, item_title text)
language sql
stable
security definer
set search_path = ''
as $$
  select * from (
    select * from public.recent_activity(since)
    union all
    select 'item', i.created_at, i.owner_id, i.owner_id, i.title
    from public.items i
    where i.created_at > since
      and i.owner_id <> auth.uid()
  ) a
  where public.is_member()
  order by 2 desc
  limit 50;
$$;

revoke execute on function public.recent_activity_v2(timestamptz) from public, anon;
grant execute on function public.recent_activity_v2(timestamptz) to authenticated;

-- ---------------------------------------------------------------
-- Cadeau commun : participations (migration 008).
-- ---------------------------------------------------------------

create table if not exists public.contributions (
  item_id bigint not null references public.items (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  anonymous boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (item_id, user_id)
);
create index if not exists contributions_user_id_idx on public.contributions (user_id);

-- Même secret que reservations : pas de lecture directe (sauf item_id de MES
-- Participations, pour « Me retirer »), lecture par visible_contributions().
-- Ne créez pas de VUE sur contributions : une vue contourne la RLS par défaut.
revoke all on public.contributions from anon, authenticated;
grant insert, delete on public.contributions to authenticated;
grant select (item_id) on public.contributions to authenticated;

alter table public.contributions enable row level security;

drop policy if exists "contributions_select_own" on public.contributions;
create policy "contributions_select_own" on public.contributions
  for select to authenticated
  using (user_id = (select auth.uid()));

-- Participer : en mon nom, sur une idée qui n'est pas à moi, déjà réservée
-- par quelqu'un d'autre que moi. visible_reservations() ne renvoie jamais
-- les idées du propriétaire : celui-ci reçoit une erreur RLS, sans rien apprendre.
drop policy if exists "contributions_insert_self_reserved_by_other" on public.contributions;
create policy "contributions_insert_self_reserved_by_other" on public.contributions
  for insert to authenticated
  with check (
    (select public.is_member())
    and user_id = (select auth.uid())
    and exists (
      select 1 from public.visible_reservations() v
      where v.item_id = contributions.item_id
        and v.reserved_by is distinct from (select auth.uid())
    )
  );

drop policy if exists "contributions_delete_own" on public.contributions;
create policy "contributions_delete_own" on public.contributions
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- Lecture par le site : jamais sur mes propres idées ; nom masqué si anonyme.
create or replace function public.visible_contributions()
returns table (item_id bigint, user_id uuid, anonymous boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select c.item_id,
         case when c.anonymous and c.user_id <> auth.uid() then null else c.user_id end,
         c.anonymous
  from public.contributions c
  join public.items i on i.id = c.item_id
  where public.is_member()
    and i.owner_id <> auth.uid()
  order by c.created_at;
$$;

revoke execute on function public.visible_contributions() from public, anon;
grant execute on function public.visible_contributions() to authenticated;

-- ---------------------------------------------------------------
-- Photos des idées : bucket item-images (migration 009).
-- ---------------------------------------------------------------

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
