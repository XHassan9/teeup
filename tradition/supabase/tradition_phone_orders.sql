-- Tradition by TAZ · Phone orders from golfers + public pickup board
-- Golfers never sign in. They can only call these two functions; they can't read or change anything else.

create table if not exists public.app_orders (
  id          bigint generated always as identity primary key,
  club        text not null default 'tradition',
  token       text not null unique,
  device      text not null,
  name        text not null,
  cart        text,
  pickup      text,
  note        text,
  items       jsonb not null,
  created_at  timestamptz not null default now(),
  taken_at    timestamptz,
  order_no    int
);
alter table public.app_orders enable row level security;
drop policy if exists "staff read app orders" on public.app_orders;
create policy "staff read app orders" on public.app_orders for select to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = app_orders.club));
drop policy if exists "staff take app orders" on public.app_orders;
create policy "staff take app orders" on public.app_orders for update to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = app_orders.club))
  with check (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.club = app_orders.club));
grant select, update on public.app_orders to authenticated;
create index if not exists app_orders_open on public.app_orders (club, taken_at) where taken_at is null;

-- Golfer sends an order (pay at pickup). Checked and rate-limited here; prices are set by the grill tablet from the real menu.
create or replace function public.submit_order(p_device text, p_name text, p_cart text, p_pickup text, p_note text, p_items jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare tok text;
begin
  if p_device !~ '^[a-z0-9]{4,40}$' then raise exception 'bad device'; end if;
  if coalesce(p_name,'') !~ '^[A-Za-z0-9 .''-]{1,24}$' then raise exception 'Please enter a first name'; end if;
  if coalesce(p_cart,'') !~ '^[A-Za-z0-9]{0,4}$' then raise exception 'bad cart'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) not between 1 and 20 then raise exception 'bad items'; end if;
  if (select count(*) from public.app_orders where device = p_device and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'Too many orders from this phone. Please call the grill.'; end if;
  if (select count(*) from public.app_orders where created_at > now() - interval '10 minutes') >= 60 then
    raise exception 'The grill is very busy. Please order at the counter.'; end if;
  tok := replace(gen_random_uuid()::text, '-', '');
  insert into public.app_orders (token, device, name, cart, pickup, note, items)
  values (tok, p_device, p_name, nullif(p_cart,''), left(coalesce(p_pickup,''),20), left(coalesce(p_note,''),80), p_items);
  return tok;
end $$;
revoke all on function public.submit_order(text,text,text,text,text,jsonb) from public;
grant execute on function public.submit_order(text,text,text,text,text,jsonb) to anon, authenticated;

-- Golfer checks their own order with the secret token they got back
create or replace function public.order_status(p_token text)
returns json language sql security definer set search_path = public as $$
  select json_build_object('no', a.order_no, 'taken', a.taken_at is not null,
    'status', (select o->>'status' from public.live_state l, jsonb_array_elements(l.data->'orders') o
               where l.id = a.club and (o->>'appId')::bigint = a.id limit 1))
  from public.app_orders a where a.token = p_token
$$;
revoke all on function public.order_status(text) from public;
grant execute on function public.order_status(text) to anon, authenticated;

-- Public pickup board + sold-out list: order numbers, status and first initial only
create or replace function public.board_state()
returns json language sql security definer set search_path = public as $$
  select json_build_object(
    'orders', coalesce((select json_agg(json_build_object('no',(o->>'no')::int,'st',o->>'status','src',o->>'src','n',left(o->>'name',1)))
                        from public.live_state l, jsonb_array_elements(l.data->'orders') o
                        where l.id = 'tradition' and o->>'status' in ('new','cooking','ready')), '[]'::json),
    'out', coalesce((select data->'out' from public.live_state where id = 'tradition'), '[]'::jsonb))
$$;
revoke all on function public.board_state() from public;
grant execute on function public.board_state() to anon, authenticated;
