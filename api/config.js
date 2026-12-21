'use strict';
// Fonction Vercel : GET /api/config -> { url, anonKey } lus dans les variables d'environnement SUPABASE_URL et SUPABASE_ANON_KEY.
// La clé "anon" (ou "publishable") est publique par conception ; la clé "service_role" / "secret" est REFUSÉE ici.
function isSecretKey(key) {
  if (/^sb_secret_/.test(key)) return true;
  const parts = key.split('.');
  if (parts.length === 3) {
    try { return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8')).role === 'service_role'; } catch (_) { /* pas un JWT lisible */ }
  }
  return false;
}
module.exports = (req, res) => {
  const url = (process.env.SUPABASE_URL || '').trim().replace(/\/+$/, '');
  const key = (process.env.SUPABASE_ANON_KEY || '').trim();
  res.setHeader('content-type', 'application/json; charset=utf-8');
  if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/i.test(url) || !key) {
    res.statusCode = 404; res.setHeader('cache-control', 'no-store');
    return res.end(JSON.stringify({ error: 'not_configured' }));
  }
  if (isSecretKey(key)) {
    res.statusCode = 500; res.setHeader('cache-control', 'no-store');
    return res.end(JSON.stringify({ error: 'secret_key_refused' }));
  }
  res.statusCode = 200; res.setHeader('cache-control', 'public, max-age=300');
  res.end(JSON.stringify({ url, anonKey: key }));
};
module.exports.isSecretKey = isSecretKey;
