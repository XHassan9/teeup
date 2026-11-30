-- Tradition by TAZ · Course Companion tracer
-- Paste this whole file into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once.

-- 1. Where every phone ping is stored
create table if not exists public.pings (
  id          bigint generated always as identity primary key,
  club        text        not null default 'tradition',
  device      text        not null check (char_length(device) between 4 and 16),
  golfer      text        check (char_length(golfer) <= 20),
  cart        text        check (char_length(cart) <= 4),
  hole        smallint    check (hole between 0 and 17),
  x           integer     check (x between -200 and 1900),
  y           integer     check (y between -200 and 1200),
  kind        text        not null check (kind in ('open','move','mark','chk','round')),
  acc         integer     check (acc between 0 and 500),
  rf          integer     check (rf between 0 and 700),      -- rangefinder yards (field test)
  t           timestamptz not null,
  created_at  timestamptz not null default now()
);
create index if not exists pings_club_t on public.pings (club, t);

-- 2. Who counts as staff (can see the tracer)
create table if not exists public.staff (
  user_id uuid primary key references auth.users(id) on delete cascade,
  name    text,
  club    text not null default 'tradition'
);

-- 3. Security: anyone with the app can ADD a ping; only staff can READ them
alter table public.pings enable row level security;
alter table public.staff enable row level security;

drop policy if exists "phones can add pings" on public.pings;
create policy "phones can add pings" on public.pings
  for insert to anon, authenticated
  with check (club = 'tradition' and t > now() - interval '1 day' and t < now() + interval '10 minutes');

drop policy if exists "staff can read pings" on public.pings;
create policy "staff can read pings" on public.pings
  for select to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = pings.club));

drop policy if exists "staff can see own row" on public.staff;
create policy "staff can see own row" on public.staff
  for select to authenticated using (user_id = auth.uid());

-- 3b. Table permissions (new Supabase projects don't grant these automatically)
grant usage on schema public to anon, authenticated;
grant insert on public.pings to anon, authenticated;
grant select on public.pings to authenticated;
grant select on public.staff to authenticated;
grant usage on all sequences in schema public to anon, authenticated;

-- 4. Keep 30 days of history, then clean up automatically (runs 3:15 AM UTC daily)
create extension if not exists pg_cron;
select cron.unschedule(jobid) from cron.job where jobname = 'tradition-pings-cleanup';
select cron.schedule('tradition-pings-cleanup', '15 3 * * *',
  $$delete from public.pings where t < now() - interval '30 days'$$);

-- 5. AFTER you create your staff login (Authentication > Users > Add user),
--    run this line with your email to make yourself staff:
-- insert into public.staff (user_id, name)
--   select id, 'Xander' from auth.users where email = 'xander@hassantranspo.com'
--   on conflict (user_id) do nothing;
