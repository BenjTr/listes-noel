-- Migration 010 : image trouvée automatiquement à partir du lien de l'idée.
-- Pour une base où schema.sql et les migrations 001 à 009 ont DÉJÀ été
-- exécutés. Peut être relancé sans dégât. Additive : nouvelle colonne (nullable).

alter table public.items
  add column if not exists image_url text
  check (image_url is null or (image_url like 'https://%' and char_length(image_url) <= 1000));
