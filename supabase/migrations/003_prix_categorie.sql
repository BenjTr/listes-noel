-- Migration 003 : prix estimé et catégorie par Idée (REQ-31, REQ-32).
-- Pour une base où supabase/schema.sql (ancienne version) et les migrations 001
-- et 002 ont DÉJÀ été exécutés. À coller dans Supabase > SQL Editor, puis "Run".
-- Peut être relancé sans dégât. (Une nouvelle installation n'en a pas besoin :
-- schema.sql l'inclut.)
--
-- Droits : items a des droits par table (grant select, insert, update, delete
-- to authenticated), donc les nouvelles colonnes sont lisibles par tous les
-- Membres et modifiables par le propriétaire (RLS inchangée), comme title/url/note.

begin;

alter table public.items
  add column if not exists price_eur numeric(8,2)
    check (price_eur is null or price_eur >= 0);

alter table public.items
  add column if not exists category text
    check (category is null or category in (
      'Livres', 'Mangas & BD', 'Lego', 'Jeux de société', 'Jeux vidéo',
      'Vêtements & accessoires', 'Sport & plein air', 'Sorties & expériences',
      'Maison & tech', 'Cuisine', 'Loisirs créatifs', 'Autre'
    ));

commit;
