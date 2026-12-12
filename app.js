import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { SUPABASE_URL, SUPABASE_ANON_KEY } from './config.js?v=15'; // bumper ?v= à chaque déploiement (voir README)

const VERSION = 15; // doit être égal au ?v= d'index.html (voir README)
let lastCheck = 0;
// L'appli installée garde un vieil index.html en cache : on lit celui du serveur et on recharge s'il est plus récent.
async function checkUpdate(force = false) {
  if (!force && Date.now() - lastCheck < 60000) return;
  lastCheck = Date.now();
  try {
    const html = await (await fetch(location.pathname, { cache: 'no-store' })).text();
    const v = Number(html.match(/app\.js\?v=(\d+)/)?.[1]);
    if (v > VERSION && sessionStorage.getItem('reloadedFor') !== String(v)) { // une seule fois par version : pas de boucle
      sessionStorage.setItem('reloadedFor', v);
      location.reload();
    }
  } catch {} // hors ligne : on garde la version en place
}
checkUpdate(true);

// Lien de réinitialisation expiré ou déjà utilisé : Supabase renvoie une erreur dans l'URL.
// Lue avant createClient, puis l'URL est nettoyée.
const linkParams = [new URLSearchParams(location.hash.slice(1)), new URLSearchParams(location.search)];
const linkError = linkParams.some((p) => p.has('error') || p.has('error_code'));
if (linkError) history.replaceState(null, '', location.pathname);

const supabase = createClient(SUPABASE_URL, SUPABASE_ANON_KEY);

const $ = (id) => document.getElementById(id);
const loginView = $('login-view');
const appView = $('app-view');
const tabbar = $('tabbar');
const claimView = $('claim-view');
const logoutBtn = $('logout');
const statusEl = $('status');
const loginForm = $('login-form');
const forgotForm = $('forgot-form');
const linkExpired = $('link-expired');
const resetView = $('reset-view');
const passwordForm = $('reset-form');
const itemForm = $('item-form');

let me = null; // id de l'utilisateur connecté
let recovering = false; // retour par un lien de réinitialisation : nouveau mot de passe à choisir
let closeEdit = null; // ferme la modification en cours : une seule idée à la fois
let personToOpen = null; // liste à déplier en arrivant sur « Famille » depuis l'accueil

// Ton du message, pour le style seulement : « … » = en cours, échec = erreur, sinon info.
const ERROR_WORDS = /impossible|erreur|trop tard|refusée|incorrect|correspondent pas|trop court|doit /i;

function say(message) {
  statusEl.textContent = message;
  statusEl.dataset.tone = !message ? '' : message.endsWith('…') ? 'busy' : ERROR_WORDS.test(message) ? 'error' : 'info';
}

// Échec de chargement : message + bouton « Réessayer » (le détail part dans la console, pas à l'écran).
function sayRetry(message, error, retry) {
  console.error(error);
  say(message);
  statusEl.append(' ', button('Réessayer', async () => {
    say('Chargement…');
    await retry();
    if (statusEl.textContent === 'Chargement…') say('');
  }));
}

function el(tag, props = {}, ...children) {
  const node = Object.assign(document.createElement(tag), props);
  node.append(...children.filter((c) => c != null));
  return node;
}

function button(label, onClick, className = 'btn btn-secondary', ariaLabel) {
  const b = el('button', { type: 'button', className, textContent: label });
  if (ariaLabel) b.setAttribute('aria-label', ariaLabel);
  b.addEventListener('click', onClick);
  return b;
}

// N'accepte que les liens http(s) (pas de "javascript:").
function safeUrl(value) {
  try {
    const u = new URL(value);
    return u.protocol === 'http:' || u.protocol === 'https:' ? u.href : null;
  } catch {
    return null;
  }
}

// ---------- Navigation : #accueil, #ma-liste, #famille ----------
// Routage par l'ancre de l'adresse : fonctionne sur GitHub Pages sans configuration.

const ROUTES = ['accueil', 'ma-liste', 'famille'];
const DEFAULT_ROUTE = 'accueil';

function currentRoute() {
  const hash = location.hash.slice(1);
  return ROUTES.includes(hash) ? hash : null;
}

// L'application (et sa navigation) n'apparaît qu'une fois le Profil réclamé.
function setAppVisible(visible) {
  appView.hidden = !visible;
  if (tabbar) tabbar.hidden = !visible; // absent d'un vieil index.html en cache
}

function showRoute(route, { moveFocus = false } = {}) {
  for (const view of appView.querySelectorAll('[data-view]')) {
    view.hidden = view.dataset.view !== route;
  }
  for (const link of tabbar?.querySelectorAll('a[data-route]') ?? []) {
    if (link.dataset.route === route) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  }
  if (route === 'famille' && personToOpen) {
    const details = [...$('family-lists').querySelectorAll('details')].find((d) => d.dataset.person === personToOpen);
    personToOpen = null;
    if (details) {
      details.open = true;
      details.querySelector('summary').focus();
      details.scrollIntoView({ block: 'start' });
      return;
    }
  }
  if (moveFocus) {
    window.scrollTo(0, 0);
    appView.querySelector(`[data-view="${route}"] h2`)?.focus({ preventScroll: true });
  }
}

window.addEventListener('hashchange', () => {
  // Une ancre qui n'est pas un écran (ex. lien d'évitement #main) ne change pas d'écran.
  const route = currentRoute();
  if (route && !appView.hidden) {
    showRoute(route, { moveFocus: true });
    load(); // chaque changement d'onglet relit la base
  }
  // Ancre vidée ('' ou '#') une fois connecté : retour à l'accueil.
  else if (location.hash.length <= 1 && !appView.hidden) goTo(DEFAULT_ROUTE);
});

