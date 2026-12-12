// link-image : POST {url} -> {image: "https://..." | null}, l'image produit d'une page (og:image, Amazon…).
// Déployée avec verify_jwt : seul un membre connecté peut l'appeler.
const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const MAX_BYTES = 1_500_000;
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });

const decode = (s: string) =>
  s.replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#0?39;/g, "'").replace(/&#x2F;/gi, '/').replace(/\\\//g, '/');

// Attribut d'une balise <meta>/<link>/<img>, quel que soit l'ordre des attributs.
const attr = (tag: string, name: string) =>
  tag.match(new RegExp(`\\s${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)')`, 'i'))?.slice(1).find((v) => v != null);

export function extractImage(html: string): string | undefined {
  const tags = html.match(/<(?:meta|link|img)\b[^>]*>/gi) ?? [];
  const meta = (key: string) => tags.find((t) => /^<meta/i.test(t) &&
    [attr(t, 'property'), attr(t, 'name')].some((v) => v?.toLowerCase() === key));
  for (const key of ['og:image', 'og:image:secure_url', 'twitter:image', 'twitter:image:src']) {
    const v = meta(key) && attr(meta(key)!, 'content');
    if (v) return v;
  }
  const amazon = tags.find((t) => /id\s*=\s*["']landingImage["']/i.test(t) || /data-old-hires\s*=\s*["']https?:/i.test(t));
  const hires = amazon && (attr(amazon, 'data-old-hires') || attr(amazon, 'src'));
  if (hires && !hires.startsWith('data:')) return hires;
  const json = html.match(/"hiRes"\s*:\s*"(https?:[^"]+)"/)?.[1] ?? html.match(/"large"\s*:\s*"(https?:[^"]+)"/)?.[1];
  if (json) return json;
  const link = tags.find((t) => /^<link/i.test(t) && attr(t, 'rel')?.toLowerCase() === 'image_src');
  return link && attr(link, 'href');
}

async function readHead(res: Response): Promise<string> {
  const reader = res.body?.getReader();
  if (!reader) return '';
  const chunks: Uint8Array[] = [];
  let size = 0;
  while (size < MAX_BYTES) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
    size += value.length;
  }
  reader.cancel().catch(() => {});
  const all = new Uint8Array(size);
  let at = 0;
  for (const c of chunks) { all.set(c, at); at += c.length; }
  return new TextDecoder().decode(all.subarray(0, MAX_BYTES));
}

async function findImage(url: string): Promise<string | null> {
  const res = await fetch(url, {
    redirect: 'follow',
    signal: AbortSignal.timeout(5000),
    headers: {
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36',
      'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'fr-FR,fr;q=0.9,en;q=0.5',
    },
  });
  if (!res.ok || !/html/i.test(res.headers.get('content-type') ?? 'text/html')) return null;
  const found = extractImage(await readHead(res));
  if (!found) return null;
  const abs = new URL(decode(found.trim()), res.url); // relative -> absolue, par rapport à la page finale
  if (abs.protocol === 'http:') abs.protocol = 'https:'; // la colonne n'accepte que https
  return abs.protocol === 'https:' && abs.href.length <= 1000 ? abs.href : null;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return json({ error: 'POST only' }, 405);
  // verify_jwt a vérifié la signature ; on exige en plus un utilisateur (pas la seule clé anon).
  try {
    const payload = JSON.parse(atob(req.headers.get('Authorization')!.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')));
    if (!payload.sub) return json({ error: 'login required' }, 401);
  } catch {
    return json({ error: 'login required' }, 401);
  }
  let url: URL;
  try {
    url = new URL((await req.json()).url);
    if (url.protocol !== 'http:' && url.protocol !== 'https:') throw new Error();
  } catch {
    return json({ error: 'bad url' }, 400);
  }
  try {
    return json({ image: await findImage(url.href) });
  } catch (e) {
    console.log('link-image', url.hostname, String(e));
    return json({ image: null }); // page lente, bloquée ou invalide : pas d'image, pas d'erreur
  }
});
