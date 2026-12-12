# Listes de Noël en famille

Petit site statique (HTML + CSS + JS, sans compilation) : chacun tient sa liste d'idées
cadeaux, voit celles des autres et peut réserver un cadeau (« Je m'en occupe ») ou
signaler un cadeau surprise qui n'est pas sur la liste (« cadeau hors liste »).
Une réservation peut être anonyme (« Je m'en occupe (anonyme) ») : les autres voient
« Pris » sans le nom, et c'est aussi la base qui cache ce nom.
Le propriétaire d'une liste ne voit **jamais** qui a réservé ses cadeaux ni les cadeaux
hors liste prévus pour lui : c'est garanti
par la base de données (RLS Supabase), pas seulement par l'affichage.

Fichiers :

- `index.html`, `style.css`, `app.js` : le site
- `config.js` : URL et clé du projet Supabase (à remplir)
- `supabase/schema.sql` : tables et règles de sécurité
- `supabase/migrations/` : mises à jour à appliquer à une base déjà installée
- `supabase/test_rls.sql` : vérification de la règle du secret et de l'accès réservé à la famille

## Mise en place (une seule fois)

### 1. Créer le projet Supabase

1. Créez un compte sur <https://supabase.com> puis **New project** (plan gratuit).
   Choisissez une région proche (ex. Paris / Frankfurt) et notez le mot de passe de la base.

### 2. Créer les tables

1. Dans le projet : **SQL Editor** > **New query**.
2. Collez tout le contenu de `supabase/schema.sql` et cliquez **Run**.

**Base déjà installée avec une ancienne version de `schema.sql`** (sans la table
`extra_gifts`) : n'exécutez pas `schema.sql` à nouveau ; collez plutôt
`supabase/migrations/001_cadeaux_hors_liste.sql` dans **SQL Editor** et cliquez **Run**
(une seule fois suffit ; la relancer ne casse rien), puis la migration 002 (étape 3).
Puis refaites l'étape 5.

### 3. Mettre à jour une base déjà installée (migration 002)

**Base installée avant la réclamation des Profils** (profil créé automatiquement à chaque
compte) : collez `supabase/migrations/002_reclamation_profil.sql` dans **SQL Editor** et
cliquez **Run** (après la 001 si besoin ; la relancer ne casse rien). Les profils déjà
existants deviennent des Profils déjà réclamés. Une nouvelle installation n'en a pas besoin.

Puis, pour le prix estimé et la catégorie des Idées, collez de même
`supabase/migrations/003_prix_categorie.sql` (relançable sans dégât), puis, pour la
réservation anonyme, `supabase/migrations/004_reservation_anonyme.sql` (relançable aussi ;
à appliquer **avant** de mettre en ligne la nouvelle version du site, qui lit les
réservations par la fonction `visible_reservations()`).

### 4. Saisir les Profils et les E-mails autorisés

Uniquement dans **SQL Editor**, jamais dans un fichier du dépôt (données personnelles).
Remplacez les exemples ci-dessous par les vrais prénoms et e-mails :

```sql
insert into public.family_members (display_name) values
  ('PRENOM_1'), ('PRENOM_2'), ('PRENOM_3'), ('PRENOM_4'),
  ('PRENOM_5'), ('PRENOM_6'), ('PRENOM_7'), ('PRENOM_8');

insert into public.allowed_emails (email) values
  ('email1@example.com'), ('email2@example.com'), ('email3@example.com'), ('email4@example.com'),
  ('email5@example.com'), ('email6@example.com'), ('email7@example.com'), ('email8@example.com');
```

Puis **Authentication** > **Sign In / Providers** (ou **Settings**) :

- désactivez **Allow new users to sign up** (`disable_signup = true`) : le site ne propose
  pas de création de compte ;
- laissez le fournisseur **Email** activé (connexion par e-mail + mot de passe).

L'organisateur crée ensuite les comptes : **Authentication** > **Users** > **Add user** >
**Create new user**, avec l'e-mail de chacun, un mot de passe provisoire quelconque et
**Auto Confirm User** coché. Seule une adresse de `allowed_emails` est acceptée, la base
refuse les autres.

La première fois, chacun clique **Mot de passe oublié ?** sur le site (voir plus bas : SMTP
nécessaire), choisit son mot de passe, puis son prénom dans la liste des Profils libres.
Ce choix est verrouillé sur son compte.

**Corriger un Profil mal réclamé** (SQL Editor) : libérer le prénom, puis la personne
se reconnecte et choisit le bon. Attention : supprimer le profil supprime aussi la liste,
les réservations et les cadeaux hors liste de ce compte.

```sql
begin;
delete from public.profiles
where id = (select claimed_by from public.family_members where display_name = 'PRENOM');
update public.family_members set claimed_by = null where display_name = 'PRENOM';
commit;
```

Pour simplement corriger l'orthographe d'un prénom, modifiez `display_name` dans
`family_members` **et** dans `profiles`.

### 5. Vérifier la règle du secret (recommandé)

**SQL Editor** > collez `supabase/test_rls.sql` > **Run**.
Le résultat doit être `TOUS LES TESTS RLS SONT OK`. Le test vérifie les réservations (dont
les réservations anonymes), les cadeaux hors liste, les e-mails autorisés et la réclamation des Profils ; il crée des comptes,
prénoms et e-mails fictifs dans une transaction annulée : rien n'est conservé.

### 6. Renseigner la configuration du site

**Project Settings** > **API** (ou **API Keys**) : copiez l'**URL du projet** et la clé
**anon** / **publishable** dans `config.js`.
Cette clé est publique par conception ; ne mettez **jamais** la clé `service_role` / `secret`.

### 7. Mettre en ligne sur GitHub Pages

1. Créez un dépôt GitHub et poussez-y ces fichiers (avec `config.js` rempli).
2. Dépôt > **Settings** > **Pages** > **Source : Deploy from a branch**, branche `main`, dossier `/ (root)`.
3. Après une minute, le site est sur `https://VOTRE-PSEUDO.github.io/NOM-DU-DEPOT/`.
   À chaque déploiement, augmentez le numéro de version `?v=N` (dans `index.html` pour `style.css` et `app.js`, et dans `app.js` pour `config.js` et la constante `VERSION`) pour éviter un vieux fichier en cache.
4. Dans Supabase > **Authentication** > **URL Configuration**, mettez cette adresse dans **Site URL**.

Pour tester en local : le site utilise des modules JS, il faut donc un petit serveur
(ex. `python -m http.server` puis <http://localhost:8000>) ; ouvrir `index.html` directement ne marche pas.

## Limites du plan gratuit Supabase

- **Mise en pause après 7 jours sans activité.** Le projet s'endort hors saison.
  Chaque année vers **novembre**, ouvrez le dashboard Supabase et cliquez **Restore / Resume project**
  (quelques minutes), avant d'envoyer le lien à la famille.
- **Pas de sauvegarde automatique.** À la fin de la saison, exportez les données :
  **Table Editor** > chaque table (`profiles`, `items`, `reservations`, `extra_gifts`) > **Export to CSV**.
  Pensez aussi à vider les réservations et les cadeaux hors liste avant la saison suivante si besoin
  (SQL Editor : `delete from reservations; delete from extra_gifts;`).

## Mot de passe oublié

Sur l'écran de connexion, **Mot de passe oublié ?** envoie un lien par e-mail ; en l'ouvrant,
la personne choisit un nouveau mot de passe. C'est aussi ainsi que chacun choisit son mot de
passe la première fois. Deux réglages Supabase sont nécessaires :

1. **SMTP personnalisé** (fournisseur à choisir) : **Authentication** > **Emails** > **SMTP Settings**.
   L'envoi intégré à Supabase est limité à quelques e-mails par heure et réservé aux adresses
   de l'équipe du projet : sans SMTP personnalisé, les e-mails n'arrivent pas à la famille.
2. **Authentication** > **URL Configuration** : l'adresse du site (ex.
   `https://VOTRE-PSEUDO.github.io/NOM-DU-DEPOT/`) dans **Site URL** **et** dans **Redirect URLs**
   (ajoutez aussi `http://localhost:8000/` pour tester en local). Sinon le lien renvoie ailleurs.

Un lien expiré ou déjà utilisé est refusé ; le site propose d'en demander un nouveau.

En secours, l'organisateur peut définir un nouveau mot de passe dans **SQL Editor** :

```sql
update auth.users
set encrypted_password = extensions.crypt('nouveau-mot-de-passe', extensions.gen_salt('bf'))
where email = 'personne@example.com';
```
