-- Test de la règle de secret : le propriétaire d'une liste ne voit
-- JAMAIS les réservations sur ses propres cadeaux.
--
-- À coller dans Supabase > SQL Editor, puis "Run".
-- Tout se passe dans une transaction annulée à la fin (ROLLBACK) :
-- les deux utilisateurs de test et leurs données ne sont jamais conservés.
-- Résultat attendu : la dernière requête affiche "TOUS LES TESTS RLS SONT OK".
-- En cas d'échec, une erreur "ECHEC : ..." s'affiche.

begin;

-- Deux utilisateurs fictifs : A (propriétaire de la liste) et B (de la famille).
insert into auth.users (id, instance_id, aud, role, email)
values
  ('aaaaaaaa-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'test-a@example.invalid'),
  ('bbbbbbbb-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'test-b@example.invalid');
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

rollback;

-- On n'arrive ici que si aucune vérification n'a échoué.
select 'TOUS LES TESTS RLS SONT OK' as resultat;
