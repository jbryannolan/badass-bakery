-- Lock down new-order notifications and fix bigint order/item ids.
-- Safe to re-run. Do not apply from the browser app.

begin;

alter table public.orders
  add column if not exists notified_at timestamptz;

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
  v_item_id bigint;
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
      v_item_id := (v_line ->> 'id')::bigint;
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

drop function if exists public.get_my_order(integer);

create or replace function public.get_my_order(p_order_id bigint)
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

revoke all on function public.get_my_order(bigint) from public;
grant execute on function public.get_my_order(bigint) to authenticated, service_role;

create or replace function public.claim_new_order_notification(p_order_id bigint)
returns public.orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
begin
  update public.orders as o
     set notified_at = now()
   where o.id = p_order_id
     and o.notified_at is null
     and o.created_at >= now() - interval '15 minutes'
  returning * into v_order;

  if not found then
    return null;
  end if;

  return v_order;
end;
$$;

revoke all on function public.claim_new_order_notification(bigint) from public, anon, authenticated;
grant execute on function public.claim_new_order_notification(bigint) to service_role;

notify pgrst, 'reload schema';

commit;
