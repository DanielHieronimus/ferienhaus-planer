-- Ferienhaus-Planer: Datenbank für gemeinsames Planen
-- In Supabase unter "SQL Editor" -> "New query" komplett einfügen und auf "Run" klicken.

create extension if not exists pgcrypto;

create table if not exists public.trips (
  id uuid primary key default gen_random_uuid(),
  title text not null default '',
  d1 date,
  d2 date,
  dest jsonb,                                   -- Ziel {lat, lon, name}
  join_code text not null unique default encode(gen_random_bytes(9), 'hex'),
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.members (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references public.trips(id) on delete cascade,
  user_id uuid,                                 -- leer = eingetragen, aber noch nicht beigetreten
  name text not null,
  start jsonb,                                  -- eigener Startort {lat, lon, name}
  created_at timestamptz not null default now(),
  unique (trip_id, user_id)
);

create table if not exists public.tasks (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references public.trips(id) on delete cascade,
  title text not null,
  assignee uuid references public.members(id) on delete set null,
  due date,
  done boolean not null default false,
  done_by text,
  done_at timestamptz,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);

create index if not exists members_trip on public.members(trip_id);
create index if not exists members_user on public.members(user_id);
create index if not exists tasks_trip on public.tasks(trip_id);

-- Hilfsfunktion: ist der angemeldete Nutzer Mitglied der Reise?
create or replace function public.is_member(t uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from members where trip_id = t and user_id = auth.uid());
$$;

alter table public.trips enable row level security;
alter table public.members enable row level security;
alter table public.tasks enable row level security;

drop policy if exists trips_sel on public.trips;
drop policy if exists trips_upd on public.trips;
drop policy if exists trips_del on public.trips;
create policy trips_sel on public.trips for select using (is_member(id));
create policy trips_upd on public.trips for update using (is_member(id));
create policy trips_del on public.trips for delete using (created_by = auth.uid());

drop policy if exists members_sel on public.members;
drop policy if exists members_ins on public.members;
drop policy if exists members_upd on public.members;
drop policy if exists members_del on public.members;
create policy members_sel on public.members for select using (is_member(trip_id));
create policy members_ins on public.members for insert with check (user_id is null and is_member(trip_id));
create policy members_upd on public.members for update using (is_member(trip_id));
create policy members_del on public.members for delete using (is_member(trip_id));

drop policy if exists tasks_all on public.tasks;
create policy tasks_all on public.tasks for all using (is_member(trip_id)) with check (is_member(trip_id));

-- Reise anlegen (legt dich gleich als Mitglied an)
create or replace function public.create_trip(p_title text, p_d1 date, p_d2 date, p_dest jsonb, p_name text, p_start jsonb, p_people text[] default '{}')
returns uuid language plpgsql security definer set search_path = public as $$
declare tid uuid; n text;
begin
  if auth.uid() is null then raise exception 'nicht angemeldet'; end if;
  insert into trips(title, d1, d2, dest, created_by) values (coalesce(p_title,''), p_d1, p_d2, p_dest, auth.uid()) returning id into tid;
  insert into members(trip_id, user_id, name, start) values (tid, auth.uid(), coalesce(nullif(p_name,''),'Ich'), p_start);
  foreach n in array coalesce(p_people,'{}') loop
    insert into members(trip_id, name) values (tid, n);
  end loop;
  return tid;
end $$;

-- Einladung ansehen, bevor man beitritt
create or replace function public.peek_trip(p_code text)
returns json language sql security definer stable set search_path = public as $$
  select json_build_object('id', t.id, 'title', t.title, 'd1', t.d1, 'd2', t.d2, 'dest', t.dest,
    'by', (select name from members m where m.trip_id = t.id and m.user_id = t.created_by limit 1),
    'open', coalesce((select json_agg(json_build_object('id', m.id, 'name', m.name)) from members m where m.trip_id = t.id and m.user_id is null), '[]'::json),
    'member', exists (select 1 from members m where m.trip_id = t.id and m.user_id = auth.uid()))
  from trips t where t.join_code = p_code;
$$;

-- Einer Reise beitreten (als neuer Name oder als bereits eingetragene Person)
create or replace function public.join_trip(p_code text, p_name text, p_claim uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare tid uuid;
begin
  if auth.uid() is null then raise exception 'nicht angemeldet'; end if;
  select id into tid from trips where join_code = p_code;
  if tid is null then raise exception 'Einladung ungültig'; end if;
  if exists (select 1 from members where trip_id = tid and user_id = auth.uid()) then return tid; end if;
  if p_claim is not null and exists (select 1 from members where id = p_claim and trip_id = tid and user_id is null) then
    update members set user_id = auth.uid() where id = p_claim;
  else
    insert into members(trip_id, user_id, name) values (tid, auth.uid(), coalesce(nullif(p_name,''),'Gast'));
  end if;
  return tid;
end $$;

grant select, insert, update, delete on public.trips, public.members, public.tasks to authenticated;
grant all on public.trips, public.members, public.tasks to service_role;
grant execute on function public.create_trip, public.peek_trip, public.join_trip, public.is_member to authenticated;

-- Live-Aktualisierung einschalten
do $$ begin
  begin alter publication supabase_realtime add table public.trips; exception when others then null; end;
  begin alter publication supabase_realtime add table public.members; exception when others then null; end;
  begin alter publication supabase_realtime add table public.tasks; exception when others then null; end;
end $$;
