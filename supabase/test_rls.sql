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

-- E-mails autorisés et prénoms fictifs (dans la transaction, donc annulés).
insert into public.allowed_emails (email)
values ('test-a@example.invalid'), ('test-b@example.invalid'),
       ('test-c@example.invalid'), ('test-d@example.invalid');
insert into public.family_members (display_name)
values ('Test RLS A'), ('Test RLS B'), ('Test RLS C'), ('Test RLS D'), ('Test RLS E');

-- Un e-mail absent des E-mails autorisés ne peut pas créer de compte (REQ-25).
do $$
begin
  insert into auth.users (id, instance_id, aud, role, email)
  values ('eeeeeeee-0000-4000-8000-000000000005', '00000000-0000-0000-0000-000000000000',
          'authenticated', 'authenticated', 'test-x@example.invalid');
  raise exception 'ECHEC : un e-mail non autorisé a pu créer un compte';
exception
  when raise_exception then
    if sqlerrm not like 'E-mail non autoris%' then raise; end if;  -- attendu : refus
end $$;

-- Quatre utilisateurs fictifs : A (propriétaire de la liste), B et C (de la
-- famille), D (compte sans Profil). L'e-mail autorisé est comparé sans casse.
insert into auth.users (id, instance_id, aud, role, email)
values
  ('aaaaaaaa-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'test-a@example.invalid'),
  ('bbbbbbbb-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'test-b@example.invalid'),
  ('cccccccc-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'test-c@example.invalid'),
  ('dddddddd-0000-4000-8000-000000000004', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'Test-D@Example.invalid');

-- Identifiant du prénom de B, gardé pour tester une réclamation refusée
-- (un prénom réclamé n'est plus lisible depuis le site).
select set_config('test.member_b',
  (select id::text from public.family_members where display_name = 'Test RLS B'), true);

set local role authenticated;

-- ---- A, B et C réclament chacun leur Profil ----
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);
select public.claim_member((select id from public.family_members where display_name = 'Test RLS A'));

select set_config('request.jwt.claims',
  '{"sub":"bbbbbbbb-0000-4000-8000-000000000002","role":"authenticated"}', true);
select public.claim_member((select id from public.family_members where display_name = 'Test RLS B'));

select set_config('request.jwt.claims',
  '{"sub":"cccccccc-0000-4000-8000-000000000003","role":"authenticated"}', true);
select public.claim_member((select id from public.family_members where display_name = 'Test RLS C'));

-- ---- On agit en tant que A : A ajoute un cadeau à sa liste ----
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
  if (select count(*) from public.visible_reservations() r
      join public.items i on i.id = r.item_id
      where i.owner_id = 'aaaaaaaa-0000-4000-8000-000000000001'
        and r.reserved_by = 'bbbbbbbb-0000-4000-8000-000000000002') <> 1 then
    raise exception 'ECHEC : B devrait voir sa réservation sur le cadeau de A';
  end if;
end $$;

-- ---- En tant que A : A ne doit RIEN voir ----
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);

do $$
begin
  -- lecture par la fonction du site
  -- la base réelle a d'autres données : on ne compte que les idées de A
  if (select count(*) from public.visible_reservations() r
      join public.items i on i.id = r.item_id where i.owner_id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 0 then
    raise exception 'ECHEC : A voit des réservations sur ses propres cadeaux';
  end if;
  -- lecture directe
  if (select count(*) from public.reservations) <> 0 then
    raise exception 'ECHEC : A voit des réservations en lecture directe';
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
  if (select count(*) from public.visible_reservations()
      where reserved_by = 'bbbbbbbb-0000-4000-8000-000000000002') <> 1 then
    raise exception 'ECHEC : A a pu supprimer la réservation de B';
  end if;
end $$;

-- ===============================================================
-- Réservation anonyme (REQ-33, REQ-34)
-- ===============================================================

-- ---- En tant que A : un second cadeau ----
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);

insert into public.items (title) values ('Cadeau anonyme test RLS');

-- ---- En tant que C : C le réserve de façon anonyme ----
select set_config('request.jwt.claims',
  '{"sub":"cccccccc-0000-4000-8000-000000000003","role":"authenticated"}', true);

insert into public.reservations (item_id, anonymous)
select id, true from public.items where title = 'Cadeau anonyme test RLS';

do $$
begin
  -- C se voit comme auteur de sa Réservation anonyme
  if (select count(*) from public.visible_reservations() r
      join public.items i on i.id = r.item_id
      where i.title = 'Cadeau anonyme test RLS'
        and r.reserved_by = 'cccccccc-0000-4000-8000-000000000003' and r.anonymous) <> 1 then
    raise exception 'ECHEC : C devrait voir sa réservation anonyme à son nom';
  end if;
end $$;

-- ---- En tant que B : « Pris », sans nom ----
select set_config('request.jwt.claims',
  '{"sub":"bbbbbbbb-0000-4000-8000-000000000002","role":"authenticated"}', true);

do $$
begin
  if (select count(*) from public.visible_reservations() r
      join public.items i on i.id = r.item_id
      where i.title = 'Cadeau anonyme test RLS'
        and r.reserved_by is null and r.anonymous) <> 1 then
    raise exception 'ECHEC : B devrait voir la réservation anonyme, sans nom';
  end if;
  if exists (select 1 from public.visible_reservations()
             where reserved_by = 'cccccccc-0000-4000-8000-000000000003') then
    raise exception 'ECHEC : B voit le nom de l''auteur d''une réservation anonyme';
  end if;
  -- lecture directe : seulement ses propres Réservations
  if (select count(*) from public.reservations r
      join public.items i on i.id = r.item_id
      where i.title = 'Cadeau anonyme test RLS') <> 0 then
    raise exception 'ECHEC : B lit directement la réservation de C';
  end if;
end $$;

-- Lecture directe de reserved_by ou de anonymous : refusée
do $$
begin
  perform reserved_by from public.reservations;
  raise exception 'ECHEC : B peut lire reserved_by directement';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

do $$
begin
  perform * from public.reservations;
  raise exception 'ECHEC : B peut lire la table reservations directement';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- ---- En tant que A : toujours rien sur ses cadeaux ----
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);

do $$
begin
  -- la base réelle a d'autres données : on ne compte que les idées de A
  if (select count(*) from public.visible_reservations() r
      join public.items i on i.id = r.item_id where i.owner_id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 0 then
    raise exception 'ECHEC : A voit une réservation anonyme sur son cadeau';
  end if;
end $$;

-- ---- En tant que C : C annule sa Réservation anonyme ----
select set_config('request.jwt.claims',
  '{"sub":"cccccccc-0000-4000-8000-000000000003","role":"authenticated"}', true);

delete from public.reservations
where item_id = (select id from public.items where title = 'Cadeau anonyme test RLS');

do $$
begin
  if exists (select 1 from public.visible_reservations() r
             join public.items i on i.id = r.item_id
             where i.title = 'Cadeau anonyme test RLS') then
    raise exception 'ECHEC : C n''a pas pu annuler sa réservation anonyme';
  end if;
end $$;

-- ---- Retour à B pour la suite ----
select set_config('request.jwt.claims',
  '{"sub":"bbbbbbbb-0000-4000-8000-000000000002","role":"authenticated"}', true);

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

-- ===============================================================
-- « Depuis votre dernière visite » : recent_activity(since)
-- ===============================================================
-- État : B a réservé (nommé) le 1er cadeau de A ; hors liste B -> A et C -> B.
-- C réserve maintenant le 2e cadeau de A de façon anonyme.
-- La base réelle a d'autres activités : on ne compte que celles pour A, B, C.
create temp table test_ids as select unnest(array[
  'aaaaaaaa-0000-4000-8000-000000000001', 'bbbbbbbb-0000-4000-8000-000000000002',
  'cccccccc-0000-4000-8000-000000000003']::uuid[]) as id;
select set_config('request.jwt.claims',
  '{"sub":"cccccccc-0000-4000-8000-000000000003","role":"authenticated"}', true);
insert into public.reservations (item_id, anonymous)
select id, true from public.items where title = 'Cadeau anonyme test RLS';

-- ---- En tant que A : rien sur sa liste ni pour lui ----
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);
do $$
begin
  if exists (select 1 from public.recent_activity(now() - interval '1 day') t
             where t.recipient_id in (select id from test_ids) and recipient_id = 'aaaaaaaa-0000-4000-8000-000000000001') then
    raise exception 'ECHEC : recent_activity montre à A une activité sur sa liste';
  end if;
  if (select count(*) from public.recent_activity(now() - interval '1 day') t where t.recipient_id in (select id from test_ids)) <> 1 then
    raise exception 'ECHEC : A devrait voir seulement le hors liste de C pour B';
  end if;
end $$;

-- ---- En tant que B : la Réservation anonyme de C, sans nom ; pas ses actes ----
select set_config('request.jwt.claims',
  '{"sub":"bbbbbbbb-0000-4000-8000-000000000002","role":"authenticated"}', true);
do $$
begin
  if (select count(*) from public.recent_activity(now() - interval '1 day') t where t.recipient_id in (select id from test_ids)) <> 1 then
    raise exception 'ECHEC : B devrait voir une seule activité (la Réservation anonyme)';
  end if;
  if exists (select 1 from public.recent_activity(now() - interval '1 day') t
             where t.recipient_id in (select id from test_ids)
               and (kind <> 'reservation' or actor_id is not null
                    or item_title <> 'Cadeau anonyme test RLS')) then
    raise exception 'ECHEC : la Réservation anonyme révèle son auteur à B';
  end if;
  if exists (select 1 from public.recent_activity(now() - interval '1 day') t
             where t.recipient_id in (select id from test_ids) and actor_id = 'bbbbbbbb-0000-4000-8000-000000000002') then
    raise exception 'ECHEC : B voit ses propres actions';
  end if;
end $$;

-- ---- En tant que C : la Réservation nommée de B et le hors liste B -> A ----
select set_config('request.jwt.claims',
  '{"sub":"cccccccc-0000-4000-8000-000000000003","role":"authenticated"}', true);
do $$
begin
  if (select count(*) from public.recent_activity(now() - interval '1 day') t
      where t.recipient_id in (select id from test_ids) and actor_id = 'bbbbbbbb-0000-4000-8000-000000000002') <> 2
     or (select count(*) from public.recent_activity(now() - interval '1 day') t where t.recipient_id in (select id from test_ids)) <> 2 then
    raise exception 'ECHEC : C devrait voir les 2 actions de B, et pas les siennes';
  end if;
  -- since : seulement ce qui est plus récent
  if exists (select 1 from public.recent_activity(now())) then
    raise exception 'ECHEC : recent_activity ignore since';
  end if;
end $$;

-- ---- En tant que D (sans Profil) : rien ----
select set_config('request.jwt.claims',
  '{"sub":"dddddddd-0000-4000-8000-000000000004","role":"authenticated"}', true);
do $$
begin
  if exists (select 1 from public.recent_activity(now() - interval '1 day')) then
    raise exception 'ECHEC : un compte sans Profil voit recent_activity';
  end if;
end $$;

-- ===============================================================
-- Cadeau commun : contributions (migration 008)
-- ===============================================================
-- État : B a réservé (nommé) « Cadeau test RLS », C a réservé (anonyme)
-- « Cadeau anonyme test RLS ». A ajoute une idée encore libre.
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);
insert into public.items (title) values ('Cadeau libre test RLS');

