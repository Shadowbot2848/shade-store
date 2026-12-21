'use strict';
// Fonction Vercel : GET /api/roblox/user?username=...
// Appelle les API officielles Roblox (Users + Thumbnails) et renvoie : id, nom exact, nom d'affichage, avatar, lien du profil.
const NAME = /^[A-Za-z0-9_]{3,20}$/;
const USERS_URL = process.env.ROBLOX_USERS_URL || 'https://users.roblox.com/v1/usernames/users';
const THUMBS_URL = process.env.ROBLOX_THUMBS_URL || 'https://thumbnails.roblox.com/v1/users/avatar-headshot';
const cache = new Map();

async function getJson(url, opt = {}) {
  const r = await fetch(url, { ...opt, signal: AbortSignal.timeout(8000),
    headers: { 'content-type': 'application/json', accept: 'application/json' } });
  if (!r.ok) throw new Error('upstream ' + r.status);
  return r.json();
}

async function lookup(username) {
  const key = username.toLowerCase(), hit = cache.get(key);
  if (hit && hit.exp > Date.now()) return hit.value;
  const res = await getJson(USERS_URL, { method: 'POST', body: JSON.stringify({ usernames: [username], excludeBannedUsers: true }) });
  const p = res && res.data && res.data[0];
  let value;
  if (!p || !Number.isInteger(p.id)) value = { error: 'not_found' };
  else {
    let avatarUrl = null;
    try {
      const t = await getJson(`${THUMBS_URL}?userIds=${p.id}&size=150x150&format=Png&isCircular=false`);
      const d = t && t.data && t.data[0];
      if (d && d.state === 'Completed' && /^https:\/\/[^\s"'<>\\]+$/.test(d.imageUrl || '')) avatarUrl = d.imageUrl;
    } catch (_) { /* avatar facultatif */ }
    value = { user: { id: p.id, name: p.name, displayName: p.displayName, verified: !!p.hasVerifiedBadge, avatarUrl,
      profileUrl: `https://www.roblox.com/users/${p.id}/profile` } };
  }
  if (cache.size > 1000) cache.clear();
  cache.set(key, { value, exp: Date.now() + (value.error ? 60e3 : 600e3) });
  return value;
}

async function respond(username) {
  if (!NAME.test(username)) return { code: 400, body: { error: 'invalid_username' }, cache: 'no-store' };
  try {
    const r = await lookup(username);
    if (r.error) return { code: 404, body: { error: 'not_found' }, cache: 'public, s-maxage=60' };
    return { code: 200, body: r.user, cache: 'public, s-maxage=600, stale-while-revalidate=60' };
  } catch (_) { return { code: 503, body: { error: 'upstream_unavailable' }, cache: 'no-store' }; }
}

module.exports = async (req, res) => {
  const username = (new URL(req.url, 'http://x').searchParams.get('username') || '').trim();
  const r = await respond(username);
  res.statusCode = r.code;
  res.setHeader('content-type', 'application/json; charset=utf-8');
  res.setHeader('cache-control', r.cache);
  res.end(JSON.stringify(r.body));
};
