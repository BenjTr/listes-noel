-- Migration 008 : cadeau commun. Sur une idée déjà réservée, les autres
-- Membres (jamais le propriétaire) peuvent « Participer ».
-- Pour une base où schema.sql et les migrations 001 à 007 ont DÉJÀ été
-- exécutés. Peut être relancé sans dégât. Additive : nouvelle table, nouvelle
-- fonction ; reservations est inchangée.

begin;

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

commit;
