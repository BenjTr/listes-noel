-- Migration 001 : cadeaux hors liste (REQ-10 à REQ-13).
-- Pour une base où supabase/schema.sql a DÉJÀ été exécuté.
-- À coller dans Supabase > SQL Editor, puis "Run". Peut être relancé sans dégât.
-- (Une nouvelle installation n'en a pas besoin : schema.sql l'inclut.)

begin;

-- Un membre (author) prévoit pour un autre (recipient) un cadeau surprise
-- qui n'est pas sur sa liste, avec une note facultative. Pas de limite de nombre.
create table if not exists public.extra_gifts (
  id bigint generated always as identity primary key,
  recipient_id uuid not null references public.profiles (id) on delete cascade,
  author_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now(),
  check (recipient_id <> author_id)
);

create index if not exists extra_gifts_recipient_id_idx on public.extra_gifts (recipient_id);
create index if not exists extra_gifts_author_id_idx on public.extra_gifts (author_id);

-- Droits : rien pour anon ; seule la note est modifiable (pas le destinataire).
revoke all on public.extra_gifts from anon;
revoke all on public.extra_gifts from authenticated;
grant select, insert, delete on public.extra_gifts to authenticated;
grant update (note) on public.extra_gifts to authenticated;

alter table public.extra_gifts enable row level security;

-- Secret : le destinataire ne voit JAMAIS les cadeaux hors liste prévus pour lui,
-- ni en lecture directe ni par jointure (la RLS filtre la table elle-même).
-- Ne créez pas de VUE sur extra_gifts : une vue contourne la RLS par défaut.
drop policy if exists "extra_gifts_select_not_for_me" on public.extra_gifts;
create policy "extra_gifts_select_not_for_me" on public.extra_gifts
  for select to authenticated
  using (recipient_id <> (select auth.uid()));

-- Déclarer : en mon nom, pour quelqu'un d'autre que moi.
drop policy if exists "extra_gifts_insert_self_not_for_me" on public.extra_gifts;
create policy "extra_gifts_insert_self_not_for_me" on public.extra_gifts
  for insert to authenticated
  with check (
    author_id = (select auth.uid())
    and recipient_id <> (select auth.uid())
  );

-- Modifier / annuler : seulement l'auteur.
drop policy if exists "extra_gifts_update_own" on public.extra_gifts;
create policy "extra_gifts_update_own" on public.extra_gifts
  for update to authenticated
  using (author_id = (select auth.uid()))
  with check (author_id = (select auth.uid()));

drop policy if exists "extra_gifts_delete_own" on public.extra_gifts;
create policy "extra_gifts_delete_own" on public.extra_gifts
  for delete to authenticated
  using (author_id = (select auth.uid()));

commit;
