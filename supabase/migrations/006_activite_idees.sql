-- Migration 006 : « Depuis votre dernière visite » montre aussi les idées
-- ajoutées par les autres. Pour une base où schema.sql et les migrations 001 à
-- 005 ont DÉJÀ été exécutés. À coller dans Supabase > SQL Editor, puis "Run".
-- Peut être relancé sans dégât. Additive : recent_activity() reste telle quelle
-- (le site déjà en ligne l'appelle) ; le nouveau site appelle recent_activity_v2().

begin;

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

commit;
