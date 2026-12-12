-- Test de la règle de secret : le propriétaire d'une liste ne voit
-- JAMAIS les réservations sur ses propres cadeaux, ni les cadeaux hors
-- liste prévus pour lui.
--
-- À coller dans Supabase > SQL Editor, puis "Run".
-- Tout se passe dans une transaction annulée à la fin (ROLLBACK) :
-- les utilisateurs de test et leurs données ne sont jamais conservés.
-- Résultat attendu : la dernière requête affiche "TOUS LES TESTS RLS SONT OK".
-- En cas d'échec, une erreur "ECHEC : ..." s'affiche.

begin;

-- Trois utilisateurs fictifs : A (propriétaire de la liste), B et C (de la famille).
insert into auth.users (id, instance_id, aud, role, email)
values
  ('aaaaaaaa-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'test-a@example.invalid'),
  ('bbbbbbbb-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'test-b@example.invalid'),
  ('cccccccc-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'test-c@example.invalid');
-- (le trigger crée les profils automatiquement)

-- ---- On agit en tant que A : A ajoute un cadeau à sa liste ----
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);

insert into public.items (title) values ('Cadeau test RLS');

-- ---- En tant que B : B réserve le cadeau de A ----
select set_config('request.jwt.claims',
  '{"sub":"bbbbbbbb-0000-4000-8000-000000000002","role":"authenticated"}', true);

insert into public.reservations (item_id)
select id from public.items where owner_id = 'aaaaaaaa-0000-4000-8000-000000000001';

do $$
begin
  if (select count(*) from public.reservations r
      join public.items i on i.id = r.item_id
      where i.owner_id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 1 then
    raise exception 'ECHEC : B devrait voir sa réservation sur le cadeau de A';
  end if;
end $$;

-- ---- En tant que A : A ne doit RIEN voir ----
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);

do $$
begin
  -- lecture directe
  if (select count(*) from public.reservations) <> 0 then
    raise exception 'ECHEC : A voit des réservations sur ses propres cadeaux';
  end if;
  -- lecture via jointure depuis ses cadeaux
  if (select count(r.item_id) from public.items i
      left join public.reservations r on r.item_id = i.id
      where i.owner_id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 0 then
    raise exception 'ECHEC : A voit une réservation via une jointure';
  end if;
end $$;

-- A ne peut pas réserver son propre cadeau (erreur RLS, pas "déjà réservé")
do $$
begin
  insert into public.reservations (item_id)
  select id from public.items where owner_id = 'aaaaaaaa-0000-4000-8000-000000000001';
  raise exception 'ECHEC : A a pu réserver son propre cadeau';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- A ne peut pas supprimer la réservation de B
delete from public.reservations;

-- ---- En tant que B : la réservation existe toujours ----
select set_config('request.jwt.claims',
  '{"sub":"bbbbbbbb-0000-4000-8000-000000000002","role":"authenticated"}', true);

do $$
begin
  if (select count(*) from public.reservations
      where reserved_by = 'bbbbbbbb-0000-4000-8000-000000000002') <> 1 then
    raise exception 'ECHEC : A a pu supprimer la réservation de B';
  end if;
end $$;

-- ===============================================================
-- Cadeaux hors liste (extra_gifts)
-- ===============================================================

-- ---- En tant que B : B prévoit un cadeau hors liste pour A ----
insert into public.extra_gifts (recipient_id, note)
values ('aaaaaaaa-0000-4000-8000-000000000001', 'Surprise test de B pour A');

do $$
begin
  if (select count(*) from public.extra_gifts
      where recipient_id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 1 then
    raise exception 'ECHEC : B devrait voir son cadeau hors liste pour A';
  end if;
end $$;

-- ---- En tant que C : C prévoit un cadeau hors liste pour B ----
select set_config('request.jwt.claims',
  '{"sub":"cccccccc-0000-4000-8000-000000000003","role":"authenticated"}', true);

insert into public.extra_gifts (recipient_id, note)
values ('bbbbbbbb-0000-4000-8000-000000000002', 'Surprise test de C pour B');

do $$
begin
  -- C voit le cadeau de B pour A (tout le monde sauf le destinataire)
  if (select count(*) from public.extra_gifts
      where recipient_id = 'aaaaaaaa-0000-4000-8000-000000000001'
        and author_id = 'bbbbbbbb-0000-4000-8000-000000000002') <> 1 then
    raise exception 'ECHEC : C devrait voir le cadeau hors liste de B pour A';
  end if;
end $$;

-- ---- En tant que A : A ne doit RIEN voir de ce qui est prévu pour lui ----
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);

do $$
begin
  -- lecture directe
  if (select count(*) from public.extra_gifts
      where recipient_id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 0 then
    raise exception 'ECHEC : A voit un cadeau hors liste prévu pour lui';
  end if;
  -- lecture via jointure depuis son profil
  if (select count(g.id) from public.profiles p
      left join public.extra_gifts g on g.recipient_id = p.id
      where p.id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 0 then
    raise exception 'ECHEC : A voit un cadeau hors liste via une jointure';
  end if;
  -- A voit bien le cadeau de C pour B
  if (select count(*) from public.extra_gifts
      where recipient_id = 'bbbbbbbb-0000-4000-8000-000000000002') <> 1 then
    raise exception 'ECHEC : A devrait voir le cadeau hors liste de C pour B';
  end if;
end $$;

-- A ne peut pas déclarer un cadeau hors liste pour lui-même
do $$
begin
  insert into public.extra_gifts (recipient_id)
  values ('aaaaaaaa-0000-4000-8000-000000000001');
  raise exception 'ECHEC : A a pu déclarer un cadeau hors liste pour lui-même';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- A ne peut pas déclarer un cadeau hors liste au nom de C
do $$
begin
  insert into public.extra_gifts (recipient_id, author_id)
  values ('bbbbbbbb-0000-4000-8000-000000000002', 'cccccccc-0000-4000-8000-000000000003');
  raise exception 'ECHEC : A a pu déclarer un cadeau hors liste au nom de C';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- A ne peut ni modifier ni supprimer le cadeau hors liste de C (0 ligne touchée)
update public.extra_gifts set note = 'modifié par A';
delete from public.extra_gifts;

-- ---- En tant que C : son cadeau hors liste est intact ----
select set_config('request.jwt.claims',
  '{"sub":"cccccccc-0000-4000-8000-000000000003","role":"authenticated"}', true);

do $$
begin
  if (select count(*) from public.extra_gifts
      where author_id = 'cccccccc-0000-4000-8000-000000000003'
        and note = 'Surprise test de C pour B') <> 1 then
    raise exception 'ECHEC : A a pu modifier ou supprimer le cadeau hors liste de C';
  end if;
end $$;

-- ---- En tant que B : B ne voit pas le cadeau de C pour lui ----
select set_config('request.jwt.claims',
  '{"sub":"bbbbbbbb-0000-4000-8000-000000000002","role":"authenticated"}', true);

do $$
begin
  if (select count(*) from public.extra_gifts
      where recipient_id = 'bbbbbbbb-0000-4000-8000-000000000002') <> 0 then
    raise exception 'ECHEC : B voit un cadeau hors liste prévu pour lui';
  end if;
end $$;

rollback;

-- On n'arrive ici que si aucune vérification n'a échoué.
select 'TOUS LES TESTS RLS SONT OK' as resultat;