// Onglet déjà affiché : pas de hashchange, on relit quand même.
tabbar?.addEventListener('click', (e) => {
  if (e.target.closest('a[data-route]')?.dataset.route === currentRoute()) load();
});

// Appli revenue au premier plan (téléphone) : les autres ont pu réserver entre-temps.
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible') checkUpdate();
  if (document.visibilityState === 'visible' && me && !recovering && !appView.hidden) load();
});

// Tirer vers le bas en haut de page relit la base : l'appli installée n'a pas ce geste d'elle-même.
const PULL = 70; // px de doigt pour déclencher
const ptrLabel = el('span');
const ptr = document.body.appendChild(el('div', { className: 'ptr' }, el('span', { className: 'ptr-icon', textContent: '↻' }), ptrLabel));
ptr.setAttribute('aria-hidden', 'true'); // l'annonce passe par say()
let pullStart = null;
let pullDist = 0;
function setPull(dist, state, label = '') {
  pullDist = dist;
  ptr.dataset.state = state;
  ptr.style.setProperty('--pull', `${Math.min(dist / 2, PULL)}px`); // résistance : l'indicateur suit à mi-vitesse
  ptrLabel.textContent = label;
}
addEventListener('touchstart', (e) => {
  pullStart = !appView.hidden && scrollY <= 0 && e.touches.length === 1 && ptr.dataset.state !== 'busy'
    && !e.target.closest?.('input, textarea, select, [contenteditable]') ? e.touches[0].clientY : null;
}, { passive: true });
addEventListener('touchmove', (e) => {
  if (pullStart === null) return;
  const d = Math.max(0, e.touches[0].clientY - pullStart);
  if (d >= PULL) setPull(d, 'ready', 'Relâcher pour actualiser');
  else setPull(d, d ? 'pull' : '', d ? 'Tirer pour actualiser' : '');
}, { passive: true });
async function endPull(e) {
  if (pullStart === null) return;
  pullStart = null;
  if (pullDist < PULL || e.type === 'touchcancel') return setPull(0, '');
  setPull(PULL, 'busy', 'Actualisation…');
  say('Actualisation…');
  checkUpdate();
  try { await load(); } finally {
    if (statusEl.textContent === 'Actualisation…') say('');
    setPull(0, '');
  }
}
addEventListener('touchend', endPull, { passive: true });
addEventListener('touchcancel', endPull, { passive: true });

function goTo(route) {
  if (currentRoute() === route) showRoute(route, { moveFocus: true });
  else location.hash = route;
}

// ---------- Authentification ----------

supabase.auth.onAuthStateChange((event, session) => {
  if (event === 'PASSWORD_RECOVERY') recovering = true;
  // Différé : ne pas appeler Supabase directement dans ce callback.
  setTimeout(() => showSession(session), 0);
});

async function showSession(session) {
  const userId = session?.user?.id ?? null;
  if (!userId) recovering = false;
  resetView.hidden = !recovering;
  if (recovering) {
    // Rien d'autre tant que le nouveau mot de passe n'est pas choisi.
    me = null;
    loginView.hidden = claimView.hidden = logoutBtn.hidden = true;
    setAppVisible(false);
    return;
  }
  if (userId === me && userId !== null) return;
  me = userId;
  closeEdit = null; // autre compte : pas de modification en cours à garder
  loginView.hidden = !!me;
  setAppVisible(false);    // affiché par load() seulement si le compte a un Profil
  claimView.hidden = true;
  logoutBtn.hidden = !me;
  if (me) await load();
}

loginForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  const submit = loginForm.querySelector('button[type="submit"]');
  submit.disabled = true;
  say('Connexion…');
  const { error } = await supabase.auth.signInWithPassword({
    email: loginForm.elements.email.value.trim(),
    password: loginForm.elements.password.value,
  });
  submit.disabled = false;
  if (error) {
    say('Connexion impossible : e-mail ou mot de passe incorrect.');
  } else {
    loginForm.reset();
    say('');
  }
});

// ---------- Mot de passe oublié ----------

if (linkError) linkExpired.hidden = false;

function openForgot() {
  linkExpired.hidden = true;
  forgotForm.hidden = false;
  forgotForm.elements.email.value ||= loginForm.elements.email.value.trim();
  forgotForm.elements.email.focus();
}

$('forgot-open').addEventListener('click', openForgot);
$('link-expired-retry').addEventListener('click', openForgot);
$('forgot-cancel').addEventListener('click', () => {
  forgotForm.reset();
  forgotForm.hidden = true;
});

forgotForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  const submit = forgotForm.querySelector('button[type="submit"]');
  submit.disabled = true;
  say('Envoi…');
  const { error } = await supabase.auth.resetPasswordForEmail(forgotForm.elements.email.value.trim(), {
    redirectTo: location.origin + location.pathname,
  });
  submit.disabled = false;
  // Même message que l'adresse soit connue ou non ; seuls réseau et limite d'envoi diffèrent.
  if (error && (error.status === 429 || error.name === 'AuthRetryableFetchError')) {
    say('Impossible d\'envoyer pour le moment. Réessayez plus tard.');
    return;
  }
  forgotForm.reset();
  forgotForm.hidden = true;
  say('Si cette adresse est enregistrée, un e-mail vient d\'être envoyé.');
});

passwordForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  const password = passwordForm.elements.password.value;
  if (password.length < 6) {
    say('Mot de passe trop court : 6 caractères minimum.');
    return;
  }
  if (password !== passwordForm.elements.confirm.value) {
    say('Les deux mots de passe ne correspondent pas.');
    return;
  }
  const submit = passwordForm.querySelector('button[type="submit"]');
  submit.disabled = true;
  say('Enregistrement…');
  const { data, error } = await supabase.auth.updateUser({ password });
  submit.disabled = false;
  if (error) {
    if (error.code === 'same_password') say('Choisissez un mot de passe différent de l\'ancien.');
    else if (error.code === 'weak_password') say('Mot de passe trop court : 6 caractères minimum.');
    else say('Impossible d\'enregistrer le mot de passe. Réessayez ou demandez un nouveau lien.');
    return;
  }
  passwordForm.reset();
  recovering = false;
  say('Mot de passe modifié.');
  await showSession({ user: data.user });
});

logoutBtn.addEventListener('click', async () => {
  await supabase.auth.signOut();
  // À la prochaine connexion, on repart de l'accueil.
  history.replaceState(null, '', location.pathname + location.search);
  say('Vous êtes déconnecté.');
});

// ---------- Chargement des données ----------

// Toujours relire la base. Un seul chargement à la fois : un appel pendant un chargement
// en relance un seul après lui, et sa promesse ne se résout qu'une fois les données à jour.
let loading = null;
let reloadAgain = false;
function load() {
  if (loading) {
    reloadAgain = true;
    return loading;
  }
  loading = (async () => {
    do {
      reloadAgain = false;
      await fetchAndRender();
    } while (reloadAgain);
  })().finally(() => { loading = null; });
  return loading;
}

const pending = new Set(); // idées dont la réservation / l'annulation est en cours d'envoi

async function fetchAndRender() {
  const [profiles, items, reservations, extras, contributions] = await Promise.all([
    supabase.from('profiles').select('id, display_name').order('display_name'),
    supabase.from('items').select('id, owner_id, title, url, note, price_eur, category, image_path, image_url').order('created_at'),
    // La base ne renvoie JAMAIS les réservations sur mes propres cadeaux, ni le nom
    // de l'auteur d'une réservation anonyme d'un autre (reserved_by = null).
    supabase.rpc('visible_reservations'),
    // Idem : jamais les cadeaux hors liste prévus pour moi (RLS).
    supabase.from('extra_gifts').select('id, recipient_id, author_id, note').order('created_at'),
    // Participations à un cadeau commun : même secret que les réservations.
    supabase.rpc('visible_contributions'),
  ]);
  if (recovering) return; // un lien de réinitialisation est arrivé pendant le chargement
  const error = profiles.error || items.error || reservations.error || extras.error || contributions.error;
  if (error) {
    sayRetry('Erreur de chargement.', error, load);
    return;
  }

  // Pas de Profil : la base ne renvoie aucune Liste ; on propose les Profils libres.
  if (!profiles.data.some((p) => p.id === me)) {
    setAppVisible(false);
    await showClaim();
    return;
  }
  claimView.hidden = true;

  const names = new Map(profiles.data.map((p) => [p.id, p.display_name]));
  const reservedBy = new Map(reservations.data.map((r) => [r.item_id, r]));
  const others = profiles.data.filter((p) => p.id !== me);
  const contribs = new Map(); // item_id -> participations (pas Map.groupBy : vieux Safari)
  for (const c of contributions.data) contribs.set(c.item_id, [...(contribs.get(c.item_id) ?? []), c]);

  try {
    renderHome(others, items.data, reservedBy, extras.data, contribs);
    renderMine(items.data.filter((i) => i.owner_id === me));
    renderFamily(others, items.data, names, reservedBy, extras.data, contribs);
  } catch (e) {
    // Ex. vieil index.html en cache sans les blocs attendus : message plutôt qu'un écran vide.
    sayRetry('Erreur d\'affichage. Rechargez la page.', e, () => location.reload());
    return;
  }

  if (appView.hidden) {
    showNews(names); // ouverture ou rechargement de l'appli seulement : la carte reste pendant la session
    // Première arrivée dans l'application : l'accueil, sauf lien direct vers un écran.
    let route = currentRoute();
    if (!route) {
      route = DEFAULT_ROUTE;
      history.replaceState(null, '', `${location.pathname}${location.search}#${route}`);
    }
    setAppVisible(true);
    showRoute(route);
  }
}

