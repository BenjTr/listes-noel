# Listes de Noël en famille

Petit site statique (HTML + CSS + JS, sans compilation) : chacun tient sa liste d'idées
cadeaux, voit celles des autres et peut réserver un cadeau (« Je m'en occupe ») ou
signaler un cadeau surprise qui n'est pas sur la liste (« cadeau hors liste »).
Le propriétaire d'une liste ne voit **jamais** qui a réservé ses cadeaux ni les cadeaux
hors liste prévus pour lui : c'est garanti
par la base de données (RLS Supabase), pas seulement par l'affichage.

Fichiers :

- `index.html`, `style.css`, `app.js` : le site
- `config.js` : URL et clé du projet Supabase (à remplir)
- `supabase/schema.sql` : tables et règles de sécurité
- `supabase/migrations/` : mises à jour à appliquer à une base déjà installée
- `supabase/test_rls.sql` : vérification de la règle du secret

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
(une seule fois suffit ; la relancer ne casse rien). Puis refaites l'étape 5.

### 3. Fermer les inscriptions publiques

**Authentication** > **Sign In / Providers** (ou **Settings**) :

- désactivez **Allow new users to sign up** ;
- laissez le fournisseur **Email** activé (connexion par e-mail + mot de passe).

### 4. Créer le compte de chaque membre de la famille

Pour chaque personne : **Authentication** > **Users** > **Add user** > **Create new user** :

- e-mail + mot de passe, cochez **Auto Confirm User** ;
- transmettez-lui son e-mail et son mot de passe.

Un profil est créé automatiquement, avec comme nom affiché la partie de l'e-mail avant le `@`.
Pour le corriger : **Table Editor** > `profiles` > modifiez `display_name` (ex. « Mamie »).

### 5. Vérifier la règle du secret (recommandé)

**SQL Editor** > collez `supabase/test_rls.sql` > **Run**.
Le résultat doit être `TOUS LES TESTS RLS SONT OK`. Le test vérifie les réservations et les
cadeaux hors liste ; il crée trois comptes fictifs dans
une transaction annulée : rien n'est conservé.

### 6. Renseigner la configuration du site

**Project Settings** > **API** (ou **API Keys**) : copiez l'**URL du projet** et la clé
**anon** / **publishable** dans `config.js`.
Cette clé est publique par conception ; ne mettez **jamais** la clé `service_role` / `secret`.

### 7. Mettre en ligne sur GitHub Pages

1. Créez un dépôt GitHub et poussez-y ces fichiers (avec `config.js` rempli).
2. Dépôt > **Settings** > **Pages** > **Source : Deploy from a branch**, branche `main`, dossier `/ (root)`.
3. Après une minute, le site est sur `https://VOTRE-PSEUDO.github.io/NOM-DU-DEPOT/`.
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

Il n'y a pas de bouton « mot de passe oublié ». L'organisateur peut définir un nouveau mot de passe
dans **SQL Editor** :

```sql
update auth.users
set encrypted_password = extensions.crypt('nouveau-mot-de-passe', extensions.gen_salt('bf'))
where email = 'personne@example.com';
```
