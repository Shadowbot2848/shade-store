'use strict';
// Fonction serverless Vercel : GET /api/roblox/user?username=...
const { createRoblox } = require('../../src/roblox');
const roblox = createRoblox();
module.exports = async (req, res) => {
  const username = (new URL(req.url, 'http://x').searchParams.get('username') || '').trim();
  const r = await roblox.respond(username);
  res.statusCode = r.code;
  res.setHeader('content-type', 'application/json; charset=utf-8');
  res.setHeader('cache-control', r.cache);
  res.end(JSON.stringify(r.body));
};