// « Depuis votre dernière visite » : qui a pris quoi, qui a ajouté des idées. La base
// (recent_activity_v2) n'envoie jamais rien sur ma liste ni pour moi, ni mes propres
// actions, ni l'auteur d'une réservation anonyme.
const newsDate = new Intl.DateTimeFormat('fr-FR', { weekday: 'short', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
async function showNews(names) {
  const box = $('news');
  if (!box) return; // vieil index.html en cache
  box.replaceChildren(); // autre compte sur le même appareil : rien de l'ancien
  const key = `lastSeen:${me}`;
  const since = localStorage.getItem(key) ?? new Date(Date.now() - 30 * 864e5).toISOString(); // 1re visite : 30 jours
  const { data, error } = await supabase.rpc('recent_activity_v2', { since });
  if (error) return console.error(error); // pas bloquant : le reste de l'appli marche
  if (!data.length) {
    box.replaceChildren(el('p', { className: 'hint', textContent: 'Rien de nouveau depuis votre dernière visite.' }));
    return;
  }
  const list = el('ul', { className: 'news-list' });
  const added = new Map(); // idées ajoutées : une ligne par personne (« Adèle a ajouté 3 idées »)
  for (const a of data) {
    const who = (a.actor_id && names.get(a.actor_id)) || 'Quelqu\'un';
    const forWhom = names.get(a.recipient_id) ?? 'quelqu\'un';
    if (a.kind === 'item') {
      const g = added.get(a.actor_id);
      if (g) {
        g.span.textContent = `${who} a ajouté ${++g.n} idées à sa liste`;
        continue;
      }
    }
    const text = a.kind === 'item' ? `${who} a ajouté « ${a.item_title} » à sa liste`
      : a.kind === 'extra'
      ? `${who} prévoit un cadeau hors liste pour ${forWhom}`
      : `${who} a pris « ${a.item_title} » pour ${forWhom}`;
    const span = el('span', { textContent: text });
    if (a.kind === 'item') added.set(a.actor_id, { n: 1, span });
    list.append(el('li', {},
      span,
      el('time', { className: 'news-date', dateTime: a.created_at, textContent: newsDate.format(new Date(a.created_at)) })));
  }
  // Fermée : reste masquée pour la session (showNews n'est rappelée qu'à l'ouverture de l'appli).
  const close = button('×', () => { box.replaceChildren(); $('home-title').focus(); }, 'news-close', 'Fermer');
  box.replaceChildren(el('aside', { className: 'card news' },
    close, el('h3', { textContent: 'Depuis votre dernière visite' }), list));
  // Heure de la base (pas l'horloge du téléphone) : rien n'est sauté ni montré deux fois.
  localStorage.setItem(key, data[0].created_at);
}

const plural = (n, one, many) => `${n} ${n > 1 ? many : one}`;

// Accueil : ce que JE prévois d'offrir, regroupé par destinataire.
// N'utilise que mes Réservations et mes Cadeaux hors liste pour les autres :
// rien sur ma propre Liste (la base ne le renvoie d'ailleurs jamais, INV-1).
function renderHome(people, items, reservedBy, extras, contribs) {
  const container = $('home-list');
  container.replaceChildren();
  let total = 0;
  let recipients = 0;
  let budget = 0;
  let priced = 0;
  for (const person of people) {
    const reserved = items.filter((i) => i.owner_id === person.id && reservedBy.get(i.id)?.reserved_by === me);
    const gifts = extras.filter((g) => g.recipient_id === person.id && g.author_id === me);
    const joined = items.filter((i) => i.owner_id === person.id && contribs.get(i.id)?.some((c) => c.user_id === me));
    const count = reserved.length + gifts.length + joined.length;
    if (!count) continue;
    total += count;
    recipients += 1;
    for (const item of reserved) {
      if (item.price_eur != null) {
        budget += Number(item.price_eur);
        priced += 1;
      }
    }

    const list = el('ul', { className: 'items' });
    for (const item of reserved) {
      list.append(el('li', { className: 'item' },
        el('span', { className: 'tag', textContent: 'Sur sa liste' }),
        itemDetails(item)));
    }
    for (const item of joined) {
      list.append(el('li', { className: 'item' },
        el('span', { className: 'tag', textContent: 'Cadeau commun' }),
        itemDetails(item)));
    }
    for (const gift of gifts) {
      list.append(el('li', { className: 'item' },
        el('span', { className: 'tag tag-extra', textContent: 'Hors liste' }),
        el('div', { className: 'item-details' },
          el('span', { className: gift.note ? 'item-title' : 'item-note', textContent: gift.note || 'Cadeau surprise, sans note' }))));
    }
    container.append(el('article', { className: 'card person-gifts' },
      el('header', { className: 'person-gifts-head' },
        el('h3', { textContent: person.display_name }),
        el('span', { className: 'count', textContent: plural(count, 'cadeau', 'cadeaux') })),
      list,
      button(`Voir la liste de ${person.display_name}`, () => {
        personToOpen = person.id;
        goTo('famille');
      }, 'btn btn-link')));
  }

  const summary = $('home-summary');
  const budgetEl = $('home-budget');
  budgetEl.hidden = !priced;
  budgetEl.textContent = priced
    ? `Budget estimé : ≈ ${formatEuros(budget)} (estimation, d'après ${plural(priced, 'idée réservée avec un prix', 'idées réservées avec un prix')})`
    : '';
  if (!total) {
    summary.textContent = '';
    container.append(el('div', { className: 'card empty-state' },
      el('p', { className: 'empty-title', textContent: 'Vous n\'avez encore rien prévu.' }),
      el('p', { className: 'hint', textContent: 'Ouvrez la liste d\'un proche et choisissez « Je m\'en occupe », ou prévoyez un cadeau hors liste.' }),
      button('Voir les listes de la famille', () => goTo('famille'), 'btn btn-primary')));
    return;
  }
  summary.textContent = `${plural(total, 'cadeau prévu', 'cadeaux prévus')} pour ${plural(recipients, 'personne', 'personnes')}.`;
}

const euros = new Intl.NumberFormat('fr-FR', { style: 'currency', currency: 'EUR', maximumFractionDigits: 2, minimumFractionDigits: 0 });
const formatEuros = (n) => euros.format(n);

// Ordre fixe des catégories (identique à la contrainte de la base) ; sans catégorie en dernier.
const CATEGORIES = ['Livres', 'Mangas & BD', 'Lego', 'Jeux de société', 'Jeux vidéo',
  'Vêtements & accessoires', 'Sport & plein air', 'Sorties & expériences',
  'Maison & tech', 'Cuisine', 'Loisirs créatifs', 'Beauté & bien-être', 'Autre'];
const categoryRank = (c) => (c && CATEGORIES.includes(c) ? CATEGORIES.indexOf(c) : CATEGORIES.length);

// Idée sans photo : une tuile avec l'icône de sa catégorie, pour des listes régulières.
const CATEGORY_ICONS = { 'Livres': '📚', 'Mangas & BD': '💬', 'Lego': '🧱', 'Jeux de société': '🎲',
  'Jeux vidéo': '🎮', 'Vêtements & accessoires': '🧣', 'Sport & plein air': '⚽', 'Sorties & expériences': '🎟️',
  'Maison & tech': '💡', 'Cuisine': '🍳', 'Loisirs créatifs': '🎨', 'Beauté & bien-être': '🌸' };
const imageUrl = (path) => supabase.storage.from('item-images').getPublicUrl(path).data.publicUrl;

function itemThumb(item) {
  const tile = () => {
    const t = el('span', { className: 'thumb thumb-icon', textContent: CATEGORY_ICONS[item.category] ?? '🎁' });
    t.setAttribute('aria-hidden', 'true');
    return t;
  };
  // Photo envoyée > image trouvée sur le lien (fonction link-image) > icône de la catégorie.
  const url = item.image_path ? imageUrl(item.image_path) : item.image_url;
  if (!url) return tile();
  // Agrandir = ouvrir l'image seule dans un nouvel onglet.
  const link = el('a', { className: 'thumb', href: url, target: '_blank', rel: 'noopener noreferrer' },
    el('img', { src: url, alt: item.title, loading: 'lazy', decoding: 'async', width: 64, height: 64,
      referrerPolicy: 'no-referrer', onerror: () => link.replaceWith(tile()) })); // image d'un autre site : peut disparaître
  link.setAttribute('aria-label', `Agrandir la photo : ${item.title}`);
  return link;
}

function itemDetails(item, { showCategory = true } = {}) {
  const parts = [el('span', { className: 'item-title', textContent: item.title })];
  const meta = [];
  if (showCategory && item.category) meta.push(el('span', { className: 'chip', textContent: item.category }));
  if (item.price_eur != null) meta.push(el('span', { className: 'price', textContent: `≈ ${formatEuros(Number(item.price_eur))}` }));
  if (meta.length) parts.push(el('span', { className: 'item-meta' }, ...meta));
  const url = item.url && safeUrl(item.url);
  if (url) {
    parts.push(el('a', { href: url, target: '_blank', rel: 'noopener noreferrer', textContent: 'Voir le lien' }));
  }
  if (item.note) parts.push(el('span', { className: 'item-note', textContent: item.note }));
  return el('div', { className: 'item-body' }, itemThumb(item), el('div', { className: 'item-details' }, ...parts));
}

function renderMine(items) {
  // Rechargement en arrière-plan : ne pas effacer une modification en cours.
  if (closeEdit) return;
  const list = $('my-items');
  list.replaceChildren();
  closeEdit = null;
  $('my-items-title').textContent = `Mes idées (${items.length})`;
  if (!items.length) {
    list.append(el('li', { className: 'empty', textContent: 'Votre liste est vide pour l\'instant.' }));
    return;
  }
  for (const item of items) {
    const li = el('li', { className: 'item' });
    li.dataset.id = item.id;
    const edit = button('Modifier', () => startEdit(item, li, edit), undefined, `Modifier « ${item.title} »`);
    li.append(
      itemDetails(item),
      el('div', { className: 'actions' },
        edit,
        button('Supprimer', () => removeItem(item), 'btn btn-danger', `Supprimer « ${item.title} »`),
      ),
    );
    list.append(li);
  }
}

function renderFamily(people, items, names, reservedBy, extras, contribs) {
  const container = $('family-lists');
  // Garde ouvertes les listes que l'utilisateur avait dépliées.
  const open = new Set([...container.querySelectorAll('details[open]')].map((d) => d.dataset.person));
  // Une liste où un formulaire hors liste est ouvert est gardée telle quelle.
  const withForm = new Map([...container.querySelectorAll('details')]
    .filter((d) => d.querySelector('form')).map((d) => [d.dataset.person, d]));
  // Le focus revient au même endroit après le rechargement (bouton de l'idée, sinon le nom).
  const active = document.activeElement;
  const focusPerson = container.contains(active) ? active.closest('details')?.dataset.person : null;
  const focusItem = focusPerson ? active.closest('li[data-id]')?.dataset.id : null;
  container.replaceChildren();
  for (const person of people) {
    if (withForm.has(person.id)) {
      container.append(withForm.get(person.id));
      continue;
    }
    // Triées par catégorie puis par ordre d'ajout (tri stable : items arrive déjà par created_at).
    const theirs = items.filter((i) => i.owner_id === person.id)
      .sort((a, b) => categoryRank(a.category) - categoryRank(b.category));
    const grouped = theirs.some((i) => i.category);
    const list = el('ul', { className: 'items' });
    if (!theirs.length) {
      list.append(el('li', { className: 'empty', textContent: 'Rien pour l\'instant.' }));
    }
    let lastCategory;
    for (const item of theirs) {
      const category = item.category || 'Sans catégorie';
      if (grouped && category !== lastCategory) {
        list.append(el('li', { className: 'category-heading', textContent: category }));
        lastCategory = category;
      }
      const r = reservedBy.get(item.id);
      const by = r?.reserved_by;
      const together = contribs.get(item.id) ?? [];
      const joined = together.some((c) => c.user_id === me);
      let action;
      if (!r) {
        action = el('div', { className: 'actions' },
          button('Je m\'en occupe', (e) => reserve(item, false, e.currentTarget), 'btn btn-primary', `Je m'en occupe : « ${item.title} »`),
          button('Anonyme', (e) => reserve(item, true, e.currentTarget), undefined,
            `Je m'en occupe (anonyme) : « ${item.title} »`),
        );
      } else if (by === me) {
        action = el('div', { className: 'actions' },
          el('span', { className: 'badge badge-mine', textContent: r.anonymous ? 'Pris par vous (anonyme)' : 'Pris par vous' }),
          button('Annuler', (e) => unreserve(item, e.currentTarget), undefined, `Annuler ma réservation : « ${item.title} »`),
        );
      } else {
        // Réservation anonyme d'un autre : la base ne renvoie pas son nom.
        action = el('div', { className: 'actions' },
          el('span', { className: 'badge', textContent: by ? `Pris par ${names.get(by) ?? 'quelqu\'un'}` : 'Pris' }));
        if (!joined) action.append(
          button('Participer', (e) => contribute(item, false, e.currentTarget), undefined, `Participer au cadeau commun : « ${item.title} »`),
          button('Anonyme', (e) => contribute(item, true, e.currentTarget), undefined, `Participer (anonyme) : « ${item.title} »`));
      }
      // Ma participation reste annulable même si la réservation a été annulée entre-temps.
      if (joined) action.append(
        el('span', { className: 'badge badge-mine', textContent: 'Vous participez' }),
        button('Me retirer', (e) => withdraw(item, e.currentTarget), undefined, `Ne plus participer : « ${item.title} »`));
      // Envoi en cours : boutons bloqués même si un rechargement redessine la liste entre-temps.
      if (pending.has(item.id)) for (const b of action.querySelectorAll('button')) b.disabled = true;
      const body = itemDetails(item, { showCategory: !grouped });
      if (together.length) {
        // Participant anonyme : la base ne renvoie pas son nom.
        const anon = together.filter((c) => !c.user_id).length;
        const who = together.filter((c) => c.user_id)
          .map((c) => (c.user_id === me ? 'vous' : names.get(c.user_id) ?? 'quelqu\'un'));
        if (anon) who.push(plural(anon, 'anonyme', 'anonymes'));
        body.querySelector('.item-details').append(el('span', { className: 'participants', textContent: `Cadeau commun avec : ${who.join(', ')}` }));
      }
      const li = el('li', { className: 'item' + (r ? ' is-reserved' : '') }, body, action);
      li.dataset.id = item.id;
      list.append(li);
    }
    const details = el('details', { className: 'card person', open: open.has(person.id) },
      el('summary', {}, `${person.display_name} (${theirs.length})`),
      list,
      renderExtras(person, extras.filter((g) => g.recipient_id === person.id), names),
    );
    details.dataset.person = person.id;
    // Dépliée par l'utilisateur : on relit la base pour afficher la dernière version.
    details.querySelector('summary').addEventListener('click', () => { if (!details.open) load(); });
    container.append(details);
    if (person.id === focusPerson) {
      const target = (focusItem && details.querySelector(`li[data-id="${CSS.escape(focusItem)}"] button:not(:disabled)`))
        || details.querySelector('summary');
      target.focus({ preventScroll: true });
    }
  }
}

// Cadeaux hors liste prévus pour une personne (jamais affichés au destinataire).
function renderExtras(person, gifts, names) {
  const box = el('div', { className: 'extras' },
    el('h3', { textContent: 'Cadeaux hors liste' }));
  const list = el('ul', { className: 'items' });
  for (const gift of gifts) {
    const mine = gift.author_id === me;
    const who = mine ? 'Prévu par vous' : `Prévu par ${names.get(gift.author_id) ?? 'quelqu\'un'}`;
    const info = el('div', { className: 'item-details' },
      el('span', { className: 'item-title', textContent: who }),
      gift.note ? el('span', { className: 'item-note', textContent: gift.note }) : null,
    );
    const li = el('li', { className: 'item' }, info);
    if (mine) {
      li.append(el('div', { className: 'actions' },
        button('Modifier', () => li.replaceChildren(extraForm(person, gift)), undefined,
          `Modifier mon cadeau hors liste pour ${person.display_name}`),
        button('Annuler', () => removeExtra(gift), undefined,
          `Annuler mon cadeau hors liste pour ${person.display_name}`),
      ));
    }
    list.append(li);
  }
  if (gifts.length) box.append(list);
  const add = button('J\'offre un cadeau hors liste', () => add.replaceWith(extraForm(person)), 'btn btn-secondary',
    `J'offre un cadeau hors liste à ${person.display_name}`);
  box.append(add);
  return box;
}

// Formulaire de cadeau hors liste : création (gift absent) ou modification.
function extraForm(person, gift) {
  const form = el('form', { className: 'extra-form' });
  const noteId = `extra-note-${person.id}-${gift?.id ?? 'new'}`;
  const note = el('input', { id: noteId, name: 'note', type: 'text', maxLength: 500, autocomplete: 'off', value: gift?.note ?? '' });
  const label = el('label', { htmlFor: noteId }, 'Note ',
    el('span', { className: 'optional', textContent: `(facultatif, visible par tous sauf ${person.display_name})` }));
  const submit = el('button', { type: 'submit', className: 'btn btn-primary', textContent: gift ? 'Enregistrer' : 'Valider' });
  form.append(label, note,
    el('div', { className: 'actions' },
      submit,
      // Formulaire retiré d'abord : sinon renderFamily garde la liste telle quelle.
      button('Annuler', () => { form.remove(); load(); }),
    ),
  );
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    submit.disabled = true;
    const value = note.value.trim() || null;
    const { error } = gift
      ? await supabase.from('extra_gifts').update({ note: value }).eq('id', gift.id)
      : await supabase.from('extra_gifts').insert({ recipient_id: person.id, note: value });
    say(error ? 'Impossible d\'enregistrer. Réessayez.'
      : gift ? 'Cadeau hors liste modifié.' : `Cadeau hors liste noté pour ${person.display_name}.`);
    form.remove();
    await load();
  });
  setTimeout(() => note.focus(), 0);
  return form;
}

