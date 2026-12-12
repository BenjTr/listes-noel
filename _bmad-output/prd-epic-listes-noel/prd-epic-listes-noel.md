---
title: "Listes de Noël en famille — cahier des charges"
template: prd-epic
version: 1.3.0
status: final
created: 2026-12-12
updated: 2026-12-12
sources: [README.md, app.js, index.html, supabase/schema.sql, supabase/test_rls.sql]
---

# Listes de Noël en famille — cahier des charges

## Table of Contents

- [Context](#context)
- [Invariants](#invariants)
- [Journeys and flows](#journeys-and-flows)
- [Rules, edge cases and failure modes](#rules-edge-cases-and-failure-modes)
- [Requirements](#requirements)
- [Instrumentation](#instrumentation)
- [Chunky story slice map](#chunky-story-slice-map)
- [Open questions](#open-questions)

## Context

- **Problème :** éviter les doublons de cadeaux dans une famille de 8 adultes, tout en gardant la surprise pour la personne qui reçoit.
- **Pour qui :** 8 adultes, chacun avec son compte, sur téléphone et ordinateur.
- **Échéance :** prêt pour le 13 décembre 2026 ; utilisé pour Noël 2026. Aucun cahier des charges avant ; site déjà codé mais jamais utilisé ni testé.
- **Hors périmètre :** photos des cadeaux (pas pour l'instant) ; écran de correction d'un Profil mal réclamé.
- **Noms partagés :**
  - **Membre :** adulte de la famille avec un compte.
  - **Organisateur :** personne qui administre le site et la base ; crée les Profils et saisit les E-mails autorisés.
  - **Liste :** idées d'un Membre.
  - **Idée :** titre, lien facultatif, note facultative, prix estimé facultatif, catégorie facultative.
  - **Réservation :** un Membre indique qu'il s'occupe d'une Idée d'un autre Membre, à son nom ou de façon anonyme.
  - **Cadeau hors liste :** un Membre indique qu'il offre à un autre Membre un cadeau qui n'est pas sur sa Liste, sans préciser lequel.
  - **Profil :** un des 8 prénoms créés à l'avance par l'Organisateur, qu'un Membre réclame une seule fois.
  - **E-mail autorisé :** une des 8 adresses e-mail saisies par l'Organisateur ; seules ces adresses peuvent avoir un compte, créé par l'Organisateur.
- **OKR-1 — Zéro doublon :** aucun cadeau offert en double le soir de Noël. Passable : 1 doublon ; Bon : 0. Cible : Bon (0 doublon). Mesure : tour de table le 25 décembre.
- **OKR-2 — Surprise intacte :** aucun Membre ne découvre une Réservation ou un Cadeau hors liste le concernant avant Noël. Passable/Bon/Excellent : 0 fuite. Mesure : test de sécurité de la base au vert avant mise en ligne + tour de table le 25 décembre.

## Invariants

- **INV-1 — Secret du destinataire :** Le site doit masquer à chaque Membre toute Réservation de ses Idées et tout Cadeau hors liste prévu pour lui.
- **INV-2 — Une seule réservation :** Le site doit refuser une deuxième Réservation sur une Idée déjà réservée.
- **INV-3 — Accès réservé à la famille :** Le site doit limiter l'accès aux Listes aux Membres connectés avec un E-mail autorisé.

## Journeys and flows

- **UJ-0 — Je réclame mon nom :** l'Organisateur a créé le compte du Membre ; la première fois, le Membre choisit son mot de passe par « Mot de passe oublié », puis se connecte ; tant qu'il n'a pas de Profil, il ne voit aucune Liste ; il voit les Profils non réclamés, choisit son prénom, répond oui à « Êtes-vous sûr d'être <prénom> ? » ; son Profil est alors verrouillé sur son compte. (REQ-01, REQ-19, REQ-20, REQ-21, REQ-22, REQ-23, REQ-35, REQ-36, REQ-37)
- **UJ-1 — Je fais ma liste :** un Membre se connecte sur son téléphone, ajoute des Idées avec titre, lien, note, prix estimé et catégorie ; il les modifie ou les supprime après un avertissement ; il ne voit jamais les Réservations. (REQ-01, REQ-02, REQ-03, REQ-04, REQ-13, REQ-14, REQ-15, REQ-18, REQ-24, REQ-26, REQ-31, REQ-32)
- **UJ-2 — Je réserve une Idée :** un Membre ouvre la Liste d'un autre, voit les Idées libres et celles marquées « Pris par <prénom> » ou « Pris » (Réservation anonyme), rangées par catégorie avec leur prix estimé, clique « Je m'en occupe » ou « Je m'en occupe (anonyme) » ; il peut annuler. (REQ-05, REQ-06, REQ-07, REQ-08, REQ-09, REQ-13, REQ-31, REQ-32, REQ-33, REQ-34)
- **UJ-3 — J'offre un Cadeau hors liste :** un Membre indique sur la Liste d'un autre qu'il a prévu un cadeau surprise sans préciser lequel, avec une note facultative ; les autres Membres voient le Cadeau hors liste et la note, jamais le destinataire. (REQ-10, REQ-11, REQ-12, REQ-13)
- **UJ-4 — Je retrouve mon accès :** un Membre clique « Mot de passe oublié » sur l'écran de connexion, saisit son e-mail, reçoit un lien et choisit un nouveau mot de passe ; un lien expiré ou déjà utilisé est refusé et il en demande un nouveau. (REQ-27, REQ-28, REQ-29, REQ-30)

## Rules, edge cases and failure modes

| Cas | Ce que fait le site |
|---|---|
| Deux Membres réservent la même Idée en même temps | Le second reçoit « Trop tard : quelqu'un vient de le réserver » (REQ-07). |
| Le propriétaire modifie une Idée réservée | La Réservation reste ; personne n'est prévenu (REQ-26). |
| Le propriétaire supprime une Idée, réservée ou non | Le site affiche toujours « Attention, quelqu'un a peut-être déjà acheté ce cadeau. Supprimer quand même ? » ; s'il confirme, l'Idée et sa Réservation disparaissent ; le Membre qui l'avait prise n'est pas prévenu (REQ-18). |
| Plusieurs Cadeaux hors liste pour le même Membre | Autorisé (REQ-10). |
| Annuler une Réservation ou un Cadeau hors liste | Seul son auteur peut le faire (REQ-08, REQ-12). |
| Le propriétaire essaie de réserver sa propre Idée | Refus sans révéler si elle est déjà réservée (REQ-09). |
| Titre vide ou de plus de 200 caractères ; note de plus de 500 caractères | Refusé (REQ-03, REQ-24). |
| Lien qui ne commence pas par http(s) | Refusé (REQ-15). |
| Prix estimé négatif ou catégorie hors de la liste fixe | Refusé (REQ-31, REQ-32). |
| Mot de passe oublié | Le Membre demande un lien de réinitialisation depuis l'écran de connexion et choisit un nouveau mot de passe (REQ-27, REQ-29). |
| Réinitialisation demandée pour une adresse inconnue | Même message de confirmation qu'une adresse connue (REQ-28). |
| Lien de réinitialisation expiré ou déjà utilisé | Refusé ; le site propose d'en demander un nouveau (REQ-30). |
| Un Membre réclame un Profil déjà réclamé | Réclamation refusée (REQ-21). |
| Une personne veut créer un compte | Le site ne le propose pas ; seul l'Organisateur crée les comptes, avec un E-mail autorisé (REQ-35, REQ-36). |
| Première connexion d'un Membre | Il choisit son mot de passe par « Mot de passe oublié » (REQ-37). |
| Un Membre réserve de façon anonyme | Les autres Membres voient « Pris » sans prénom, y compris par requête directe à la base ; lui voit « Pris par vous (anonyme) » et peut annuler ; le propriétaire ne voit rien (REQ-33, REQ-34, REQ-13). |
| Un Membre réclame le mauvais Profil | Il prévient l'Organisateur, qui corrige directement dans la base ; aucun écran prévu dans le site. |
| Écran de téléphone | Toutes les actions sont faisables sans zoom ni défilement horizontal (REQ-14). |

## Requirements

- **REQ-01 — Connexion :** Le site doit permettre à un Membre de se connecter avec son e-mail et son mot de passe.
- **REQ-02 (INV-3) — Refus sans connexion :** Si une personne non connectée demande une Liste, alors le site doit refuser l'accès.
- **REQ-03 — Ajout d'Idée :** Le site doit permettre à un Membre d'ajouter une Idée avec un titre obligatoire (≤ 200 caractères), un lien facultatif et une note facultative.
- **REQ-04 — Ses Idées seulement :** Le site doit permettre à un Membre de modifier ou supprimer uniquement ses propres Idées.
- **REQ-05 — Listes des autres :** Le site doit afficher à chaque Membre les Listes de tous les autres Membres.
- **REQ-06 — Pris par :** Quand un Membre réserve une Idée à son nom, le site doit afficher « Pris par <prénom> » à tous les Membres sauf le propriétaire de l'Idée.
- **REQ-07 (INV-2) — Trop tard :** Si un Membre réserve une Idée déjà réservée, alors le site doit refuser la Réservation avec le message « Trop tard : quelqu'un vient de le réserver ».
- **REQ-08 — Annuler sa Réservation :** Le site doit autoriser uniquement l'auteur d'une Réservation à l'annuler.
- **REQ-09 — Pas sur sa propre Idée :** Si le propriétaire tente de réserver sa propre Idée, alors le site doit refuser sans révéler si l'Idée est déjà réservée.
- **REQ-10 — Déclarer un hors liste :** Le site doit permettre à un Membre de déclarer un Cadeau hors liste pour un autre Membre, avec une note facultative, sans limite de nombre.
- **REQ-11 — Voir les hors liste :** Le site doit afficher chaque Cadeau hors liste, avec son auteur et sa note, à tous les Membres sauf le destinataire.
- **REQ-12 — Gérer son hors liste :** Le site doit autoriser uniquement l'auteur d'un Cadeau hors liste à le modifier ou l'annuler.
- **REQ-13 (INV-1) — Secret en base :** Le site doit masquer au propriétaire toute Réservation et tout Cadeau hors liste le concernant, y compris par requête directe à la base.
- **REQ-14 — Téléphone :** Le site doit rendre chaque action faisable sans zoom ni défilement horizontal sur un écran de 360 px de large.
- **REQ-15 — Lien valide :** Si un lien ne commence pas par http:// ou https://, alors le site doit le refuser.
- **REQ-16 (OKR-2) — Test avant mise en ligne :** L'Organisateur doit mettre le site en ligne uniquement après un test de sécurité de la base réussi sur les Réservations et les Cadeaux hors liste.
- **REQ-17 (OKR-1) — Compter les doublons :** L'Organisateur doit relever le nombre de doublons au tour de table du 25 décembre.
- **REQ-18 — Avertir avant suppression :** Quand un Membre demande la suppression d'une Idée, réservée ou non, le site doit demander « Attention, quelqu'un a peut-être déjà acheté ce cadeau. Supprimer quand même ? ».
- **REQ-19 — Profils libres :** Quand un Membre sans Profil se connecte, le site doit afficher les Profils non réclamés.
- **REQ-20 — Confirmer le Profil :** Quand un Membre choisit un Profil, le site doit demander « Êtes-vous sûr d'être <prénom> ? » avant de le lier à son compte.
- **REQ-21 — Profil déjà pris :** Si un Membre réclame un Profil déjà réclamé, alors le site doit refuser la réclamation.
- **REQ-22 — Un Profil par compte :** Le site doit limiter chaque compte à un seul Profil.
- **REQ-23 (INV-1) — Rien sans Profil :** Si un compte n'a pas de Profil, alors le site doit n'afficher aucune Liste.
- **REQ-24 — Note limitée :** Si une note dépasse 500 caractères, alors le site doit la refuser.
- **REQ-25 (INV-3) — E-mails autorisés :** Remplacée par REQ-35 et REQ-36. ~~Si une personne crée un compte avec un e-mail absent des E-mails autorisés, alors le site doit refuser la création du compte.~~
- **REQ-26 — Réservation conservée :** Quand le propriétaire modifie une Idée réservée, le site doit conserver la Réservation.
- **REQ-27 — Mot de passe oublié :** Quand un Membre utilise « Mot de passe oublié » sur l'écran de connexion, le site doit envoyer un e-mail de réinitialisation à l'adresse saisie.
- **REQ-28 — Adresse inconnue :** Si l'adresse saisie est inconnue, alors le site doit afficher le même message de confirmation que pour une adresse connue.
- **REQ-29 — Nouveau mot de passe :** Quand un Membre ouvre un lien de réinitialisation valide, le site doit lui permettre de choisir un nouveau mot de passe.
- **REQ-30 — Lien périmé :** Si un lien de réinitialisation a expiré ou a déjà servi, alors le site doit le refuser et proposer d'en demander un nouveau.
- **REQ-31 — Prix estimé :** Le site doit permettre au propriétaire d'indiquer pour chaque Idée un prix estimé facultatif en euros (≥ 0), visible par tous les Membres, et doit afficher sur l'accueil d'un Membre le total estimé des prix des Idées qu'il a réservées.
- **REQ-32 — Catégorie :** Le site doit permettre au propriétaire de choisir pour chaque Idée une catégorie facultative parmi une liste fixe (Livres, Mangas & BD, Lego, Jeux de société, Jeux vidéo, Vêtements & accessoires, Sport & plein air, Sorties & expériences, Maison & tech, Cuisine, Loisirs créatifs, Autre), et doit ranger les Idées de chaque Liste par catégorie.
- **REQ-33 — Réserver anonymement :** Quand un Membre réserve une Idée, le site doit lui laisser choisir entre une Réservation à son nom et une Réservation anonyme.
- **REQ-34 (INV-1) — Nom masqué :** Si une Réservation est anonyme, alors le site doit masquer le prénom de son auteur à tous les autres Membres (« Pris » sans nom), y compris par requête directe à la base, et doit afficher « Pris par vous (anonyme) » à son auteur.
- **REQ-35 (INV-3) — Comptes créés par l'Organisateur :** L'Organisateur doit créer à l'avance le compte de chaque Membre, avec un E-mail autorisé ; la base doit refuser tout compte dont l'e-mail est absent des E-mails autorisés.
- **REQ-36 (INV-3) — Pas de création de compte :** Le site doit n'offrir aucune création de compte.
- **REQ-37 — Premier accès :** Quand un Membre se connecte pour la première fois, le site doit lui permettre de choisir son mot de passe par « Mot de passe oublié ».

## Instrumentation

- **OKR-1 :** tour de table du 25 décembre ; nombre de doublons relevé par l'Organisateur (REQ-17).
- **OKR-2 :** résultat du test de sécurité de la base avant mise en ligne, lu par l'Organisateur, puis tour de table du 25 décembre (REQ-16).
- **Organisateur :** Benjamin.

## Chunky story slice map

- **S1 — Offrir un Cadeau hors liste :** UJ-3 ; REQ-10, REQ-11, REQ-12 ; REQ-13 et REQ-16 étendus aux Cadeaux hors liste.
- **S2 — La famille utilise le site sur téléphone, en ligne :** UJ-1, UJ-2 ; vérification de bout en bout du code existant, test de sécurité de la base sur les Réservations, mise en ligne, 8 Profils créés par l'Organisateur ; REQ-01 à REQ-09, REQ-13 et REQ-16 pour les Réservations, REQ-14, REQ-15, REQ-17, REQ-18, REQ-24, REQ-26. REQ-18 se livre juste après la mise en ligne du reste de S2.
- **S3 — Je réclame mon Profil :** UJ-0 ; REQ-19, REQ-20, REQ-21, REQ-22, REQ-23, REQ-25.
- **S4 — Je retrouve mon accès :** UJ-4 ; REQ-27, REQ-28, REQ-29, REQ-30.
- **S5 — Prix et catégories :** UJ-1, UJ-2 ; REQ-31, REQ-32 ; migration 003 à appliquer à la base installée.
- **S6 — Réservation anonyme et comptes créés par l'Organisateur :** UJ-0, UJ-2 ; REQ-33, REQ-34, REQ-35, REQ-36, REQ-37 ; REQ-13 et REQ-16 étendus aux Réservations anonymes ; migration 004 à appliquer à la base installée avant la mise en ligne du site ; inscription fermée dans Supabase.
- **Ordre de livraison si le temps manque :** S2 (site existant en ligne) → REQ-18 avertissement → S1 hors liste → S3 réclamation → S4 mot de passe oublié → S5 prix et catégories → S6 réservation anonyme et comptes créés par l'Organisateur ; en repli de S3, Benjamin crée les 8 comptes lui-même et l'inscription publique reste fermée (REQ-25 tenu : aucune création de compte possible) ; en repli de S4, Benjamin change le mot de passe lui-même dans l'administration de la base.

### 100% REQ Coverage Matrix

| Élément | Slice |
|---|---|
| REQ-01 | S2 |
| REQ-02 | S2 |
| REQ-03 | S2 |
| REQ-04 | S2 |
| REQ-05 | S2 |
| REQ-06 | S2 |
| REQ-07 | S2 |
| REQ-08 | S2 |
| REQ-09 | S2 |
| REQ-10 | S1 |
| REQ-11 | S1 |
| REQ-12 | S1 |
| REQ-13 | S2 (Réservations), S1 (Cadeaux hors liste), S6 (Réservations anonymes) |
| REQ-14 | S2 |
| REQ-15 | S2 |
| REQ-16 | S2 (Réservations), S1 (Cadeaux hors liste), S6 (Réservations anonymes) |
| REQ-17 | S2 |
| REQ-18 | S2 |
| REQ-19 | S3 |
| REQ-20 | S3 |
| REQ-21 | S3 |
| REQ-22 | S3 |
| REQ-23 | S3 |
| REQ-24 | S2 |
| REQ-25 | S3 (remplacée par REQ-35, REQ-36) |
| REQ-26 | S2 |
| REQ-27 | S4 |
| REQ-28 | S4 |
| REQ-29 | S4 |
| REQ-30 | S4 |
| REQ-31 | S5 |
| REQ-32 | S5 |
| REQ-33 | S6 |
| REQ-34 | S6 |
| REQ-35 | S6 |
| REQ-36 | S6 |
| REQ-37 | S6 |
| OKR-1 | S2 |
| OKR-2 | S2, S1 |
| INV-1 | S2, S1, S6 |
| INV-2 | S2 |
| INV-3 | S2, S3, S6 |

Éléments non couverts : 0.

## Open questions

- **OQ-1 — Prévenir à la suppression :** prévenir le Membre qui a pris une Idée quand le propriétaire la supprime ? Résolu : avertissement systématique (REQ-18), sans prévenir le Membre qui l'avait prise.
- **OQ-2 — Bloquer les inconnus :** comment empêcher un inconnu de créer un compte et de réclamer un Profil libre (code famille, liste d'e-mails autorisés, ou Benjamin crée les comptes) ? Résolu : liste d'E-mails autorisés (REQ-25).
- **OQ-3 — Supabase et Pages existants :** le projet Supabase et l'hébergement GitHub Pages sont-ils déjà créés ? Résolu : tout reste à faire (voir OQ-4).
- **OQ-4 — Mise en place :** avant le 13/12, créer le projet Supabase, installer les tables, renseigner la configuration, créer le dépôt GitHub et activer Pages, saisir les 8 Profils et les 8 E-mails autorisés, créer les 8 comptes et fermer l'inscription publique (REQ-35, REQ-36). Benjamin ; 13/12 ; bloque S2 et S3.
- **OQ-5 — Données personnelles dans le dépôt :** le dépôt contient ce document ; si le dépôt GitHub est public, rien de personnel (e-mails) ne doit y être enregistré : les 8 E-mails autorisés sont saisis directement dans la base, jamais dans un fichier du dépôt ; de même pour les 8 comptes créés par Benjamin (REQ-35). Benjamin ; avant mise en ligne ; bloque REQ-35.
