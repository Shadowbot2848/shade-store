-- =====================================================================================
-- SHADE STORE : schéma Supabase complet
-- Coller TOUT ce script dans Supabase > SQL Editor > New query, puis cliquer sur Run.
-- Réexécutable sans danger : les tables existantes sont conservées et les prix que vous
-- avez déjà modifiés dans la table "products" ne sont jamais écrasés.
-- =====================================================================================
begin;

-- ---------------------------------------------------------------------------
-- 1. TABLES
-- ---------------------------------------------------------------------------

-- Profil des clients ayant un compte vérifié (créé automatiquement à l'inscription)
create table if not exists public.profiles (
  id               uuid primary key references auth.users (id) on delete cascade,
  email            text,
  phone            text,
  display_name     text check (display_name is null or char_length(display_name) <= 60),
  roblox_username  text check (roblox_username is null or roblox_username ~ '^[A-Za-z0-9_]{3,20}$'),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

-- Administrateurs du site (le propriétaire). Aucune lecture ni écriture depuis le navigateur.
create table if not exists public.admins (
  user_id     uuid primary key references auth.users (id) on delete cascade,
  created_at  timestamptz not null default now()
);

-- Réglages modifiables (réduction membre)
create table if not exists public.settings (
  key         text primary key,
  value       jsonb not null,
  updated_at  timestamptz not null default now()
);

-- Catalogue : fruits (prix physique / permanent) et gamepasses. Les Robux sont calculés par robux_price().
create table if not exists public.products (
  id               bigint generated always as identity primary key,
  kind             text not null check (kind in ('fruit', 'gamepass')),
  slug             text not null,
  name             text not null,
  rarity           text,
  price_physical   integer check (price_physical is null or price_physical >= 0),
  price_permanent  integer check (price_permanent is null or price_permanent >= 0),
  price            integer check (price is null or price >= 0),
  active           boolean not null default true,
  sort_order       integer not null default 0,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint products_kind_slug_key unique (kind, slug),
  constraint products_price_shape check (
    (kind = 'fruit' and price is null)
    or (kind = 'gamepass' and price is not null and price_physical is null and price_permanent is null)
  )
);

-- Commandes (membres ET invités). Création uniquement via la fonction create_order().
create table if not exists public.orders (
  id                 uuid primary key default gen_random_uuid(),
  code               text not null unique,
  user_id            uuid references auth.users (id) on delete set null,
  member_contact     text,
  roblox_username    text not null check (roblox_username ~ '^[A-Za-z0-9_]{3,20}$'),
  customer_name      text check (customer_name is null or char_length(customer_name) <= 60),
  note               text check (note is null or char_length(note) <= 500),
  payment_method     text not null check (payment_method in ('orange_money', 'wave')),
  contact_channel    text not null check (contact_channel in ('whatsapp', 'messenger')),
  subtotal           integer not null check (subtotal >= 0),
  discount           integer not null default 0 check (discount >= 0),
  total              integer not null check (total >= 0),
  status             text not null default 'received'
                     check (status in ('received', 'payment_verified', 'delivering', 'delivered', 'cancelled')),
  created_at         timestamptz not null default now(),
  status_updated_at  timestamptz not null default now()
);

create table if not exists public.order_items (
  id            bigint generated always as identity primary key,
  order_id      uuid not null references public.orders (id) on delete cascade,
  kind          text not null check (kind in ('robux', 'fruit', 'gamepass')),
  slug          text,
  name          text not null,
  variant       text check (variant is null or variant in ('physical', 'permanent')),
  robux_amount  integer check (robux_amount is null or robux_amount between 10 and 200000),
  qty           integer not null check (qty between 1 and 20),
  unit_price    integer not null check (unit_price >= 0),
  line_total    integer not null check (line_total >= 0)
);

-- Historique des changements d'état d'une commande
create table if not exists public.order_events (
  id          bigint generated always as identity primary key,
  order_id    uuid not null references public.orders (id) on delete cascade,
  status      text not null,
  changed_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 2. INDEX
-- ---------------------------------------------------------------------------
create index if not exists orders_user_created_idx     on public.orders (user_id, created_at desc);
create index if not exists orders_status_created_idx   on public.orders (status, created_at desc);
create index if not exists orders_username_idx         on public.orders (lower(roblox_username));
create index if not exists orders_created_idx          on public.orders (created_at desc);
create index if not exists order_items_order_idx       on public.order_items (order_id);
create index if not exists order_events_order_idx      on public.order_events (order_id, created_at);
create index if not exists products_kind_sort_idx      on public.products (kind, sort_order);

-- ---------------------------------------------------------------------------
-- 3. FONCTIONS UTILITAIRES
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists profiles_set_updated_at on public.profiles;
create trigger profiles_set_updated_at before update on public.profiles
  for each row execute function public.set_updated_at();

drop trigger if exists products_set_updated_at on public.products;
create trigger products_set_updated_at before update on public.products
  for each row execute function public.set_updated_at();

-- Crée le profil à chaque nouvelle inscription (e-mail ou téléphone vérifié par code)
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, email, phone)
  values (new.id, new.email, nullif(new.phone, ''))
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

insert into public.profiles (id, email, phone)
select u.id, u.email, nullif(u.phone, '') from auth.users u
on conflict (id) do nothing;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.admins a where a.user_id = auth.uid());
$$;

-- Prix des Robux : 10 FCFA par Robux sous 500, puis 9,5 FCFA par Robux (500 -> 4 750, 1 000 -> 9 500)
create or replace function public.robux_price(p_amount integer)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case when p_amount < 500 then p_amount * 10 else round(p_amount * 9.5)::integer end;
$$;

-- ---------------------------------------------------------------------------
-- 4. FONCTIONS MÉTIER
-- ---------------------------------------------------------------------------

-- Remise membre : -10 % sur chaque 5e commande validée, fruits dont le prix unitaire est >= 3 000 FCFA
create or replace function public.my_discount_status()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid    uuid := auth.uid();
  v_cfg    jsonb;
  v_every  integer;
  v_valid  integer;
begin
  if v_uid is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then
    return jsonb_build_object('member', false, 'validated', 0, 'eligible', false);
  end if;
  select s.value into v_cfg from public.settings s where s.key = 'discount';
  v_every := greatest(coalesce((v_cfg ->> 'every')::integer, 5), 1);
  select count(*) into v_valid from public.orders o
   where o.user_id = v_uid and o.status in ('payment_verified', 'delivering', 'delivered');
  return jsonb_build_object(
    'member', true,
    'validated', v_valid,
    'eligible', (v_valid % v_every) = v_every - 1,
    'every', v_every,
    'percent', coalesce((v_cfg ->> 'percent')::integer, 10),
    'min_unit_price', coalesce((v_cfg ->> 'min_unit_price')::integer, 3000)
  );
end;
$$;

-- Création d'une commande : les prix sont TOUJOURS recalculés ici, jamais acceptés depuis le navigateur.
-- p_items : [{"t":"robux","r":1000,"q":1}, {"t":"fruit","k":"dragon","v":"permanent","q":1}, {"t":"gamepass","k":"notifier","q":1}]
create or replace function public.create_order(
  p_items    jsonb,
  p_username text,
  p_name     text default null,
  p_note     text default null,
  p_payment  text default 'orange_money',
  p_channel  text default 'whatsapp'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid       uuid := auth.uid();
  v_member    boolean;
  v_contact   text;
  v_cfg       jsonb;
  v_every     integer;
  v_percent   integer;
  v_min       integer;
  v_valid     integer;
  v_recent    integer;
  v_item      jsonb;
  v_kind      text;
  v_slug      text;
  v_variant   text;
  v_qty       integer;
  v_amount    integer;
  v_prod      public.products%rowtype;
  v_unit      integer;
  v_name      text;
  v_line      integer;
  v_lines     jsonb := '[]'::jsonb;
  v_subtotal  integer := 0;
  v_eligible  integer := 0;
  v_discount  integer := 0;
  v_order_id  uuid;
  v_code      text;
  v_try       integer := 0;
  v_alphabet  constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
begin
  v_member := v_uid is not null and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false);
  if not v_member then v_uid := null; end if;

  if p_username is null or p_username !~ '^[A-Za-z0-9_]{3,20}$' then
    raise exception 'invalid_username';
  end if;
  if p_payment is null or p_payment not in ('orange_money', 'wave') then
    raise exception 'invalid_payment';
  end if;
  if p_channel is null or p_channel not in ('whatsapp', 'messenger') then
    raise exception 'invalid_channel';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'invalid_items';
  end if;
  if jsonb_array_length(p_items) not between 1 and 40 then
    raise exception 'invalid_items';
  end if;

  -- anti-abus : 10 commandes par heure maximum par pseudo Roblox / par compte
  select count(*) into v_recent from public.orders o
   where o.created_at > now() - interval '1 hour'
     and (lower(o.roblox_username) = lower(p_username) or (v_uid is not null and o.user_id = v_uid));
  if v_recent >= 10 then
    raise exception 'too_many_orders';
  end if;

  select s.value into v_cfg from public.settings s where s.key = 'discount';
  v_every   := greatest(coalesce((v_cfg ->> 'every')::integer, 5), 1);
  v_percent := least(greatest(coalesce((v_cfg ->> 'percent')::integer, 10), 0), 100);
  v_min     := coalesce((v_cfg ->> 'min_unit_price')::integer, 3000);

  for v_item in select e.value from jsonb_array_elements(p_items) as e loop
    if jsonb_typeof(v_item) <> 'object' then raise exception 'invalid_items'; end if;
    v_kind := v_item ->> 't';
    if jsonb_typeof(v_item -> 'q') = 'number' then
      v_qty := (v_item ->> 'q')::numeric::integer;
    else
      v_qty := 1;
    end if;
    if v_qty not between 1 and 20 then raise exception 'invalid_items'; end if;

    v_slug := null; v_variant := null; v_amount := null;

    if v_kind = 'robux' then
      if jsonb_typeof(v_item -> 'r') <> 'number' then raise exception 'invalid_items'; end if;
      v_amount := (v_item ->> 'r')::numeric::integer;
      if v_amount not between 10 and 200000 or v_amount % 5 <> 0 then raise exception 'invalid_items'; end if;
      v_unit := public.robux_price(v_amount);
      v_name := v_amount::text || ' Robux';

    elsif v_kind = 'fruit' then
      v_slug := v_item ->> 'k';
      v_variant := v_item ->> 'v';
      if v_variant is null or v_variant not in ('physical', 'permanent') then raise exception 'invalid_items'; end if;
      select p.* into v_prod from public.products p
       where p.kind = 'fruit' and p.slug = v_slug and p.active;
      if not found then raise exception 'unknown_product'; end if;
      v_unit := case v_variant when 'physical' then v_prod.price_physical else v_prod.price_permanent end;
      if v_unit is null then raise exception 'unavailable_variant'; end if;
      v_name := v_prod.name;

    elsif v_kind = 'gamepass' then
      v_slug := v_item ->> 'k';
      select p.* into v_prod from public.products p
       where p.kind = 'gamepass' and p.slug = v_slug and p.active;
      if not found then raise exception 'unknown_product'; end if;
      v_unit := v_prod.price;
      v_name := v_prod.name;

    else
      raise exception 'invalid_items';
    end if;

    v_line := v_unit * v_qty;
    v_subtotal := v_subtotal + v_line;
    if v_kind = 'fruit' and v_unit >= v_min then
      v_eligible := v_eligible + v_line;
    end if;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'kind', v_kind, 'slug', v_slug, 'name', v_name, 'variant', v_variant,
      'robux_amount', v_amount, 'qty', v_qty, 'unit_price', v_unit, 'line_total', v_line));
  end loop;

  -- remise membre (jamais pour les invités)
  if v_member then
    select count(*) into v_valid from public.orders o
     where o.user_id = v_uid and o.status in ('payment_verified', 'delivering', 'delivered');
    if (v_valid % v_every) = v_every - 1 then
      v_discount := round(v_eligible * v_percent / 100.0)::integer;
    end if;
    select coalesce(u.email, case when u.phone is not null and u.phone <> '' then '+' || u.phone end)
      into v_contact from auth.users u where u.id = v_uid;
  end if;

  loop
    v_code := 'SH-' || (
      select string_agg(substr(v_alphabet, 1 + floor(random() * 32)::integer, 1), '')
        from generate_series(1, 6));
    exit when not exists (select 1 from public.orders o where o.code = v_code);
    v_try := v_try + 1;
    if v_try > 10 then raise exception 'code_generation_failed'; end if;
  end loop;

  insert into public.orders (code, user_id, member_contact, roblox_username, customer_name, note,
                             payment_method, contact_channel, subtotal, discount, total)
  values (v_code, v_uid, v_contact, p_username, nullif(btrim(p_name), ''), nullif(btrim(p_note), ''),
          p_payment, p_channel, v_subtotal, v_discount, v_subtotal - v_discount)
  returning id into v_order_id;

  insert into public.order_items (order_id, kind, slug, name, variant, robux_amount, qty, unit_price, line_total)
  select v_order_id, x.kind, x.slug, x.name, x.variant, x.robux_amount, x.qty, x.unit_price, x.line_total
    from jsonb_to_recordset(v_lines) as x(kind text, slug text, name text, variant text,
                                          robux_amount integer, qty integer, unit_price integer, line_total integer);

  insert into public.order_events (order_id, status, changed_by) values (v_order_id, 'received', v_uid);

  return jsonb_build_object(
    'id', v_order_id, 'code', v_code, 'status', 'received', 'member', v_member,
    'subtotal', v_subtotal, 'discount', v_discount, 'total', v_subtotal - v_discount,
    'items', v_lines);
