-- Lock down public Data API access for Badass Bakery.
-- Safe to re-run. Does not touch keepalive table contents or increment_keepalive().
-- Apply this in the Supabase SQL editor or with the CLI. Do not run from the browser app.

begin;

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to anon, authenticated, service_role;

-- Admin is the signed-in Auth email listed in settings.admin_emails.
-- profiles has no role column; this matches the current app check.
create or replace function private.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.settings as s
    cross join lateral jsonb_array_elements_text(
      case
        when jsonb_typeof(s.value::jsonb) = 'array' then s.value::jsonb
        else '[]'::jsonb
      end
    ) as admin_email(email)
    where s.key = 'admin_emails'
      and lower(admin_email.email) = lower(coalesce((select auth.jwt() ->> 'email'), ''))
      and coalesce((select auth.jwt() ->> 'email'), '') <> ''
  );
$$;

revoke all on function private.is_admin() from public;
grant execute on function private.is_admin() to anon, authenticated, service_role;

create or replace function public.current_user_is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_admin();
$$;

revoke all on function public.current_user_is_admin() from public;
grant execute on function public.current_user_is_admin() to anon, authenticated, service_role;

create or replace function public.place_order(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name text;
  v_email text;
  v_phone text;
  v_date text;
  v_fulfillment text;
  v_address text;
  v_note text;
  v_items jsonb;
  v_line jsonb;
  v_item_id integer;
  v_qty integer;
  v_option text;
  v_db_item public.items%rowtype;
  v_out_items jsonb := '[]'::jsonb;
  v_total numeric := 0;
  v_is_open jsonb;
  v_blocked jsonb;
  v_order public.orders%rowtype;
  v_seen text[] := '{}';
  v_line_key text;
  v_part text;
  v_flavor text;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'Invalid order payload';
  end if;

  v_name := btrim(coalesce(payload ->> 'customer_name', ''));
  v_email := lower(btrim(coalesce(payload ->> 'customer_email', '')));
  v_phone := nullif(btrim(coalesce(payload ->> 'customer_phone', '')), '');
  v_date := btrim(coalesce(payload ->> 'requested_date', ''));
  v_fulfillment := lower(btrim(coalesce(payload ->> 'fulfillment_type', '')));
  v_address := nullif(btrim(coalesce(payload ->> 'delivery_address', '')), '');
  v_note := nullif(btrim(coalesce(payload ->> 'note', '')), '');
  v_items := payload -> 'items';

  if v_name = '' or char_length(v_name) > 120 then
    raise exception 'Customer name is required';
  end if;

  if v_email = '' or char_length(v_email) > 254 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'A valid customer email is required';
  end if;

  if v_phone is not null and char_length(v_phone) > 40 then
    raise exception 'Phone number is too long';
  end if;

  if v_date !~ '^\d{4}-\d{2}-\d{2}$' then
    raise exception 'A requested date is required';
  end if;

  if v_fulfillment not in ('pickup', 'delivery') then
    raise exception 'Fulfillment type must be pickup or delivery';
  end if;

  if v_fulfillment = 'delivery' and (v_address is null or char_length(v_address) > 300) then
    raise exception 'A delivery address is required';
  end if;

  if v_fulfillment <> 'delivery' then
    v_address := null;
  end if;

  if v_note is not null and char_length(v_note) > 1000 then
    raise exception 'Note is too long';
  end if;

  if v_items is null or jsonb_typeof(v_items) <> 'array' or jsonb_array_length(v_items) < 1 then
    raise exception 'Order must include at least one item';
  end if;

  if jsonb_array_length(v_items) > 40 then
    raise exception 'Order has too many items';
  end if;

  select s.value::jsonb into v_is_open
  from public.settings as s
  where s.key = 'is_open';

  if v_is_open is not null and v_is_open = 'false'::jsonb then
    raise exception 'The bakery is closed';
  end if;

  select s.value::jsonb into v_blocked
  from public.settings as s
  where s.key = 'blocked_dates';

  if v_blocked is not null
     and jsonb_typeof(v_blocked) = 'array'
     and v_blocked ? v_date then
    raise exception 'That date is not available';
  end if;

  for v_line in
    select value from jsonb_array_elements(v_items)
  loop
    if jsonb_typeof(v_line) <> 'object' then
      raise exception 'Each order item must be an object';
    end if;

    begin
      v_item_id := (v_line ->> 'id')::integer;
    exception
      when others then
        raise exception 'Each order item must include a valid id';
    end;

    begin
      v_qty := (v_line ->> 'quantity')::integer;
    exception
      when others then
        raise exception 'Each order item must include a valid quantity';
    end;

    if v_item_id is null or v_item_id <= 0 then
      raise exception 'Each order item must include a valid id';
    end if;

    if v_qty is null or v_qty < 1 or v_qty > 50 then
      raise exception 'Item quantity must be between 1 and 50';
    end if;

    v_option := nullif(btrim(coalesce(v_line ->> 'selectedOption', '')), '');
    v_line_key := v_item_id::text || ':' || coalesce(v_option, '');
    if v_line_key = any (v_seen) then
      raise exception 'Duplicate items are not allowed';
    end if;
    v_seen := array_append(v_seen, v_line_key);

    select *
      into v_db_item
      from public.items
     where id = v_item_id;

    if not found then
      raise exception 'One or more items are no longer available';
    end if;

    if v_db_item.in_stock is not true then
      raise exception 'One or more items are sold out';
    end if;

    if v_option is not null then
      if v_db_item.options is null or array_length(v_db_item.options, 1) is null then
        raise exception 'One or more item options are invalid';
      elsif not (v_option = any (v_db_item.options)) then
        -- Allow comma-separated flavors and bagel-pack mixes such as "2 Plain, 2 Everything".
        foreach v_part in array string_to_array(v_option, ',')
        loop
          v_part := btrim(v_part);
          if v_part = '' then
            raise exception 'One or more item options are invalid';
          end if;
          if v_part = any (v_db_item.options) then
            continue;
          end if;
          if v_part ~ '^[0-9]+\s+.+$' then
            v_flavor := btrim(regexp_replace(v_part, '^[0-9]+\s+', ''));
            if v_flavor = any (v_db_item.options) then
              continue;
            end if;
          end if;
          raise exception 'One or more item options are invalid';
        end loop;
      end if;
    elsif v_db_item.options is not null and array_length(v_db_item.options, 1) > 0 then
      raise exception 'An option is required for one or more items';
    end if;

    v_out_items := v_out_items || jsonb_build_array(
      jsonb_build_object(
        'id', v_db_item.id,
        'name', v_db_item.name,
        'emoji', v_db_item.emoji,
        'selectedOption', v_option,
        'quantity', v_qty,
        'price', v_db_item.price
      )
    );
    v_total := v_total + (v_db_item.price * v_qty);
  end loop;

  insert into public.orders (
    customer_name,
    customer_email,
    customer_phone,
    requested_date,
    fulfillment_type,
    delivery_address,
    items,
    total,
    note,
    status,
    status_history,
    is_fulfilled,
    is_paid
  ) values (
    v_name,
    v_email,
    v_phone,
    v_date::date,
    v_fulfillment,
    v_address,
    v_out_items,
    v_total,
    v_note,
    'placed',
    jsonb_build_array(
      jsonb_build_object(
        'status', 'placed',
        'timestamp', to_char(timezone('utc', now()), 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
      )
    ),
    false,
    false
  )
  returning * into v_order;

  return jsonb_build_object(
    'id', v_order.id,
    'customer_name', v_order.customer_name,
    'customer_email', v_order.customer_email,
    'customer_phone', v_order.customer_phone,
    'requested_date', v_order.requested_date,
    'fulfillment_type', v_order.fulfillment_type,
    'delivery_address', v_order.delivery_address,
    'items', v_order.items,
    'total', v_order.total,
    'note', v_order.note,
    'status', v_order.status,
    'status_history', v_order.status_history,
    'is_fulfilled', v_order.is_fulfilled,
    'is_paid', v_order.is_paid,
    'created_at', v_order.created_at
  );
end;
$$;

revoke all on function public.place_order(jsonb) from public;
grant execute on function public.place_order(jsonb) to anon, authenticated, service_role;

create or replace function public.get_my_orders()
returns setof public.orders
language sql
stable
security definer
set search_path = ''
as $$
  select o.*
  from public.orders as o
  where coalesce((select auth.jwt() ->> 'email'), '') <> ''
    and lower(o.customer_email) = lower((select auth.jwt() ->> 'email'))
  order by o.created_at desc;
$$;

revoke all on function public.get_my_orders() from public;
grant execute on function public.get_my_orders() to authenticated, service_role;

create or replace function public.get_my_order(p_order_id integer)
returns public.orders
language sql
stable
security definer
set search_path = ''
as $$
  select o.*
  from public.orders as o
  where o.id = p_order_id
    and coalesce((select auth.jwt() ->> 'email'), '') <> ''
    and lower(o.customer_email) = lower((select auth.jwt() ->> 'email'));
$$;

revoke all on function public.get_my_order(integer) from public;
grant execute on function public.get_my_order(integer) to authenticated, service_role;

-- Drop existing policies on the tables this migration reseals.
do $$
declare
  pol record;
begin
  for pol in
    select schemaname, tablename, policyname
    from pg_policies
    where schemaname = 'public'
      and tablename in ('orders', 'items', 'settings', 'profiles', 'push_subscriptions')
  loop
    execute format('drop policy if exists %I on %I.%I', pol.policyname, pol.schemaname, pol.tablename);
  end loop;

  for pol in
    select policyname
    from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and (
        coalesce(qual, '') ilike '%item-photos%'
        or coalesce(with_check, '') ilike '%item-photos%'
      )
  loop
    execute format('drop policy if exists %I on storage.objects', pol.policyname);
  end loop;
end $$;

drop policy if exists "Allow all access to orders" on public.orders;
drop policy if exists "Allow all access to items" on public.items;
drop policy if exists "Allow all access to settings" on public.settings;

alter table public.orders enable row level security;
alter table public.items enable row level security;
alter table public.settings enable row level security;
alter table public.profiles enable row level security;
alter table public.push_subscriptions enable row level security;
alter table public.keepalive enable row level security;

create policy items_select_storefront_or_admin
  on public.items
  for select
  to anon, authenticated
  using (in_stock = true or (select private.is_admin()));

create policy items_admin_insert
  on public.items
  for insert
  to authenticated
  with check ((select private.is_admin()));

create policy items_admin_update
  on public.items
  for update
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

create policy items_admin_delete
  on public.items
  for delete
  to authenticated
  using ((select private.is_admin()));

create policy settings_select_public_or_admin
  on public.settings
  for select
  to anon, authenticated
  using (
    key in ('is_open', 'menu_text', 'blocked_dates')
    or (select private.is_admin())
  );

create policy settings_admin_insert
  on public.settings
  for insert
  to authenticated
  with check ((select private.is_admin()));

create policy settings_admin_update
  on public.settings
  for update
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

create policy settings_admin_delete
  on public.settings
  for delete
  to authenticated
  using ((select private.is_admin()));

create policy orders_admin_select
  on public.orders
  for select
  to authenticated
  using ((select private.is_admin()));

create policy orders_admin_update
  on public.orders
  for update
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

create policy orders_admin_delete
  on public.orders
  for delete
  to authenticated
  using ((select private.is_admin()));

create policy profiles_select_own
  on public.profiles
  for select
  to authenticated
  using ((select auth.uid()) = id);

create policy profiles_insert_own
  on public.profiles
  for insert
  to authenticated
  with check ((select auth.uid()) = id);

create policy profiles_update_own
  on public.profiles
  for update
  to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

create policy push_subscriptions_select_own
  on public.push_subscriptions
  for select
  to authenticated
  using (lower(user_email) = lower((select auth.jwt() ->> 'email')));

create policy push_subscriptions_insert_own
  on public.push_subscriptions
  for insert
  to authenticated
  with check (lower(user_email) = lower((select auth.jwt() ->> 'email')));

create policy push_subscriptions_delete_own
  on public.push_subscriptions
  for delete
  to authenticated
  using (lower(user_email) = lower((select auth.jwt() ->> 'email')));

create policy item_photos_public_read
  on storage.objects
  for select
  to anon, authenticated
  using (bucket_id = 'item-photos');

create policy item_photos_admin_insert
  on storage.objects
  for insert
  to authenticated
  with check (bucket_id = 'item-photos' and (select private.is_admin()));

create policy item_photos_admin_update
  on storage.objects
  for update
  to authenticated
  using (bucket_id = 'item-photos' and (select private.is_admin()))
  with check (bucket_id = 'item-photos' and (select private.is_admin()));

create policy item_photos_admin_delete
  on storage.objects
  for delete
  to authenticated
  using (bucket_id = 'item-photos' and (select private.is_admin()));

revoke all on table public.orders from public, anon, authenticated;
revoke all on table public.items from public, anon, authenticated;
revoke all on table public.settings from public, anon, authenticated;
revoke all on table public.profiles from public, anon, authenticated;
revoke all on table public.push_subscriptions from public, anon, authenticated;
revoke all on table public.keepalive from public, anon, authenticated;

grant select on table public.items to anon, authenticated;
grant insert, update, delete on table public.items to authenticated;

grant select on table public.settings to anon, authenticated;
grant insert, update, delete on table public.settings to authenticated;

grant select, update, delete on table public.orders to authenticated;

grant select, insert, update on table public.profiles to authenticated;
grant select, insert, delete on table public.push_subscriptions to authenticated;

grant select, insert, update, delete on table public.orders to service_role;
grant select, insert, update, delete on table public.items to service_role;
grant select, insert, update, delete on table public.settings to service_role;
grant select, insert, update, delete on table public.profiles to service_role;
grant select, insert, update, delete on table public.push_subscriptions to service_role;
grant select, insert, update on table public.keepalive to service_role;

do $$
declare
  seq text;
begin
  for seq in
    select c.relname
    from pg_class as c
    join pg_namespace as n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relkind = 'S'
  loop
    execute format('revoke all on sequence public.%I from public, anon, authenticated', seq);
    execute format('grant usage, select, update on sequence public.%I to service_role', seq);
  end loop;

  seq := pg_get_serial_sequence('public.items', 'id');
  if seq is not null then
    execute format('grant usage, select on sequence %s to authenticated', seq);
  end if;

  seq := pg_get_serial_sequence('public.push_subscriptions', 'id');
  if seq is not null then
    execute format('grant usage, select on sequence %s to authenticated', seq);
  end if;
end $$;

revoke all on function public.increment_keepalive() from public, anon, authenticated;
grant execute on function public.increment_keepalive() to service_role;

notify pgrst, 'reload schema';

commit;
