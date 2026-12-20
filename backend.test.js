'use strict';
const test = require('node:test'), assert = require('node:assert/strict'), http = require('http'), fs = require('fs'), path = require('path');
const { createRoblox } = require('../src/roblox');
const config = require('../api/config');

function upstream(opt = {}) {
  const s = http.createServer((req, res) => { let b = ''; req.on('data', c => b += c); req.on('end', () => {
    const j = (c, o) => { res.writeHead(c, { 'content-type': 'application/json' }); res.end(JSON.stringify(o)); };
    if (opt.down) return j(500, {});
    if (req.url === '/users') { const n = JSON.parse(b).usernames[0]; return j(200, { data: n.toLowerCase() === 'builderman' ? [{ hasVerifiedBadge: true, id: 156, name: 'builderman', displayName: 'Builder' }] : [] }); }
    if (req.url.startsWith('/thumbs')) return opt.noAvatar ? j(500, {}) : j(200, { data: [{ state: 'Completed', imageUrl: 'https://tr.rbxcdn.com/a/150/150/AvatarHeadshot/Png' }] });
    j(404, {});
  }); });
  return new Promise(r => s.listen(0, '127.0.0.1', () => { const u = 'http://127.0.0.1:' + s.address().port; r({ s, cfg: { robloxUsersUrl: u + '/users', robloxThumbsUrl: u + '/thumbs', timeoutMs: 2000 } }); }));
}
test('Roblox : trouvé / introuvable / invalide / panne / avatar absent', async () => {
  const up = await upstream(), rb = createRoblox(up.cfg);
  let r = await rb.respond('BUILDERMAN');
  assert.deepEqual([r.code, r.body.id, r.body.name, r.body.displayName], [200, 156, 'builderman', 'Builder']); assert.match(r.body.avatarUrl, /^https:/);
  assert.equal((await rb.respond('personne_xyz')).code, 404); assert.equal((await rb.respond('a')).code, 400); assert.equal((await rb.respond('bad name!')).code, 400);
  up.s.close();
  const down = await upstream({ down: true }); assert.equal((await createRoblox(down.cfg).respond('builderman')).code, 503); down.s.close();
  const na = await upstream({ noAvatar: true }); r = await createRoblox(na.cfg).respond('builderman'); assert.equal(r.code, 200); assert.equal(r.body.avatarUrl, null); na.s.close();
});
function call(env) {
  const old = { ...process.env }; Object.assign(process.env, env);
  const res = { h: {}, setHeader(k, v) { this.h[k] = v; }, end(b) { this.body = b; } };
  try { config({}, res); } finally { for (const k of ['SUPABASE_URL', 'SUPABASE_ANON_KEY']) { if (old[k] === undefined) delete process.env[k]; else process.env[k] = old[k]; } }
  return res;
}
test('/api/config : configuré / manquant / clé secrète refusée', () => {
  const b64 = o => Buffer.from(JSON.stringify(o)).toString('base64url'), jwt = role => `${b64({ alg: 'HS256' })}.${b64({ role })}.sig`;
  let r = call({ SUPABASE_URL: 'https://abcd.supabase.co/', SUPABASE_ANON_KEY: jwt('anon') });
  assert.equal(r.statusCode, 200); assert.deepEqual(JSON.parse(r.body), { url: 'https://abcd.supabase.co', anonKey: jwt('anon') });
  assert.equal(call({ SUPABASE_URL: '', SUPABASE_ANON_KEY: '' }).statusCode, 404);
  assert.equal(call({ SUPABASE_URL: 'https://abcd.supabase.co', SUPABASE_ANON_KEY: jwt('service_role') }).statusCode, 500);
  assert.equal(call({ SUPABASE_URL: 'https://abcd.supabase.co', SUPABASE_ANON_KEY: 'sb_secret_xxx' }).statusCode, 500);
  assert.equal(call({ SUPABASE_URL: 'http://evil.example', SUPABASE_ANON_KEY: 'k' }).statusCode, 404);
});
test('SQL : contrôles statiques du schéma', () => {
  const sql = fs.readFileSync(path.join(__dirname, '..', 'supabase', 'schema.sql'), 'utf8').replace(/--[^\n]*/g, '');
  assert.equal(sql.split('$$').length % 2, 1); assert.equal(sql.split('(').length, sql.split(')').length);
  const tables = [...sql.matchAll(/create table if not exists public\.(\w+)/g)].map(m => m[1]);
  for (const t of tables) assert.match(sql, new RegExp(`alter table public\\.${t}\\s+enable row level security`), t);
  const fns = new Set([...sql.matchAll(/create or replace function public\.(\w+)/g)].map(m => m[1]));
  for (const m of sql.matchAll(/on function public\.(\w+)\(/g)) assert.ok(fns.has(m[1]), m[1]);
  assert.match(sql, /\bbegin;[\s\S]*\bcommit;/); assert.equal((sql.match(/\('gamepass','/g) || []).length, 8); assert.equal((sql.match(/\('fruit','/g) || []).length, 42);
});