end;
$$;

-- Suivi public d'une commande à partir de son numéro (aucune donnée personnelle renvoyée)
create or replace function public.track_order(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
begin
  select * into o from public.orders where code = upper(btrim(p_code));
  if not found then
    return null;
  end if;
  return jsonb_build_object(
    'code', o.code, 'status', o.status, 'total', o.total,
    'created_at', o.created_at, 'updated_at', o.status_updated_at,
    'items', coalesce((
      select jsonb_agg(jsonb_build_object('name', i.name, 'variant', i.variant, 'qty', i.qty) order by i.id)
        from public.order_items i where i.order_id = o.id), '[]'::jsonb));
end;
$$;

-- Changement d'état d'une commande : réservé aux administrateurs
create or replace function public.admin_set_order_status(p_order_id uuid, p_status text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
begin
  if not public.is_admin() then
    raise exception 'forbidden';
  end if;
  if p_status is null or p_status not in ('received', 'payment_verified', 'delivering', 'delivered', 'cancelled') then
    raise exception 'invalid_status';
  end if;
  update public.orders
     set status = p_status, status_updated_at = now()
   where id = p_order_id
  returning * into o;
  if not found then
    raise exception 'order_not_found';
  end if;
  insert into public.order_events (order_id, status, changed_by) values (p_order_id, p_status, auth.uid());
  return jsonb_build_object('id', o.id, 'code', o.code, 'status', o.status);
end;
$$;

-- Désigne un administrateur à partir de son e-mail ou téléphone (à lancer UNE fois depuis l'éditeur SQL
-- après avoir créé votre compte sur le site) :  select public.make_admin('votre@email.com');
create or replace function public.make_admin(p_contact text)
returns text
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_id uuid;
begin
  select u.id into v_id from auth.users u
   where lower(u.email) = lower(btrim(p_contact))
      or (length(regexp_replace(p_contact, '[^0-9]', '', 'g')) >= 8
          and u.phone = regexp_replace(p_contact, '[^0-9]', '', 'g'))
   limit 1;
  if v_id is null then
    raise exception 'Compte introuvable : creez d''abord votre compte sur le site avec cet e-mail ou ce telephone.';
  end if;
  insert into public.admins (user_id) values (v_id) on conflict do nothing;
  return 'Administrateur active pour ' || v_id::text;
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. SÉCURITÉ : RLS + DROITS
-- ---------------------------------------------------------------------------
alter table public.profiles     enable row level security;
alter table public.admins       enable row level security;
alter table public.settings     enable row level security;
alter table public.products     enable row level security;
alter table public.orders       enable row level security;
alter table public.order_items  enable row level security;
alter table public.order_events enable row level security;

-- profiles : chacun lit et modifie (nom, pseudo Roblox) son propre profil ; l'admin lit tout
drop policy if exists profiles_select_own on public.profiles;
create policy profiles_select_own on public.profiles
  for select to authenticated using (id = auth.uid());
drop policy if exists profiles_select_admin on public.profiles;
create policy profiles_select_admin on public.profiles
  for select to authenticated using (public.is_admin());
drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

-- admins : aucune politique = aucun accès direct depuis le navigateur

-- settings : lecture publique, modification par l'admin
drop policy if exists settings_select_all on public.settings;
create policy settings_select_all on public.settings
  for select to anon, authenticated using (true);
drop policy if exists settings_admin_write on public.settings;
create policy settings_admin_write on public.settings
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- products : catalogue public (produits actifs), gestion par l'admin
drop policy if exists products_select_active on public.products;
create policy products_select_active on public.products
  for select to anon, authenticated using (active or public.is_admin());
drop policy if exists products_admin_write on public.products;
create policy products_admin_write on public.products
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- orders / order_items / order_events : lecture de SES commandes ou tout pour l'admin ; écriture uniquement via les fonctions
drop policy if exists orders_select_own on public.orders;
create policy orders_select_own on public.orders
  for select to authenticated using (user_id = auth.uid());
drop policy if exists orders_select_admin on public.orders;
create policy orders_select_admin on public.orders
  for select to authenticated using (public.is_admin());

drop policy if exists order_items_select on public.order_items;
create policy order_items_select on public.order_items
  for select to authenticated using (
    exists (select 1 from public.orders o
             where o.id = order_items.order_id and (o.user_id = auth.uid() or public.is_admin())));

drop policy if exists order_events_select on public.order_events;
create policy order_events_select on public.order_events
  for select to authenticated using (
    exists (select 1 from public.orders o
             where o.id = order_events.order_id and (o.user_id = auth.uid() or public.is_admin())));

-- Droits de table (en plus de RLS)
revoke all on public.admins, public.orders, public.order_items, public.order_events from anon, authenticated;
revoke all on public.profiles, public.settings, public.products from anon, authenticated;
grant select on public.orders, public.order_items, public.order_events to authenticated;
grant select on public.profiles to authenticated;
grant update (display_name, roblox_username) on public.profiles to authenticated;
grant select on public.settings, public.products to anon, authenticated;
grant insert, update, delete on public.settings, public.products to authenticated;

-- Droits d'exécution des fonctions
revoke all on function public.create_order(jsonb, text, text, text, text, text) from public;
grant execute on function public.create_order(jsonb, text, text, text, text, text) to anon, authenticated;
revoke all on function public.track_order(text) from public;
grant execute on function public.track_order(text) to anon, authenticated;
revoke all on function public.my_discount_status() from public;
grant execute on function public.my_discount_status() to anon, authenticated;
revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to anon, authenticated;
revoke all on function public.robux_price(integer) from public;
grant execute on function public.robux_price(integer) to anon, authenticated;
revoke all on function public.admin_set_order_status(uuid, text) from public;
grant execute on function public.admin_set_order_status(uuid, text) to authenticated;
revoke all on function public.make_admin(text) from public, anon, authenticated;
revoke all on function public.handle_new_user() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6. DONNÉES INITIALES (prix actuels du site) : sans écraser vos modifications
-- ---------------------------------------------------------------------------
insert into public.settings (key, value) values
  ('discount', '{"every": 5, "percent": 10, "min_unit_price": 3000}'::jsonb)
on conflict (key) do nothing;

insert into public.products (kind, slug, name, rarity, price_physical, price_permanent, sort_order) values
  ('fruit','dragon','Dragon','Mythique',14500,27000,1),
  ('fruit','kitsune','Kitsune','Mythique',4000,23500,2),
  ('fruit','control','Control','Mythique',1700,23500,3),
  ('fruit','magnet','Magnet','Mythique',3500,21000,4),
  ('fruit','tiger','Tiger','Mythique',1600,19000,5),
  ('fruit','yeti','Yeti','Mythique',1500,19000,6),
  ('fruit','gas','Gas','Mythique',1400,15000,7),
  ('fruit','dough','Dough','Mythique',1300,15500,8),
  ('fruit','trex','T-Rex','Mythique',1000,14500,9),
  ('fruit','gravity','Gravity','Mythique',600,14500,10),
  ('fruit','spirit','Spirit','Mythique',600,16000,11),
  ('fruit','mammoth','Mammoth','Mythique',600,14000,12),
  ('fruit','venom','Venom','Mythique',2000,null,13),
  ('fruit','shadow','Shadow','Mythique',500,14500,14),
  ('fruit','lightning','Lightning','Légendaire',1000,13000,15),
  ('fruit','pain','Pain','Légendaire',600,13000,16),
  ('fruit','portal','Portal','Légendaire',600,12500,17),
  ('fruit','buddha','Buddha','Légendaire',600,11000,18),
  ('fruit','blizzard','Blizzard','Légendaire',500,14500,19),
  ('fruit','sound','Sound','Légendaire',400,10500,20),
  ('fruit','phoenix','Phoenix','Légendaire',400,12500,21),
  ('fruit','creation','Creation','Légendaire',400,12000,22),
  ('fruit','spider','Spider','Légendaire',400,12000,23),
  ('fruit','love','Love','Légendaire',400,11000,24),
  ('fruit','quake','Quake','Légendaire',400,10000,25),
  ('fruit','magma','Magma','Rare',300,9000,26),
  ('fruit','light','Light','Rare',300,8000,27),
  ('fruit','ghost','Ghost','Rare',300,8500,28),
  ('fruit','rubber','Rubber','Rare',300,8500,29),
  ('fruit','diamond','Diamond','Peu commun',200,7000,30),
  ('fruit','eagle','Eagle','Peu commun',200,7000,31),
  ('fruit','ice','Ice','Peu commun',200,6000,32),
  ('fruit','dark','Dark','Peu commun',200,6000,33),
  ('fruit','sand','Sand','Peu commun',200,6000,34),
  ('fruit','flame','Flame','Peu commun',200,5000,35),
  ('fruit','rocket','Rocket','Commun',0,500,36),
  ('fruit','spin','Spin','Commun',0,800,37),
  ('fruit','blade','Blade','Commun',0,1000,38),
  ('fruit','spring','Spring','Commun',0,1500,39),
  ('fruit','bomb','Bomb','Commun',0,1800,40),
  ('fruit','smoke','Smoke','Commun',0,2200,41),
  ('fruit','spike','Spike','Commun',0,2800,42)
on conflict (kind, slug) do nothing;

insert into public.products (kind, slug, name, price, sort_order) values
  ('gamepass','notifier','Fruit Notifier',16500,1),
  ('gamepass','blade','Dark Blade',10000,2),
  ('gamepass','mastery','2x Mastery',4300,3),
  ('gamepass','money','2x Money',4300,4),
  ('gamepass','boss','2x Boss Drops Chance',3500,5),
  ('gamepass','boats','Fast Boats',3500,6),
  ('gamepass','storage','+1 Fruit Storage',4000,7),
  ('gamepass','reset','Reset Player State',2000,8)
on conflict (kind, slug) do nothing;

commit;

-- =====================================================================================
-- APRÈS avoir créé VOTRE compte sur le site (e-mail ou téléphone), lancez UNE fois cette ligne
-- (en remplaçant par votre e-mail ou votre numéro avec indicatif) pour devenir administrateur :
--
--     select public.make_admin('votre@email.com');
-- =====================================================================================
