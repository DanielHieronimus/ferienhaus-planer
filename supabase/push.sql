-- Ferienhaus-Planer, Teil 2: Zugriffsrechte und Push-Benachrichtigungen
-- In Supabase unter "SQL Editor" -> "New query" komplett einfügen und auf "Run" klicken.

-- Seit 2026 bekommen neue Tabellen in Supabase keine Zugriffsrechte mehr automatisch.
grant select, insert, update, delete on public.trips, public.members, public.tasks to authenticated;
grant all on public.trips, public.members, public.tasks to service_role;

create extension if not exists pg_net;

-- Geräte, die Benachrichtigungen bekommen möchten
create table if not exists public.push_subs (
  endpoint text primary key,
  user_id uuid not null default auth.uid(),
  p256dh text not null,
  auth text not null,
  created_at timestamptz not null default now()
);
alter table public.push_subs enable row level security;
drop policy if exists push_own on public.push_subs;
create policy push_own on public.push_subs for all using (user_id = auth.uid()) with check (user_id = auth.uid());
grant select, insert, update, delete on public.push_subs to authenticated;
grant all on public.push_subs to service_role;

-- Warteschlange für Benachrichtigungen (nur der Server liest sie)
create table if not exists public.push_outbox (
  id bigserial primary key,
  user_id uuid not null,
  title text not null,
  body text not null,
  url text,
  created_at timestamptz not null default now()
);
alter table public.push_outbox enable row level security;
grant all on public.push_outbox to service_role;
grant usage, select on sequence public.push_outbox_id_seq to service_role;

-- Bei neuer Zuweisung oder erledigter Aufgabe Benachrichtigungen vormerken und den Versand anstoßen
create or replace function public.task_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  trip_title text; actor text; who uuid; n int := 0; k int;
  link text := 'https://danielhieronimus.github.io/ferienhaus-planer/#trip=' || new.trip_id;
begin
  select coalesce(nullif(title, ''), 'eure Reise') into trip_title from trips where id = new.trip_id;
  select name into actor from members where trip_id = new.trip_id and user_id = auth.uid() limit 1;
  if new.assignee is not null and (tg_op = 'INSERT' or new.assignee is distinct from old.assignee) and not new.done then
    select user_id into who from members where id = new.assignee;
    if who is not null and who is distinct from auth.uid() then
      insert into push_outbox(user_id, title, body, url)
      values (who, 'Neue Aufgabe für dich', coalesce(actor, 'Jemand') || ': „' || new.title || '“ (' || trip_title || ')', link);
      n := n + 1;
    end if;
  end if;
  if tg_op = 'UPDATE' and new.done and not old.done then
    insert into push_outbox(user_id, title, body, url)
    select distinct m.user_id, 'Aufgabe erledigt ✓',
           coalesce(nullif(new.done_by, ''), actor, 'Jemand') || ' hat „' || new.title || '“ erledigt (' || trip_title || ')', link
    from members m where m.trip_id = new.trip_id and m.user_id is not null and m.user_id is distinct from auth.uid();
    get diagnostics k = row_count;
    n := n + k;
  end if;
  if n > 0 then
    perform net.http_post(url := 'https://prxcuypwzpjzkcdrvdlw.supabase.co/functions/v1/push', body := '{}'::jsonb,
      headers := '{"Content-Type": "application/json", "apikey": "sb_publishable_dL4zaGLWXTCjiUjRKdiJLw_VPXvwBFz"}'::jsonb);
  end if;
  return new;
end $$;

drop trigger if exists tasks_notify on public.tasks;
create trigger tasks_notify after insert or update on public.tasks
  for each row execute function public.task_notify();
