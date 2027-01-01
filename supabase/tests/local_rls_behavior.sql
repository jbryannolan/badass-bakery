-- Behavioral checks against the synthetic local fixture.
-- Run only on a throwaway local database, never on production.

do $$
declare
  v_count integer;
  v_id integer;
  v_order jsonb;
  v_admin boolean;
begin
  -- Anonymous storefront reads.
  perform set_config('request.jwt.claims', '{}', true);
  set local role anon;

  select count(*) into v_count from public.items;
  if v_count <> 2 then
    raise exception 'anon should see only in-stock items, saw %', v_count;
  end if;

  select count(*) into v_count from public.settings;
  if v_count <> 3 then
    raise exception 'anon should see only public settings, saw %', v_count;
  end if;

  begin
    perform count(*) from public.orders;
    raise exception 'anon should not select orders';
  exception
    when insufficient_privilege then
      null;
  end;

  begin
    insert into public.orders (customer_name, customer_email) values ('Nope', 'nope@example.test');
    raise exception 'anon should not insert orders';
  exception
    when insufficient_privilege then
      null;
  end;

  begin
    update public.items set price = 1;
    raise exception 'anon should not update items';
  exception
    when insufficient_privilege then
      null;
  end;

  v_order := public.place_order(jsonb_build_object(
    'customer_name', 'Test Guest',
    'customer_email', 'guest@example.test',
    'requested_date', '2099-03-01',
    'fulfillment_type', 'pickup',
    'items', jsonb_build_array(
      jsonb_build_object('id', 1, 'quantity', 2, 'price', 0.01),
      jsonb_build_object('id', 3, 'quantity', 1, 'selectedOption', '2 Plain, 2 Everything', 'price', 0.01)
    )
  ));

  if (v_order ->> 'id') is null then
    raise exception 'place_order did not return an id';
  end if;
  if (v_order ->> 'total')::numeric <> 21.00 then
    raise exception 'place_order should recompute totals from catalog prices, got %', v_order ->> 'total';
  end if;

  begin
    perform public.place_order(jsonb_build_object(
      'customer_name', 'Test Guest',
      'customer_email', 'guest@example.test',
      'requested_date', '2099-01-01',
      'fulfillment_type', 'pickup',
      'items', jsonb_build_array(jsonb_build_object('id', 1, 'quantity', 1))
    ));
    raise exception 'blocked dates should be rejected';
  exception
    when others then
      if sqlerrm = 'blocked dates should be rejected' then
        raise;
      end if;
  end;

  reset role;

  -- Signed-in customer can read only their own orders through the RPC.
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', '11111111-1111-1111-1111-111111111111', 'email', 'guest@example.test', 'role', 'authenticated')::text,
    true
  );
  set local role authenticated;

  select count(*) into v_count from public.get_my_orders();
  if v_count <> 1 then
    raise exception 'customer should see only their own order, saw %', v_count;
  end if;

  select count(*) into v_count from public.orders;
  if v_count <> 0 then
    raise exception 'non-admin authenticated users should not list orders, saw %', v_count;
  end if;

  v_admin := public.current_user_is_admin();
  if v_admin then
    raise exception 'customer should not be treated as admin';
  end if;

  reset role;

  -- Admin can manage catalog, settings, and orders.
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', '22222222-2222-2222-2222-222222222222', 'email', 'owner@example.test', 'role', 'authenticated')::text,
    true
  );
  set local role authenticated;

  v_admin := public.current_user_is_admin();
  if not v_admin then
    raise exception 'owner@example.test should be admin';
  end if;

  select count(*) into v_count from public.items;
  if v_count <> 3 then
    raise exception 'admin should see sold-out items too, saw %', v_count;
  end if;

  select count(*) into v_count from public.orders;
  if v_count < 2 then
    raise exception 'admin should list orders, saw %', v_count;
  end if;

  update public.items set in_stock = false where name = 'Test Cookie';
  update public.settings set value = 'false'::jsonb where key = 'is_open';
  update public.orders set is_paid = true where customer_email = 'guest@example.test';

  reset role;
  raise notice 'PASS: local RLS behavior checks';
end $$;
