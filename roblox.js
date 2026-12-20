'use strict';
// Appelle les API officielles Roblox : Users (POST /v1/usernames/users) et Thumbnails (avatar-headshot).
const NAME = /^[A-Za-z0-9_]{3,20}$/;
const DEFAULTS = {
  robloxUsersUrl: 'https://users.roblox.com/v1/usernames/users',
  robloxThumbsUrl: 'https://thumbnails.roblox.com/v1/users/avatar-headshot',
  timeoutMs: 8000,
};

function createRoblox(over = {}, fetchFn = fetch) {
  const cfg = { ...DEFAULTS, ...over }, cache = new Map();
  async function json(url, opt = {}) {
    const r = await fetchFn(url, { ...opt, signal: AbortSignal.timeout(cfg.timeoutMs),
      headers: { 'content-type': 'application/json', accept: 'application/json' } });
    if (!r.ok) { const e = new Error('upstream ' + r.status); e.upstream = r.status; throw e; }
    return r.json();
  }
  async function lookup(username) {
    if (!NAME.test(username)) return { error: 'invalid' };
    const key = username.toLowerCase(), hit = cache.get(key);
    if (hit && hit.exp > Date.now()) return hit.value;
    const res = await json(cfg.robloxUsersUrl, { method: 'POST', body: JSON.stringify({ usernames: [username], excludeBannedUsers: true }) });
    const p = res && res.data && res.data[0];
    let value;
    if (!p || !Number.isInteger(p.id)) value = { error: 'not_found' };
    else {
      let avatarUrl = null;
      try {
        const t = await json(`${cfg.robloxThumbsUrl}?userIds=${p.id}&size=150x150&format=Png&isCircular=false`);
        const d = t && t.data && t.data[0];
        if (d && d.state === 'Completed' && /^https:\/\/[^\s"'<>\\]+$/.test(d.imageUrl || '')) avatarUrl = d.imageUrl;
      } catch (_) { /* avatar optionnel : le joueur reste trouvé */ }
      value = { user: { id: p.id, name: p.name, displayName: p.displayName, verified: !!p.hasVerifiedBadge, avatarUrl,
        profileUrl: `https://www.roblox.com/users/${p.id}/profile` } };
    }
    if (cache.size > 2000) cache.clear();
    cache.set(key, { value, exp: Date.now() + (value.error ? 60e3 : 600e3) });
    return value;
  }
  // Traduit le résultat en réponse HTTP (utilisé par le serveur Node ET par la fonction Vercel).
  async function respond(username) {
    try {
      const r = await lookup(username);
      if (r.error === 'invalid') return { code: 400, body: { error: 'invalid_username' }, cache: 'no-store' };
      if (r.error === 'not_found') return { code: 404, body: { error: 'not_found' }, cache: 'public, s-maxage=60' };
      return { code: 200, body: r.user, cache: 'public, s-maxage=600, stale-while-revalidate=60' };
    } catch (_) { return { code: 503, body: { error: 'upstream_unavailable' }, cache: 'no-store' }; }
  }
  return { lookup, respond };
}
module.exports = { createRoblox, NAME };