-- ---- En tant que B : participe (anonyme) au cadeau réservé par C ----
select set_config('request.jwt.claims',
  '{"sub":"bbbbbbbb-0000-4000-8000-000000000002","role":"authenticated"}', true);
insert into public.contributions (item_id, anonymous)
select id, true from public.items where title = 'Cadeau anonyme test RLS';

-- B ne peut pas participer à sa propre réservation, ni à une idée libre
do $$
begin
  insert into public.contributions (item_id)
  select id from public.items where title = 'Cadeau test RLS';
  raise exception 'ECHEC : B a pu participer à sa propre réservation';
exception
  when insufficient_privilege then null;  -- attendu
end $$;
do $$
begin
  insert into public.contributions (item_id)
  select id from public.items where title = 'Cadeau libre test RLS';
  raise exception 'ECHEC : B a pu participer à une idée non réservée';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- ---- En tant que C : participe (nommé) au cadeau réservé par B ----
select set_config('request.jwt.claims',
  '{"sub":"cccccccc-0000-4000-8000-000000000003","role":"authenticated"}', true);
insert into public.contributions (item_id)
select id from public.items where title = 'Cadeau test RLS';

do $$
begin
  -- C voit la participation anonyme de B, sans nom, et la sienne à son nom
  if (select count(*) from public.visible_contributions() c
      join public.items i on i.id = c.item_id
      where i.title = 'Cadeau anonyme test RLS' and c.user_id is null and c.anonymous) <> 1 then
    raise exception 'ECHEC : C devrait voir la participation anonyme de B, sans nom';
  end if;
  if exists (select 1 from public.visible_contributions()
             where user_id = 'bbbbbbbb-0000-4000-8000-000000000002') then
    raise exception 'ECHEC : C voit le nom de l''auteur d''une participation anonyme';
  end if;
  if (select count(*) from public.visible_contributions()
      where user_id = 'cccccccc-0000-4000-8000-000000000003') <> 1 then
    raise exception 'ECHEC : C devrait voir sa participation';
  end if;