async function removeExtra(gift) {
  const { error } = await supabase.from('extra_gifts').delete()
    .eq('id', gift.id).eq('author_id', me);
  say(error ? 'Impossible d\'annuler. Réessayez.' : 'Cadeau hors liste annulé.');
  await load();
}

// ---------- Réclamer son Profil ----------

async function showClaim() {
  const { data, error } = await supabase.from('family_members').select('id, display_name').order('display_name');
  if (recovering) return;
  if (error) {
    sayRetry('Erreur de chargement.', error, showClaim);
    return;
  }
  const list = $('claim-list');
  list.replaceChildren();
  if (!data.length) {
    list.append(el('li', { className: 'empty', textContent: 'Aucun prénom disponible. Prévenez l\'organisateur.' }));
  }
  for (const member of data) {
    list.append(el('li', {}, button(member.display_name, () => claim(member))));
  }
  claimView.hidden = false;
}

async function claim(member) {
  if (!confirm(`Êtes-vous sûr d'être ${member.display_name} ?`)) return;
  const { error } = await supabase.rpc('claim_member', { member_id: member.id });
  // P0001 : refus explicite de la base (prénom déjà pris, compte qui a déjà un Profil).
  if (error) say(error.code === 'P0001' ? error.message : 'Impossible de choisir ce prénom. Réessayez.');
  else say(`Bienvenue, ${member.display_name} !`);
  await load();
}

