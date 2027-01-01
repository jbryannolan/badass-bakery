-- Read-only verification for the bakery RLS lockdown.
-- Run after applying supabase/migrations/20270101010000_lock_down_public_access.sql.
-- This script does not insert, update, delete, or change grants.

-- 1) Permissive ALL policies on orders/items/settings must be gone.
select
  tablename,
  policyname,
  cmd,
  roles,
  qual,
  with_check
from pg_policies
where schemaname = 'public'
  and tablename in ('orders', 'items', 'settings', 'profiles', 'push_subscriptions', 'keepalive')
order by tablename, policyname;

select
  case
    when exists (
      select 1
      from pg_policies
      where schemaname = 'public'
        and tablename in ('orders', 'items', 'settings')
        and policyname in (
          'Allow all access to orders',
          'Allow all access to items',
          'Allow all access to settings'
        )
    ) then 'FAIL: permissive bakery policies are still present'
    else 'PASS: permissive bakery policies are gone'
  end as permissive_policy_check;

-- 2) Table grants: anon must not write or truncate bakery tables.
select
  grantee,
  table_name,
  privilege_type
from information_schema.role_table_grants
where table_schema = 'public'
  and table_name in ('orders', 'items', 'settings', 'profiles', 'push_subscriptions', 'keepalive')
  and grantee in ('anon', 'authenticated', 'public')
order by table_name, grantee, privilege_type;

select
  case
    when exists (
      select 1
      from information_schema.role_table_grants
      where table_schema = 'public'
        and table_name in ('orders', 'items', 'settings', 'profiles', 'push_subscriptions', 'keepalive')
        and grantee in ('anon', 'authenticated', 'public')
        and privilege_type = 'TRUNCATE'
    ) then 'FAIL: TRUNCATE is still granted to a client role'
    else 'PASS: client roles cannot TRUNCATE bakery tables'
  end as truncate_check;

select
  case
    when exists (
      select 1
      from information_schema.role_table_grants
      where table_schema = 'public'
        and table_name = 'orders'
        and grantee in ('anon', 'public')
        and privilege_type in ('SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE')
    ) then 'FAIL: anon still has a grant on orders'
    else 'PASS: anon has no grants on orders'
  end as anon_orders_grant_check;

select
  case
    when exists (
      select 1
      from information_schema.role_table_grants
      where table_schema = 'public'
        and table_name in ('items', 'settings')
        and grantee in ('anon', 'public')
        and privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE')
    ) then 'FAIL: anon can still write items or settings'
    else 'PASS: anon cannot write items or settings'
  end as anon_catalog_write_check;

-- 3) UPDATE policies on profiles and item-photos must include WITH CHECK.
select
  schemaname,
  tablename,
  policyname,
  cmd,
  qual,
  with_check
from pg_policies
where (
    schemaname = 'public'
    and tablename = 'profiles'
    and cmd = 'UPDATE'
  )
  or (
    schemaname = 'storage'
    and tablename = 'objects'
    and cmd = 'UPDATE'
    and (
      coalesce(qual, '') ilike '%item-photos%'
      or coalesce(with_check, '') ilike '%item-photos%'
    )
  )
order by schemaname, tablename, policyname;

select
  case
    when exists (
      select 1
      from pg_policies
      where schemaname = 'public'
        and tablename = 'profiles'
        and cmd = 'UPDATE'
        and with_check is null
    ) then 'FAIL: a profiles UPDATE policy is missing WITH CHECK'
    else 'PASS: profiles UPDATE policies include WITH CHECK'
  end as profiles_with_check;

select
  case
    when exists (
      select 1
      from pg_policies
      where schemaname = 'storage'
        and tablename = 'objects'
        and cmd = 'UPDATE'
        and (
          coalesce(qual, '') ilike '%item-photos%'
          or coalesce(with_check, '') ilike '%item-photos%'
        )
        and with_check is null
    ) then 'FAIL: an item-photos UPDATE policy is missing WITH CHECK'
    else 'PASS: item-photos UPDATE policies include WITH CHECK'
  end as storage_with_check;

-- 4) Order placement and customer history go through locked-down functions.
select
  n.nspname as schema,
  p.proname as function_name,
  p.prosecdef as security_definer,
  pg_get_function_identity_arguments(p.oid) as args,
  p.proconfig as config
from pg_proc as p
join pg_namespace as n on n.oid = p.pronamespace
where (n.nspname, p.proname) in (
  ('public', 'place_order'),
  ('public', 'get_my_orders'),
  ('public', 'get_my_order'),
  ('public', 'current_user_is_admin'),
  ('public', 'claim_new_order_notification'),
  ('public', 'increment_keepalive'),
  ('private', 'is_admin')
)
order by n.nspname, p.proname;

select
  routine_schema,
  routine_name,
  grantee,
  privilege_type
from information_schema.routine_privileges
where routine_schema in ('public', 'private')
  and routine_name in (
    'place_order',
    'get_my_orders',
    'get_my_order',
    'current_user_is_admin',
    'claim_new_order_notification',
    'increment_keepalive',
    'is_admin'
  )
order by routine_schema, routine_name, grantee;

-- 5) Keepalive remains locked down for client roles and executable by service_role.
select
  case
    when has_table_privilege('anon', 'public.keepalive', 'SELECT')
      or has_table_privilege('authenticated', 'public.keepalive', 'SELECT')
    then 'FAIL: client roles can read keepalive'
    else 'PASS: client roles cannot read keepalive'
  end as keepalive_table_check;

select
  case
    when has_function_privilege('anon', 'public.increment_keepalive()', 'EXECUTE')
      or has_function_privilege('authenticated', 'public.increment_keepalive()', 'EXECUTE')
    then 'FAIL: client roles can execute increment_keepalive'
    when not has_function_privilege('service_role', 'public.increment_keepalive()', 'EXECUTE')
    then 'FAIL: service_role cannot execute increment_keepalive'
    else 'PASS: keepalive RPC remains service_role only'
  end as keepalive_rpc_check;

select
  case
    when has_function_privilege('anon', 'public.claim_new_order_notification(bigint)', 'EXECUTE')
      or has_function_privilege('authenticated', 'public.claim_new_order_notification(bigint)', 'EXECUTE')
    then 'FAIL: client roles can claim order notifications'
    when not has_function_privilege('service_role', 'public.claim_new_order_notification(bigint)', 'EXECUTE')
    then 'FAIL: service_role cannot claim order notifications'
    else 'PASS: claim_new_order_notification is service_role only'
  end as claim_notification_check;

select
  case
    when exists (
      select 1
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public'
        and p.proname = 'get_my_order'
        and pg_get_function_identity_arguments(p.oid) = 'p_order_id bigint'
    ) then 'PASS: get_my_order uses bigint'
    else 'FAIL: get_my_order is not using bigint'
  end as get_my_order_bigint_check;
