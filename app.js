import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { SUPABASE_URL, SUPABASE_ANON_KEY } from './config.js';

const supabase = createClient(SUPABASE_URL, SUPABASE_ANON_KEY);

const $ = (id) => document.getElementById(id);
const loginView = $('login-view');
const appView = $('app-view');
const logoutBtn = $('logout');
const statusEl = $('status');
const loginForm = $('login-form');
const itemForm = $('item-form');
const fields = itemForm.elements; // évite les conflits avec form.id / form.title

let me = null; // id de l'utilisateur connecté

function say(message) {
  statusEl.textContent = message;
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

// ---------- Authentification ----------

supabase.auth.onAuthStateChange((_event, session) => {
  // Différé : ne pas appeler Supabase directement dans ce callback.
  setTimeout(() => showSession(session), 0);
});

async function showSession(session) {
  const userId = session?.user?.id ?? null;
  if (userId === me && userId !== null) return;
  me = userId;
  loginView.hidden = !!me;
  appView.hidden = !me;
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

logoutBtn.addEventListener('click', async () => {
  await supabase.auth.signOut();
  say('Vous êtes déconnecté.');
});

// ---------- Chargement des données ----------

async function load() {
  const [profiles, items, reservations] = await Promise.all([
    supabase.from('profiles').select('id, display_name').order('display_name'),
    supabase.from('items').select('id, owner_id, title, url, note').order('created_at'),
    // La base ne renvoie JAMAIS les réservations sur mes propres cadeaux (RLS).
    supabase.from('reservations').select('item_id, reserved_by'),
  ]);
  const error = profiles.error || items.error || reservations.error;
  if (error) {
    say('Erreur de chargement. Réessayez dans un instant.');
    return;
  }

  const names = new Map(profiles.data.map((p) => [p.id, p.display_name]));
  const reservedBy = new Map(reservations.data.map((r) => [r.item_id, r.reserved_by]));

  renderMine(items.data.filter((i) => i.owner_id === me));
  renderFamily(profiles.data.filter((p) => p.id !== me), items.data, names, reservedBy);
}

function itemDetails(item) {
  const parts = [el('span', { className: 'item-title', textContent: item.title })];
  const url = item.url && safeUrl(item.url);
  if (url) {
    parts.push(el('a', { href: url, target: '_blank', rel: 'noopener noreferrer', textContent: 'Voir le lien' }));
  }
  if (item.note) parts.push(el('span', { className: 'item-note', textContent: item.note }));
  return el('div', { className: 'item-details' }, ...parts);
}

function renderMine(items) {
  const list = $('my-items');
  list.replaceChildren();
  if (!items.length) {
    list.append(el('li', { className: 'empty', textContent: 'Votre liste est vide pour l\'instant.' }));
    return;
  }
  for (const item of items) {
    list.append(
      el('li', { className: 'item' },
        itemDetails(item),
        el('div', { className: 'actions' },
          button('Modifier', () => startEdit(item), undefined, `Modifier « ${item.title} »`),
          button('Supprimer', () => removeItem(item), 'btn btn-danger', `Supprimer « ${item.title} »`),
        ),
      ),
    );
  }
}

function renderFamily(people, items, names, reservedBy) {
  const container = $('family-lists');
  // Garde ouvertes les listes que l'utilisateur avait dépliées.
  const open = new Set([...container.querySelectorAll('details[open]')].map((d) => d.dataset.person));
  container.replaceChildren();
  for (const person of people) {
    const theirs = items.filter((i) => i.owner_id === person.id);
    const list = el('ul', { className: 'items' });
    if (!theirs.length) {
      list.append(el('li', { className: 'empty', textContent: 'Rien pour l\'instant.' }));
    }
    for (const item of theirs) {
      const by = reservedBy.get(item.id);
      let action;
      if (!by) {
        action = button('Je m\'en occupe', () => reserve(item), 'btn btn-primary', `Je m'en occupe : « ${item.title} »`);
      } else if (by === me) {
        action = el('div', { className: 'actions' },
          el('span', { className: 'badge badge-mine', textContent: 'Réservé par vous' }),
          button('Annuler', () => unreserve(item), undefined, `Annuler ma réservation : « ${item.title} »`),
        );
      } else {
        action = el('span', { className: 'badge', textContent: `Réservé par ${names.get(by) ?? 'quelqu\'un'}` });
      }
      list.append(el('li', { className: 'item' + (by ? ' is-reserved' : '') }, itemDetails(item), action));
    }
    const details = el('details', { className: 'card person', open: open.has(person.id) },
      el('summary', {}, `${person.display_name} (${theirs.length})`),
      list,
    );
    details.dataset.person = person.id;
    container.append(details);
  }
}

// ---------- Ma liste : ajouter / modifier / supprimer ----------

function startEdit(item) {
  fields.id.value = item.id;
  fields.title.value = item.title;
  fields.url.value = item.url ?? '';
  fields.note.value = item.note ?? '';
  $('item-form-title').textContent = 'Modifier l\'idée';
  $('item-submit').textContent = 'Enregistrer';
  $('item-cancel').hidden = false;
  fields.title.focus();
}

function resetForm() {
  itemForm.reset();
  fields.id.value = '';
  $('item-form-title').textContent = 'Ajouter une idée';
  $('item-submit').textContent = 'Ajouter';
  $('item-cancel').hidden = true;
}

$('item-cancel').addEventListener('click', resetForm);

itemForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  const id = fields.id.value;
  const row = {
    title: fields.title.value.trim(),
    url: fields.url.value.trim() || null,
    note: fields.note.value.trim() || null,
  };
  if (!row.title) return;
  if (row.url && !safeUrl(row.url)) {
    say('Le lien doit commencer par http:// ou https://');
    return;
  }
  const { error } = id
    ? await supabase.from('items').update(row).eq('id', id)
    : await supabase.from('items').insert(row);
  if (error) {
    say('Impossible d\'enregistrer. Réessayez.');
    return;
  }
  say(id ? 'Idée modifiée.' : 'Idée ajoutée.');
  resetForm();
  await load();
});

async function removeItem(item) {
  if (!confirm(`Supprimer « ${item.title} » de votre liste ?`)) return;
  const { error } = await supabase.from('items').delete().eq('id', item.id);
  say(error ? 'Impossible de supprimer. Réessayez.' : 'Idée supprimée.');
  if (fields.id.value === String(item.id)) resetForm();
  await load();
}

// ---------- Réservations ----------

async function reserve(item) {
  // reserved_by est rempli par la base (auth.uid()).
  const { error } = await supabase.from('reservations').insert({ item_id: item.id });
  if (error?.code === '23505') say('Trop tard : quelqu\'un vient de le réserver.');
  else if (error) say('Impossible de réserver. Réessayez.');
  else say(`Vous vous occupez de « ${item.title} ».`);
  await load();
}

async function unreserve(item) {
  const { error } = await supabase.from('reservations').delete()
    .eq('item_id', item.id).eq('reserved_by', me);
  say(error ? 'Impossible d\'annuler. Réessayez.' : 'Réservation annulée.');
  await load();
}
