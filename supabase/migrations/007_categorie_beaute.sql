-- Migration 007 : nouvelle catégorie « Beauté & bien-être ».
-- Pour une base où schema.sql et les migrations 001 à 006 ont DÉJÀ été
-- exécutés. Peut être relancé sans dégât. Additive : la liste ne fait que
-- s'élargir, toutes les valeurs existantes restent valides.

begin;

alter table public.items drop constraint if exists items_category_check;
alter table public.items add constraint items_category_check check (category is null or category in (
  'Livres', 'Mangas & BD', 'Lego', 'Jeux de société', 'Jeux vidéo',
  'Vêtements & accessoires', 'Sport & plein air', 'Sorties & expériences',
  'Maison & tech', 'Cuisine', 'Loisirs créatifs', 'Beauté & bien-être', 'Autre'
));

commit;
