-- Records the keepalive schema already applied to the live Supabase project.
-- Do not re-apply this file from the app or from CI.

begin;
create table public.keepalive (
  id smallint primary key default 1 check (id = 1),
  counter bigint not null default 0,
  updated_at timestamptz not null default now()
);
alter table public.keepalive enable row level security;
revoke all on table public.keepalive from public, anon, authenticated;
grant select, insert, update on table public.keepalive to service_role;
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
notify pgrst, 'reload schema';
commit;
