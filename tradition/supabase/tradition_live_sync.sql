-- Tradition by TAZ · Live sync (snack bar <-> Admin Board) + staff roles
-- Paste into Supabase > SQL Editor > New query, then Run. Safe to run more than once.

-- 1. Staff roles: 'admin' (manager board, tracer) or 'snackbar' (grill tablet only)
alter table public.staff add column if not exists role text not null default 'admin';
alter table public.staff drop constraint if exists staff_role_ok;
alter table public.staff add constraint staff_role_ok check (role in ('admin','snackbar'));

-- 2. One shared live state per club: orders, sold-out items, course status, time clock, log
create table if not exists public.live_state (
  id          text primary key,
  v           bigint not null default 1,
  data        jsonb  not null,
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);
alter table public.live_state enable row level security;

create or replace function public.live_state_touch() returns trigger language plpgsql as $$
begin new.updated_at := now(); new.updated_by := auth.uid(); return new; end $$;
drop trigger if exists live_state_touch on public.live_state;
create trigger live_state_touch before insert or update on public.live_state
  for each row execute function public.live_state_touch();

-- 3. Only staff of this club can read or change it (both roles)
drop policy if exists "staff read live" on public.live_state;
create policy "staff read live" on public.live_state for select to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = live_state.id));
drop policy if exists "staff add live" on public.live_state;
create policy "staff add live" on public.live_state for insert to authenticated
  with check (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = live_state.id));
drop policy if exists "staff change live" on public.live_state;
create policy "staff change live" on public.live_state for update to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = live_state.id))
  with check (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = live_state.id));
grant select, insert, update on public.live_state to authenticated;

-- 4. The phone tracer is for managers only: the snack bar login can't read it
drop policy if exists "staff can read pings" on public.pings;
create policy "staff can read pings" on public.pings for select to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = pings.club and s.role = 'admin'));

-- 5. Golfer names and cart numbers: plain characters only
alter table public.pings drop constraint if exists pings_plain_text;
alter table public.pings add constraint pings_plain_text
  check (coalesce(golfer,'') ~ '^[A-Za-z0-9 .''-]*$' and coalesce(cart,'') ~ '^[A-Za-z0-9]*$' and device ~ '^[a-z0-9]+$') not valid;

-- 6. Adding staff (after they accept the invite in Authentication > Users):
-- insert into public.staff (user_id, name, role)
--   select id, 'Snack bar tablet', 'snackbar' from auth.users where email = 'SNACK BAR LOGIN EMAIL';
-- insert into public.staff (user_id, name, role)
--   select id, 'Chris Eichstaedt', 'admin' from auth.users where email = 'CHRIS EMAIL';

-- 7. Daily archive: each closed business day's orders, time clock and log
create table if not exists public.orders_history (
  id bigint generated always as identity primary key,
  club text not null default 'tradition',
  day date not null,
  data jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.orders_history enable row level security;
drop policy if exists "staff add history" on public.orders_history;
create policy "staff add history" on public.orders_history for insert to authenticated
  with check (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = orders_history.club));
drop policy if exists "managers read history" on public.orders_history;
create policy "managers read history" on public.orders_history for select to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = orders_history.club and s.role = 'admin'));
grant select, insert on public.orders_history to authenticated;
grant usage on all sequences in schema public to authenticated;

-- 8. Cap on golfer phone pings: 2,000 per phone per day (stops a script from filling the database)
create or replace function public.pings_cap() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.pings where device = new.device and t > now() - interval '1 day') >= 2000 then
    raise exception 'ping limit reached';
  end if;
  return new;
end $$;
drop trigger if exists pings_cap on public.pings;
create trigger pings_cap before insert on public.pings for each row execute function public.pings_cap();
create index if not exists pings_device_t on public.pings (device, t);
