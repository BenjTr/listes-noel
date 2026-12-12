-- Migration 005 : « Depuis votre dernière visite » (qui a pris quoi).
-- Pour une base où schema.sql et les migrations 001 à 004 ont DÉJÀ été
-- exécutés. À coller dans Supabase > SQL Editor, puis "Run". Peut être relancé
-- sans dégât. Additive : aucune fonction existante n'est modifiée.

begin;

alter table public.reservations
  add column if not exists created_at timestamptz not null default now();
alter table public.extra_gifts
  add column if not exists created_at timestamptz not null default now();

-- Activité récente des AUTRES, jamais sur ma liste ni pour moi :
-- même secret que visible_reservations() ; auteur masqué si anonyme.
create or replace function public.recent_activity(since timestamptz)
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

commit;