end $$;

-- Lecture directe de user_id : refusée
do $$
begin
  perform user_id from public.contributions;
  raise exception 'ECHEC : C peut lire contributions.user_id directement';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- ---- En tant que A : RIEN sur ses propres idées ----
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);
do $$
begin
  -- la base réelle a d'autres données : on ne compte que les idées de A
  if (select count(*) from public.visible_contributions() r
      join public.items i on i.id = r.item_id where i.owner_id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 0 then
    raise exception 'ECHEC : A voit des participations sur ses propres cadeaux';
  end if;
  if (select count(c.item_id) from public.items i
      left join public.contributions c on c.item_id = i.id
      where i.owner_id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 0 then
    raise exception 'ECHEC : A voit une participation via une jointure';
  end if;
  if exists (select 1 from public.recent_activity_v2(now() - interval '1 day')
             where recipient_id = 'aaaaaaaa-0000-4000-8000-000000000001') then
    raise exception 'ECHEC : recent_activity_v2 montre à A une activité sur sa liste';
  end if;
end $$;

-- A ne peut pas participer à son propre cadeau
do $$
begin
  insert into public.contributions (item_id)
  select id from public.items where title = 'Cadeau test RLS';
  raise exception 'ECHEC : A a pu participer à son propre cadeau';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- A ne peut pas supprimer la participation de C (0 ligne touchée)
delete from public.contributions;

-- ---- En tant que B : voit les 3 idées ajoutées par A ; se retire ----
select set_config('request.jwt.claims',
  '{"sub":"bbbbbbbb-0000-4000-8000-000000000002","role":"authenticated"}', true);
do $$
begin
  if (select count(*) from public.recent_activity_v2(now() - interval '1 day')
      where kind = 'item' and actor_id = 'aaaaaaaa-0000-4000-8000-000000000001') <> 3 then
    raise exception 'ECHEC : B devrait voir les 3 idées ajoutées par A';
  end if;
  if (select count(*) from public.visible_contributions()
      where user_id = 'cccccccc-0000-4000-8000-000000000003') <> 1 then
    raise exception 'ECHEC : A a pu supprimer la participation de C';
  end if;
end $$;

delete from public.contributions
where item_id = (select id from public.items where title = 'Cadeau anonyme test RLS');

do $$
begin
  if exists (select 1 from public.visible_contributions() where user_id = 'bbbbbbbb-0000-4000-8000-000000000002')
     or exists (select 1 from public.visible_contributions() c join public.items i on i.id = c.item_id
                where i.title = 'Cadeau anonyme test RLS') then
    raise exception 'ECHEC : B n''a pas pu se retirer';
  end if;
end $$;

-- ===============================================================
-- Réclamation du Profil (REQ-19 à REQ-23)
-- ===============================================================

-- ---- En tant que D (connecté, sans Profil) : D ne voit AUCUNE Liste ----
select set_config('request.jwt.claims',
  '{"sub":"dddddddd-0000-4000-8000-000000000004","role":"authenticated"}', true);

do $$
begin
  if (select count(*) from public.profiles) <> 0 then
    raise exception 'ECHEC : un compte sans Profil voit des profils';
  end if;
  if (select count(*) from public.items) <> 0 then
    raise exception 'ECHEC : un compte sans Profil voit des cadeaux';
  end if;
  if (select count(*) from public.visible_reservations()) <> 0 then
    raise exception 'ECHEC : un compte sans Profil voit des réservations';
  end if;
  if (select count(*) from public.extra_gifts) <> 0 then
    raise exception 'ECHEC : un compte sans Profil voit des cadeaux hors liste';
  end if;
  -- D voit seulement les Profils libres (D et E parmi les prénoms de test)
  if (select count(*) from public.family_members where display_name like 'Test RLS %') <> 2 then
    raise exception 'ECHEC : D devrait voir exactement les 2 Profils de test libres';
  end if;
end $$;

-- D ne peut pas ajouter de cadeau sans Profil
do $$
begin
  insert into public.items (title) values ('Cadeau sans profil');
  raise exception 'ECHEC : un compte sans Profil a pu ajouter un cadeau';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- D ne peut ni lire claimed_by, ni s'attribuer un Profil sans passer par claim_member
do $$
begin
  perform claimed_by from public.family_members;
  raise exception 'ECHEC : D peut lire claimed_by';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

do $$
begin
  insert into public.profiles (id, display_name)
  values ('dddddddd-0000-4000-8000-000000000004', 'Test RLS B');
  raise exception 'ECHEC : D a pu créer un profil directement';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- D ne peut pas lire les e-mails autorisés
do $$
begin
  perform 1 from public.allowed_emails;
  raise exception 'ECHEC : D peut lire les e-mails autorisés';
exception
  when insufficient_privilege then null;  -- attendu
end $$;

-- Un Profil déjà réclamé est refusé (REQ-21)
do $$
begin
  perform public.claim_member(current_setting('test.member_b')::bigint);
  raise exception 'ECHEC : D a pu réclamer le Profil de B';
exception
  when raise_exception then
    if sqlerrm <> 'Ce prénom n''est plus disponible.' then raise; end if;  -- attendu
end $$;

-- D réclame son Profil : cela marche une fois
select public.claim_member((select id from public.family_members where display_name = 'Test RLS D'));

do $$
begin
  if (select display_name from public.profiles
      where id = 'dddddddd-0000-4000-8000-000000000004') is distinct from 'Test RLS D' then
    raise exception 'ECHEC : D devrait avoir le Profil Test RLS D';
  end if;
  if (select count(*) from public.items) = 0 then
    raise exception 'ECHEC : D devrait voir les Listes une fois son Profil réclamé';
  end if;
  if exists (select 1 from public.family_members where display_name = 'Test RLS D') then
    raise exception 'ECHEC : le Profil réclamé par D est encore affiché comme libre';
  end if;
end $$;

-- Un seul Profil par compte (REQ-22)
do $$
begin
  perform public.claim_member((select id from public.family_members where display_name = 'Test RLS E'));
  raise exception 'ECHEC : D a pu réclamer un second Profil';
exception
  when raise_exception then
    if sqlerrm <> 'Ce compte a déjà un profil.' then raise; end if;  -- attendu
end $$;

rollback;

-- On n'arrive ici que si aucune vérification n'a échoué.
select 'TOUS LES TESTS RLS SONT OK' as resultat;
