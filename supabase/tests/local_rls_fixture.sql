-- Synthetic local fixture that mirrors the live bakery schema.
-- Uses fake catalog rows only. Never load production customer data here.

drop schema if exists private cascade;
drop schema if exists public cascade;
drop schema if exists storage cascade;
drop schema if exists auth cascade;

create schema public;
create schema auth;
create schema storage;
create schema private;

grant usage on schema public to public;
grant usage on schema auth to public;
grant usage on schema storage to public;

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    create role service_role nologin bypassrls;
  end if;
end $$;

grant usage on schema public to anon, authenticated, service_role;
grant usage on schema storage to anon, authenticated, service_role;

create or replace function auth.jwt()
returns jsonb
language sql
stable
as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb;
$$;

create or replace function auth.uid()
returns uuid
language sql
stable
as $$
  select nullif(auth.jwt() ->> 'sub', '')::uuid;
$$;

create table public.items (
  id bigserial primary key,
  name text not null,
  description text,
  emoji text,
  price numeric not null default 0,
  options text[],
  in_stock boolean default true,
  image_url text,
  created_at timestamptz default now()
);

create table public.orders (
  id bigserial primary key,
  customer_name text,
  customer_email text,
  customer_phone text,
  requested_date date,
  fulfillment_type text,
  delivery_address text,
  items jsonb,
  total numeric,
  note text,
  status text,
  status_history jsonb,
  is_fulfilled boolean default false,
  is_paid boolean default false,
  created_at timestamptz default now()
);

create table public.settings (
  key text primary key,
  value jsonb
);

create table public.profiles (
  id uuid primary key,
  name text,
  phone text,
  created_at timestamptz default now()
);

create table public.push_subscriptions (
  id serial primary key,
  user_email text,
  subscription jsonb,
  created_at timestamptz default now()
);

create table public.keepalive (
  id smallint primary key default 1 check (id = 1),
  counter bigint not null default 0,
  updated_at timestamptz not null default now()
);

create table storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text,
  name text,
  owner uuid
);

alter table public.items enable row level security;
alter table public.orders enable row level security;
alter table public.settings enable row level security;
alter table public.profiles enable row level security;
alter table public.push_subscriptions enable row level security;
alter table public.keepalive enable row level security;
alter table storage.objects enable row level security;

create policy "Allow all access to orders" on public.orders for all to public using (true) with check (true);
create policy "Allow all access to items" on public.items for all to public using (true) with check (true);
create policy "Allow all access to settings" on public.settings for all to public using (true) with check (true);
create policy "profiles_update_own" on public.profiles for update to authenticated using (auth.uid() = id);
create policy "item_photos_auth_update" on storage.objects for update to authenticated using (bucket_id = 'item-photos');

grant select, insert, update, delete, truncate on table public.orders to anon, authenticated;
grant select, insert, update, delete, truncate on table public.items to anon, authenticated;
grant select, insert, update, delete, truncate on table public.settings to anon, authenticated;
grant select, insert, update, delete, truncate on table public.profiles to anon, authenticated;
grant select, insert, update, delete, truncate on table public.push_subscriptions to anon, authenticated;
grant usage, select on all sequences in schema public to anon, authenticated, service_role;
grant select, insert, update, delete on table storage.objects to anon, authenticated, service_role;

insert into public.items (name, description, emoji, price, options, in_stock)
values
  ('Test Cookie', 'Synthetic cookie', '🍪', 4.50, null, true),
  ('Sold Out Bun', 'Synthetic sold-out item', '🥖', 6.00, null, false),
  ('Bagels', 'Synthetic 4-pack', '🥯', 12.00, array['Plain', 'Everything'], true);

insert into public.settings (key, value) values
  ('is_open', 'true'::jsonb),
  ('menu_text', '{"headline":"Test headline","subline":"Test subline"}'::jsonb),
  ('blocked_dates', '["2099-01-01"]'::jsonb),
  ('admin_email', '"owner@example.test"'::jsonb),
  ('admin_emails', '["owner@example.test"]'::jsonb);

insert into public.orders (customer_name, customer_email, requested_date, fulfillment_type, items, total, status)
values ('Hidden Customer', 'hidden@example.test', '2099-02-01', 'pickup', '[]'::jsonb, 4.50, 'placed');

insert into public.keepalive (id, counter) values (1, 0);

create function public.increment_keepalive()
returns table (counter bigint, updated_at timestamptz)
language sql
security invoker
set search_path = ''
as $$
  update public.keepalive as k
     set counter = k.counter + 1,
         updated_at = now()
   where k.id = 1
  returning k.counter, k.updated_at;
$$;
revoke all on function public.increment_keepalive() from public, anon, authenticated;
grant execute on function public.increment_keepalive() to service_role;
grant select, insert, update on table public.keepalive to service_role;
