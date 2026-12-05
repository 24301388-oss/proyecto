-- Esquema inicial de SIEU para Supabase.
-- Ejecuta este archivo en Supabase > SQL Editor.

create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  matricula text not null unique check (matricula ~ '^[0-9]{8}$'),
  carrera text not null check (length(btrim(carrera)) > 0),
  created_at timestamptz not null default now()
);

create table if not exists public.parking_spots (
  spot_id text primary key,
  zone text not null,
  type text not null check (type in ('regular', 'accessible'))
);

insert into public.parking_spots (spot_id, zone, type)
select 'N' || lpad(n::text, 2, '0'), 'Fila norte', 'regular'
from generate_series(1, 20) as s(n)
union all
select 'P' || lpad(n::text, 2, '0'), 'Zona preferencial', 'accessible'
from generate_series(1, 4) as s(n)
union all
select 'Q' || lpad(n::text, 2, '0'), 'Zona preferencial', 'accessible'
from generate_series(1, 2) as s(n)
union all
select 'C' || lpad(n::text, 2, '0'), 'Fila central', 'regular'
from generate_series(1, 13) as s(n)
union all
select 'G' || lpad(n::text, 2, '0'), 'Estacionamiento general', 'regular'
from generate_series(1, 13) as s(n)
union all
select 'S' || lpad(n::text, 2, '0'), 'Fila sur', 'regular'
from generate_series(1, 15) as s(n)
union all
select 'LW' || lpad(n::text, 2, '0'), 'Lateral poniente', 'regular'
from generate_series(1, 5) as s(n)
union all
select 'LE' || lpad(n::text, 2, '0'), 'Lateral oriente', 'regular'
from generate_series(1, 6) as s(n)
on conflict (spot_id) do update
set zone = excluded.zone, type = excluded.type;

create table if not exists public.reservations (
  spot_id text primary key references public.parking_spots (spot_id) on delete cascade,
  user_id uuid not null unique references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now()
);

-- Esta tabla contiene únicamente los identificadores de cajones ocupados,
-- para que las actualizaciones en vivo no expongan matrículas ni placas.
create table if not exists public.reserved_spots (
  spot_id text primary key references public.parking_spots (spot_id) on delete cascade
);

create table if not exists public.vehicles (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  model text not null default '',
  plate text not null unique check (plate ~ '^[A-Z0-9 -]{3,12}$')
);

create or replace function public.sync_reserved_spot()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.reserved_spots (spot_id) values (new.spot_id);
    return new;
  end if;

  delete from public.reserved_spots where spot_id = old.spot_id;
  return old;
end;
$$;

revoke all on function public.sync_reserved_spot() from public, anon, authenticated;

drop trigger if exists reservations_sync_reserved_spots on public.reservations;
create trigger reservations_sync_reserved_spots
after insert or delete on public.reservations
for each row execute function public.sync_reserved_spot();

insert into public.reserved_spots (spot_id)
select spot_id from public.reservations
on conflict (spot_id) do nothing;

alter table public.profiles enable row level security;
alter table public.parking_spots enable row level security;
alter table public.reservations enable row level security;
alter table public.reserved_spots enable row level security;
alter table public.vehicles enable row level security;

revoke all on table public.profiles, public.parking_spots, public.reservations,
  public.reserved_spots, public.vehicles from anon, authenticated;

grant select on table public.profiles, public.parking_spots to authenticated;
grant select (spot_id) on table public.reservations to authenticated;
grant insert (spot_id, user_id) on table public.reservations to authenticated;
grant delete on table public.reservations to authenticated;
grant select (spot_id) on table public.reserved_spots to authenticated;
grant select on table public.vehicles to authenticated;
grant insert (user_id, model, plate) on table public.vehicles to authenticated;
grant update (user_id, model, plate) on table public.vehicles to authenticated;

drop policy if exists "Read own profile" on public.profiles;
create policy "Read own profile" on public.profiles
for select to authenticated
using ((select auth.uid()) = id);

drop policy if exists "Read parking spots" on public.parking_spots;
create policy "Read parking spots" on public.parking_spots
for select to authenticated
using (true);

drop policy if exists "Read own reservation" on public.reservations;
create policy "Read own reservation" on public.reservations
for select to authenticated
using ((select auth.uid()) = user_id);

drop policy if exists "Create own reservation" on public.reservations;
create policy "Create own reservation" on public.reservations
for insert to authenticated
with check ((select auth.uid()) = user_id);

drop policy if exists "Cancel own reservation" on public.reservations;
create policy "Cancel own reservation" on public.reservations
for delete to authenticated
using ((select auth.uid()) = user_id);

drop policy if exists "Read reserved spot ids" on public.reserved_spots;
create policy "Read reserved spot ids" on public.reserved_spots
for select to authenticated
using (true);

drop policy if exists "Read own vehicle" on public.vehicles;
create policy "Read own vehicle" on public.vehicles
for select to authenticated
using ((select auth.uid()) = user_id);

drop policy if exists "Create own vehicle" on public.vehicles;
create policy "Create own vehicle" on public.vehicles
for insert to authenticated
with check ((select auth.uid()) = user_id);

drop policy if exists "Update own vehicle" on public.vehicles;
create policy "Update own vehicle" on public.vehicles
for update to authenticated
using ((select auth.uid()) = user_id)
with check ((select auth.uid()) = user_id);

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1
       from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'reserved_spots'
     ) then
    execute 'alter publication supabase_realtime add table public.reserved_spots';
  end if;
end;
$$;
