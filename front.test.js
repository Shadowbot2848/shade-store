'use strict';
// Test d'intégration du front : exécute le vrai public/index.html dans un faux navigateur avec un faux client Supabase.
const test = require('node:test'), assert = require('node:assert/strict'), vm = require('vm'), fs = require('fs'), path = require('path');
const html = fs.readFileSync(path.join(__dirname, '..', 'public', 'index.html'), 'utf8');
const code = html.slice(html.lastIndexOf('<script>') + 8, html.lastIndexOf('</script>'));

const J = x => JSON.parse(JSON.stringify(x));
function makeEnv(rpcImpl, tables = {}, cfgOk = true) {
  const els = {}, opened = [], calls = [], listeners = {};
  const stub = id => {
    const store = { classList: { toggle() {}, add() {}, remove() {} }, style: {}, value: '', textContent: '', innerHTML: '', hidden: false, checked: false, children: [], parentNode: null };
    return new Proxy(function () {}, {
      get(_, k) { if (k in store) return store[k]; if (k === 'querySelector') return () => stub('q'); if (k === 'querySelectorAll') return () => []; if (k === 'getAttribute') return n => store['attr:' + n] ?? null;
        if (k === 'addEventListener') return (ev, fn) => { (listeners[id] = listeners[id] || {})[ev] = fn; }; return () => {}; },
      set(_, k, v) { store[k] = v; return true; }, apply() { return undefined; },
    });
  };
  const doc = { getElementById: id => els[id] || (els[id] = stub(id)), querySelectorAll: () => [], addEventListener() {}, hidden: false,
    createElement: () => ({ set textContent(v) { this._t = v; }, get innerHTML() { return String(this._t).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;'); } }) };
  const builder = (table) => { const b = { select() { return b; }, eq() { return b; }, order() { return b; }, limit() { return b; }, then(res, rej) { return Promise.resolve({ data: tables[table] || [], error: null }).then(res, rej); } }; return b; };
  let authCb = null;
  const client = { auth: { onAuthStateChange(cb) { authCb = cb; }, getSession: () => Promise.resolve({ data: { session: null } }), signInWithOtp: a => { calls.push(['otp', a]); return Promise.resolve({ error: null }); },
    verifyOtp: a => { calls.push(['verify', a]); return Promise.resolve({ error: null }); }, signOut: () => Promise.resolve({}) },
    from: builder, rpc(name, args) { calls.push([name, args]); return Promise.resolve(rpcImpl(name, args)); } };
  const win = { supabase: { createClient: () => client }, location: { hash: '' }, addEventListener() {}, open: (...a) => opened.push(a), alert() {} };
  const store = new Map();
  const ctx = vm.createContext({ window: win, document: doc, location: win.location, localStorage: { getItem: k => store.get(k) ?? null, setItem: (k, v) => store.set(k, v), removeItem: k => store.delete(k) },
    navigator: { clipboard: { writeText() {} } }, fetch: async () => cfgOk ? ({ ok: true, json: async () => ({ url: 'https://x.supabase.co', anonKey: 'anon' }) }) : ({ ok: false, json: async () => ({}) }), setTimeout, setInterval: () => 0, clearTimeout, Promise, console, encodeURIComponent, Date, Math, JSON, Number, String, Object, RegExp, Array });
  ctx.window.window = win; vm.runInContext(code, ctx);
  return { ctx, els, opened, calls, signIn: s => authCb('SIGNED_IN', s), run: src => vm.runInContext(src, ctx) };
}
const tick = () => new Promise(r => setTimeout(r, 20));
const okRpc = (name) => ({ data: name === 'is_admin' ? false : name === 'my_discount_status' ? { member: false, validated: 0, eligible: false } : null, error: null });

test('le site démarre avec Supabase et synchronise les prix', async () => {
  const e = makeEnv(okRpc, { products: [{ kind: 'fruit', slug: 'dragon', price_physical: 99999, price_permanent: null, active: true }, { kind: 'gamepass', slug: 'notifier', price: 12345, active: true }] });
  await tick();
  assert.equal(e.run('fr("dragon").ph'), 99999); assert.equal(e.run('fr("dragon").pm'), null); assert.equal(e.run('GP.filter(function(g){return g.id==="notifier"})[0].p'), 12345);
});

test('commande invité : articles envoyés au serveur, message WhatsApp avec les totaux serveur', async () => {
  const e = makeEnv((name, args) => name === 'create_order' ? { error: null, data: { code: 'SH-ABC234', total: 33000, discount: 0, subtotal: 33000,
    items: [{ qty: 1, name: 'Dragon', variant: 'permanent', line_total: 27000 }, { qty: 2, name: '1000 Robux', variant: null, line_total: 19000 }] } } : okRpc(name));
  await tick();
  e.run('cart={"fr_dragon:m":1,"c1000":2,"gp_notifier":1,"r3":1}; $("user").value="Builderman"; uconf=true; ufound=true; $("ok").checked=true; $("cname").value="Aristide"; pay="Wave"; chan="wa";');
  e.run('$("send").onclick.call($("send"))'); await tick();
  const call = e.calls.find(c => c[0] === 'create_order')[1];
  assert.deepEqual(J(call.p_items), [{ t: 'fruit', k: 'dragon', v: 'permanent', q: 1 }, { t: 'robux', r: 1000, q: 2 }, { t: 'gamepass', k: 'notifier', q: 1 }, { t: 'robux', r: 40, q: 1 }]);
  assert.equal(call.p_payment, 'wave'); assert.equal(call.p_channel, 'whatsapp'); assert.equal(call.p_username, 'Builderman');
  const msg = e.run('$("rtxt").value'); assert.match(msg, /SH-ABC234/); assert.match(msg, /Pseudo Roblox : Builderman/); assert.match(msg, /Dragon \(Permanent\)/); assert.match(msg, /Paiement : Wave/);
  assert.match(e.opened[0][0], /^https:\/\/wa\.me\/22605270325\?text=/); assert.equal(e.run('Object.keys(cart).length'), 0);
});

test('erreur serveur : message clair, aucune ouverture WhatsApp', async () => {
  const e = makeEnv((name) => name === 'create_order' ? { data: null, error: { message: 'unknown_product' } } : okRpc(name)); await tick();
  e.run('cart={"gp_notifier":1}; $("user").value="Builderman"; uconf=true; $("ok").checked=true;');
  e.run('$("send").onclick.call($("send"))'); await tick();
  assert.match(e.run('$("ferr").textContent'), /plus disponible/); assert.equal(e.opened.length, 0); assert.equal(e.run('Object.keys(cart).length'), 1);
});

test('compte : code par e-mail, vérification, remise membre et accès admin', async () => {
  const e = makeEnv((name) => name === 'my_discount_status' ? { error: null, data: { member: true, validated: 4, eligible: true } } : name === 'is_admin' ? { error: null, data: true } : okRpc(name)); await tick();
  e.run('$("ac").value="Client@Mail.com"'); e.run('$("areq").onclick.call($("areq"))'); await tick();
  assert.deepEqual(J(e.calls.find(c => c[0] === 'otp')[1]), { email: 'client@mail.com', options: { shouldCreateUser: true } });
  e.run('$("acode").value="123456"'); e.run('$("aok").onclick.call($("aok"))'); await tick();
  assert.deepEqual(J(e.calls.find(c => c[0] === 'verify')[1]), { email: 'client@mail.com', token: '123456', type: 'email' });
  e.run('$("ac").value="0527"'); e.run('$("areq").onclick.call($("areq"))'); await tick();
  assert.match(e.run('$("aerr").textContent'), /indicatif/);
  e.signIn({ user: { id: 'u1', email: 'client@mail.com' } }); await tick(); await tick();
  assert.equal(e.run('ADMIN'), true); assert.equal(e.run('getAcct().c'), 'client@mail.com');
  e.run('cart={"fr_dragon:m":1,"fr_rocket:p":1}'); // Dragon 27 000 (éligible), Rocket gratuit
  assert.equal(e.run('calc().d'), 2700); assert.equal(e.run('calc().tot'), 24300);
});

test('suivi (RPC) et administration : liste + changement d’état', async () => {
  const e = makeEnv((name, args) => name === 'track_order' ? { error: null, data: { code: args.p_code, status: 'delivering', total: 5000, updated_at: '2030-01-01T10:00:00Z', items: [{ name: 'Dragon', qty: 1 }] } }
    : name === 'is_admin' ? { error: null, data: true } : name === 'admin_set_order_status' ? { error: null, data: {} } : okRpc(name),
    { orders: [{ id: 'o1', code: 'SH-ABC234', created_at: '2030-01-01T10:00:00Z', roblox_username: 'Builderman', customer_name: null, member_contact: null, payment_method: 'wave', contact_channel: 'messenger', total: 5000, discount: 0, status: 'received', order_items: [{ name: 'Dragon', variant: 'permanent', qty: 1 }] }] });
  await tick();
  e.run('$("oid").value="sh-abc234"'); e.run('$("find").onclick.call($("find"))'); await tick();
  const res = e.run('$("res").innerHTML'); assert.match(res, /SH-ABC234/); assert.match(res, /class="on"/);
  e.run('$("oid").value="SH-12"'); e.run('$("find").onclick.call($("find"))'); assert.match(e.run('$("res").innerHTML'), /invalide/);
  e.signIn({ user: { id: 'admin1', email: 'owner@mail.com' } }); await tick(); await tick();
  e.run('loadAdmin()'); await tick();
  const list = e.run('$("adm-list").innerHTML'); assert.match(list, /SH-ABC234/); assert.match(list, /@Builderman/); assert.match(list, /invité/); assert.match(list, /Messenger/);
  e.run('SB.rpc("admin_set_order_status",{p_order_id:"o1",p_status:"delivered"})'); assert.deepEqual(J(e.calls.filter(c => c[0] === 'admin_set_order_status').pop()[1]), { p_order_id: 'o1', p_status: 'delivered' });
});

test('sans configuration Supabase : le site reste utilisable (mode local, commande WhatsApp)', async () => {
  const e = makeEnv(okRpc, {}, false); await tick();
  assert.equal(e.run('SB'), null);
  e.run('cart={"r3":1}; $("user").value="Builderman"; uconf=true; $("ok").checked=true; pay="Orange Money"; chan="wa";');
  e.run('$("send").onclick.call($("send"))');
  assert.match(e.opened[0][0], /^https:\/\/wa\.me\/22605270325\?text=/); assert.equal(e.run('ORD.length'), 1); assert.equal(e.run('calc().tot'), 0);
  assert.equal(e.calls.filter(c => c[0] === 'create_order').length, 0);
});