// ---------- Ma liste : ajouter / modifier / supprimer ----------

// Modification sur place : la carte de l'idée devient une copie du formulaire d'ajout.
function startEdit(item, li, editBtn) {
  closeEdit?.();
  const card = [...li.childNodes];
  const form = itemForm.cloneNode(true);
  form.className = 'edit-form';
  for (const node of form.querySelectorAll('[id]')) node.id += '-' + item.id;
  for (const label of form.querySelectorAll('label')) label.htmlFor += '-' + item.id;
  form.removeAttribute('id');
  form.setAttribute('aria-labelledby', `item-form-title-${item.id}`);
  form.querySelector('h3').textContent = `Modifier « ${item.title} »`;
  const f = form.elements;
  f.title.value = item.title;
  f.url.value = item.url ?? '';
  f.note.value = item.note ?? '';
  f.category.value = item.category ?? '';
  f.price.value = item.price_eur ?? '';
  form.querySelector('.check').hidden = !item.image_path;
  form.querySelector('[type=submit]').textContent = 'Enregistrer';
  closeEdit = () => { closeEdit = null; li.replaceChildren(...card); };
  form.querySelector('.actions').append(button('Annuler', () => { closeEdit(); editBtn.focus(); }));
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (!(await saveItem(form, item))) return;
    closeEdit = null; // enregistré : la liste peut être redessinée
    await load();
    $('my-items').querySelector(`[data-id="${CSS.escape(String(item.id))}"] .btn`)?.focus();
  });
  li.replaceChildren(form);
  f.title.focus();
}

itemForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  if (!(await saveItem(itemForm))) return;
  itemForm.reset();
  closeEdit?.(); // sinon la nouvelle idée n'apparaîtrait pas
  await load();
});

// Photo : redimensionnée dans le navigateur (800 px max, JPEG 0,8) avant l'envoi.
async function resizeImage(file) {
  const img = await createImageBitmap(file);
  const scale = Math.min(1, 800 / Math.max(img.width, img.height));
  const canvas = el('canvas', { width: Math.round(img.width * scale), height: Math.round(img.height * scale) });
  const ctx = canvas.getContext('2d');
  ctx.fillStyle = '#fff'; // PNG transparent : fond blanc plutôt que noir en JPEG
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
  return new Promise((resolve, reject) => canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('toBlob'))), 'image/jpeg', 0.8));
}

// Lit, vérifie et enregistre une idée : ajout (old absent) ou modification. Renvoie true si c'est fait.
async function saveItem(form, old) {
  const id = old?.id;
  const fields = form.elements; // évite les conflits avec form.id / form.title
  const row = {
    title: fields.title.value.trim(),
    url: fields.url.value.trim() || null,
    note: fields.note.value.trim() || null,
    category: fields.category.value || null,
    price_eur: fields.price.value === '' ? null : Math.round(Number(fields.price.value) * 100) / 100,
  };
  if (!row.title) return false;
  if (fields.price.validity.badInput || row.price_eur != null && !(row.price_eur >= 0 && row.price_eur < 1000000)) {
    say('Le prix estimé doit être un nombre positif.');
    return false;
  }
  if (row.url && !safeUrl(row.url)) {
    say('Le lien doit commencer par http:// ou https://');
    return false;
  }
  const file = fields.image.files[0];
  if (file) {
    say('Envoi de la photo…');
    let blob;
    try {
      blob = await resizeImage(file);
    } catch (e) {
      console.error(e);
      say('Impossible de lire cette photo. Essayez une autre image.');
      return false;
    }
    // Dossier à mon nom : seul endroit où la base me laisse écrire.
    const path = `${me}/${crypto.randomUUID()}.jpg`;
    const { error } = await supabase.storage.from('item-images').upload(path, blob, { contentType: 'image/jpeg' });
    if (error) {
      console.error(error);
      say('Impossible d\'envoyer la photo. Réessayez.');
      return false;
    }
    row.image_path = path;
  } else if (fields.removeImage.checked) {
    row.image_path = null;
  }
  const urlChanged = row.url !== (old?.url ?? null);
  if (urlChanged) row.image_url = null; // l'ancienne image ne correspond plus au lien
  const { data, error } = id
    ? await supabase.from('items').update(row).eq('id', id)
    : await supabase.from('items').insert(row).select('id').single();
  if (error) {
    if (row.image_path) supabase.storage.from('item-images').remove([row.image_path]); // pas d'orpheline
    say('Impossible d\'enregistrer. Réessayez.');
    return false;
  }
  // Ancienne photo remplacée ou retirée : on la supprime (sans bloquer si ça échoue).
  if (old?.image_path && 'image_path' in row) supabase.storage.from('item-images').remove([old.image_path]);
  // Image du lien : cherchée après l'enregistrement, sans le bloquer ni échouer bruyamment.
  const hasPhoto = 'image_path' in row ? row.image_path : old?.image_path;
  if (row.url && !hasPhoto && (urlChanged || !old?.image_url)) linkImage(id ?? data.id, row.url);
  say(id ? 'Idée modifiée.' : 'Idée ajoutée.');
  return true;
}

async function linkImage(id, url) {
  try {
    const { data, error } = await supabase.functions.invoke('link-image', { body: { url } });
    if (error || !data?.image) return;
    const { error: e2 } = await supabase.from('items').update({ image_url: data.image }).eq('id', id).eq('url', url);
    if (!e2) load();
  } catch (e) {
    console.error(e);
  }
}

async function removeItem(item) {
  // Même message pour toutes les idées : ne révèle pas si elle est réservée.
  if (!confirm('Attention, quelqu\'un a peut-être déjà acheté ce cadeau. Supprimer quand même ?')) return;
  const { error } = await supabase.from('items').delete().eq('id', item.id);
  if (!error && item.image_path) supabase.storage.from('item-images').remove([item.image_path]);
  say(error ? 'Impossible de supprimer. Réessayez.' : 'Idée supprimée.');
  closeEdit?.();
  await load();
}

// ---------- Installer l'appli (téléphone, pas déjà installée) ----------
// Pas de service worker : Chrome et Safari installent sans (le site reste en ligne seulement).

const installCard = $('install-card');
const installOpen = $('install-open');
let installPrompt = null; // évènement beforeinstallprompt d'Android Chrome, s'il a été reçu
const installable = matchMedia('(pointer: coarse), (max-width: 36rem)').matches
  && !matchMedia('(display-mode: standalone)').matches && navigator.standalone !== true;
// iPadOS se présente comme un Mac : on le reconnaît à l'écran tactile.
const isIOS = /iPhone|iPad|iPod/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);

function renderInstall() {
  $('install-ios').hidden = !isIOS;
  $('install-android').hidden = isIOS || !!installPrompt;
  $('install-now').hidden = !installPrompt;
}

if (installable && installCard) {
  renderInstall();
  installOpen.hidden = false;
  installCard.hidden = localStorage.getItem('install-later') === '1';
  // Visible seulement dans l'application (#app-view), donc jamais sur l'écran de connexion.
  window.addEventListener('beforeinstallprompt', (e) => {
    e.preventDefault(); // on propose notre bouton « Installer » à la place de la bannière
    installPrompt = e;
    renderInstall();
  });
  $('install-now').addEventListener('click', async () => {
    installPrompt.prompt();
    const { outcome } = await installPrompt.userChoice;
    installPrompt = null; // utilisable une seule fois
    if (outcome === 'accepted') installCard.hidden = installOpen.hidden = true;
    else renderInstall();
  });
  $('install-later').addEventListener('click', () => {
    localStorage.setItem('install-later', '1');
    installCard.hidden = true;
    installOpen.focus();
  });
  installOpen.addEventListener('click', () => {
    installCard.hidden = false;
    installCard.focus();
  });
}

// ---------- Réservations ----------

// Pas d'affichage anticipé : on attend la base, puis on relit ce qui est vraiment enregistré.
// request() renvoie { error } ; message(error) donne le texte à afficher.
async function writeReservation(item, btn, request, message) {
  if (pending.has(item.id)) return;
  pending.add(item.id);
  for (const b of btn.closest('li').querySelectorAll('button')) b.disabled = true;
  say('Enregistrement…');
  let error;
  try {
    ({ error } = await request());
  } catch (e) {
    error = e; // réseau coupé : même message d'échec, et la liste est relue
  }
  pending.delete(item.id);
  say(message(error));
  await load(); // une erreur de chargement remplace le message ci-dessus
  const li = $('family-lists').querySelector(`li[data-id="${CSS.escape(String(item.id))}"]`);
  (li?.querySelector('button') ?? li?.closest('details')?.querySelector('summary'))?.focus({ preventScroll: true });
}

function reserve(item, anonymous, btn) {
  // reserved_by est rempli par la base (auth.uid()).
  return writeReservation(item, btn,
    () => supabase.from('reservations').insert({ item_id: item.id, anonymous }),
    (error) => (error?.code === '23505' ? 'Trop tard : quelqu\'un vient de le réserver.'
      : error ? 'Impossible de réserver. Réessayez.'
      : `Vous vous occupez de « ${item.title} »${anonymous ? ' (anonyme)' : ''}.`));
}

function unreserve(item, btn) {
  // Filtre sur item_id seul : reserved_by n'est pas lisible ; la politique
  // de suppression limite déjà à mes propres Réservations.
  return writeReservation(item, btn,
    () => supabase.from('reservations').delete().eq('item_id', item.id),
    (error) => (error ? 'Impossible d\'annuler. Réessayez.' : 'Réservation annulée.'));
}

// ---------- Cadeau commun : participer / se retirer ----------

function contribute(item, anonymous, btn) {
  // user_id est rempli par la base (auth.uid()).
  return writeReservation(item, btn,
    () => supabase.from('contributions').insert({ item_id: item.id, anonymous }),
    (error) => (error ? 'Impossible de participer. Réessayez.'
      : `Vous participez à « ${item.title} »${anonymous ? ' (anonyme)' : ''}.`));
}

function withdraw(item, btn) {
  // Filtre sur item_id seul : la politique de suppression limite à mes Participations.
  return writeReservation(item, btn,
    () => supabase.from('contributions').delete().eq('item_id', item.id),
    (error) => (error ? 'Impossible de vous retirer. Réessayez.' : 'Participation retirée.'));
}
