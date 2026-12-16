-- Notbetreuung Kita – Supabase-Schema
-- Einmal im Supabase-Dashboard unter "SQL Editor" komplett ausführen.
-- Rollen: admin, vorstand, eltern. Wer sich als ERSTE Person anmeldet, wird Admin.
-- Eltern bekommen Zugriff, sobald Vorstand/Admin ihre E-Mail-Adresse bei einem Kind einträgt.

-- ───────────── Tabellen ─────────────
create table if not exists public.settings (
  id int primary key default 1 check (id = 1),
  kita_name text not null default ''
);
insert into public.settings (id) values (1) on conflict do nothing;

create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  email text not null,
  role text not null default 'eltern' check (role in ('admin','vorstand','eltern')),
  created_at timestamptz not null default now()
);

create table if not exists public.kids (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(name) between 1 and 60),
  team text not null check (team in ('A','B')),
  created_at timestamptz not null default now()
);

create table if not exists public.kid_parents (
  kid_id uuid not null references public.kids on delete cascade,
  email text not null check (email = lower(email) and position('@' in email) > 1),
  primary key (kid_id, email)
);

create table if not exists public.days (
  id date primary key,
  team text not null check (team in ('A','B')),
  places int check (places between 1 and 60),
  deadline timestamptz,
  note text not null default '' check (length(note) <= 200)
);

create table if not exists public.entries (
  day_id date not null references public.days on delete cascade,
  kid_id uuid not null references public.kids on delete cascade,
  status text not null check (status in ('need','none','want')),
  updated_at timestamptz not null default now(),
  primary key (day_id, kid_id)
);

create table if not exists public.draws (
  day_id date primary key references public.days on delete cascade,
  ordering uuid[] not null,
  free int not null,
  drawn_at timestamptz not null default now(),
  drawn_by uuid
);

create table if not exists public.swaps (
  id uuid primary key default gen_random_uuid(),
  kid1 uuid not null references public.kids on delete cascade,
  day1 date not null references public.days on delete cascade,
  day2 date not null references public.days on delete cascade,
  kid2 uuid references public.kids on delete cascade,
  status text not null default 'open' check (status in ('open','ok','x')),
  created_at timestamptz not null default now(),
  accepted_at timestamptz,
  check (day1 <> day2)
);

-- Zeitstempel bei Änderungen immer vom Server
create or replace function public.touch_entry() returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;
drop trigger if exists entries_touch on public.entries;
create trigger entries_touch before insert or update on public.entries
  for each row execute function public.touch_entry();

-- ───────────── Hilfsfunktionen ─────────────
create or replace function public.my_email() returns text
language sql stable as $$ select lower(coalesce(auth.jwt() ->> 'email', '')) $$;

create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select role from profiles where id = auth.uid() $$;

create or replace function public.is_board() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select role in ('admin','vorstand') from profiles where id = auth.uid()), false) $$;

create or replace function public.is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_board() or exists (select 1 from kid_parents where email = public.my_email()) $$;

create or replace function public.my_kid(k uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from kid_parents where kid_id = k and email = public.my_email()) $$;

-- Kinder, die an einem Tag regulär (oder durch Tausch) zur Gruppe gehören
create or replace function public.day_base(p_day date) returns setof uuid
language sql stable security definer set search_path = public as $$
  with d as (select team from days where id = p_day),
       s as (select * from swaps where status = 'ok' and (day1 = p_day or day2 = p_day))
  select k.id from kids k, d where k.team = d.team
     and k.id not in (select kid1 from s where day1 = p_day)
     and k.id not in (select kid2 from s where day2 = p_day and kid2 is not null)
  union select kid2 from s where day1 = p_day and kid2 is not null
  union select kid1 from s where day2 = p_day $$;

-- Neues Konto → Profil. Das allererste Konto wird Admin.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(4711);
  insert into profiles (id, email, role)
  values (new.id, lower(coalesce(new.email, '')),
          case when exists (select 1 from profiles where role = 'admin') then 'eltern' else 'admin' end)
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ───────────── Aktionen (atomar, mit Prüfung) ─────────────
create or replace function public.do_draw(p_day date) returns void
language plpgsql security definer set search_path = public as $$
declare d days; base uuid[]; places int; occ int; free int; appl uuid[];
begin
  if not is_member() then raise exception 'Kein Zugriff'; end if;
  select * into d from days where id = p_day;
  if not found then raise exception 'Tag nicht gefunden'; end if;
  if d.id < current_date then raise exception 'Der Tag ist vorbei'; end if;
  if d.deadline is not null and d.deadline > now() and not is_board() then
    raise exception 'Die Rückmeldefrist läuft noch'; end if;
  select coalesce(array_agg(x), '{}') into base from day_base(p_day) x;
  places := coalesce(d.places, (select count(*) from kids where team = d.team));
  select count(*) into occ from unnest(base) b
    where not exists (select 1 from entries e where e.day_id = p_day and e.kid_id = b and e.status = 'none');
  free := greatest(0, places - occ);
  select coalesce(array_agg(kid_id order by random()), '{}') into appl
    from entries where day_id = p_day and status = 'want' and not (kid_id = any(base));
  if free = 0 or cardinality(appl) <= free then raise exception 'Losen ist gerade nicht nötig'; end if;
  insert into draws (day_id, ordering, free, drawn_by) values (p_day, appl, free, auth.uid())
    on conflict (day_id) do nothing;
  if not found then raise exception 'Es wurde bereits gelost'; end if;
end $$;

create or replace function public.accept_swap(p_id uuid, p_kid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare s swaps;
begin
  if not (my_kid(p_kid) or is_board()) then raise exception 'Nur für das eigene Kind'; end if;
  select * into s from swaps where id = p_id for update;
  if not found or s.status <> 'open' then raise exception 'Das Angebot ist nicht mehr offen'; end if;
  if s.kid2 is not null and s.kid2 <> p_kid then raise exception 'Das Angebot gilt einem anderen Kind'; end if;
  if s.day1 < current_date or s.day2 < current_date then raise exception 'Der Tag ist vorbei'; end if;
  if not exists (select 1 from day_base(s.day2) x where x = p_kid) then
    raise exception 'Dein Kind hat an diesem Tag keinen Platz zum Tauschen'; end if;
  if exists (select 1 from day_base(s.day1) x where x = p_kid) then
    raise exception 'Dein Kind ist an diesem Tag schon dran'; end if;
  update swaps set kid2 = p_kid, status = 'ok', accepted_at = now() where id = p_id;
  insert into entries (day_id, kid_id, status) values (s.day1, p_kid, 'need'), (s.day2, s.kid1, 'need')
    on conflict (day_id, kid_id) do update set status = 'need';
end $$;

create or replace function public.cancel_swap(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare s swaps;
begin
  select * into s from swaps where id = p_id for update;
  if not found or s.status = 'x' then return; end if;
  if s.status = 'open' and not (my_kid(s.kid1) or is_board()) then raise exception 'Kein Zugriff'; end if;
  if s.status = 'ok' and not (my_kid(s.kid1) or my_kid(s.kid2) or is_board()) then raise exception 'Kein Zugriff'; end if;
  if s.status = 'ok' then
    delete from entries where (day_id = s.day1 and kid_id = s.kid2) or (day_id = s.day2 and kid_id = s.kid1);
  end if;
  update swaps set status = 'x' where id = p_id;
end $$;

revoke execute on function public.do_draw(date), public.accept_swap(uuid, uuid), public.cancel_swap(uuid) from public, anon;
grant execute on function public.do_draw(date), public.accept_swap(uuid, uuid), public.cancel_swap(uuid) to authenticated;

-- ───────────── Grundrechte für angemeldete Nutzer ─────────────
-- Neue Supabase-Projekte geben Tabellen nicht mehr automatisch frei. Was jemand
-- wirklich sehen und ändern darf, entscheiden danach die Regeln (RLS) weiter unten.
grant usage on schema public to authenticated;
grant select, update on public.settings, public.profiles to authenticated;
grant select, insert, update, delete on public.kids, public.kid_parents, public.days, public.entries to authenticated;
grant select, delete on public.draws to authenticated;
grant select, insert on public.swaps to authenticated;
grant execute on function public.my_email(), public.my_role(), public.is_board(), public.is_member(),
  public.my_kid(uuid), public.day_base(date) to authenticated;
revoke all on public.settings, public.profiles, public.kids, public.kid_parents, public.days,
  public.entries, public.draws, public.swaps from anon;

-- ───────────── Zugriffsregeln (Row Level Security) ─────────────
alter table public.settings enable row level security;
alter table public.profiles enable row level security;
alter table public.kids enable row level security;
alter table public.kid_parents enable row level security;
alter table public.days enable row level security;
alter table public.entries enable row level security;
alter table public.draws enable row level security;
alter table public.swaps enable row level security;

drop policy if exists "lesen" on public.settings;
drop policy if exists "vorstand" on public.settings;
create policy "lesen" on public.settings for select to authenticated using (is_member());
create policy "vorstand" on public.settings for update to authenticated using (is_board()) with check (is_board());

drop policy if exists "lesen" on public.profiles;
drop policy if exists "admin" on public.profiles;
create policy "lesen" on public.profiles for select to authenticated using (id = auth.uid() or is_board());
create policy "admin" on public.profiles for update to authenticated using (my_role() = 'admin') with check (my_role() = 'admin');

drop policy if exists "lesen" on public.kids;
drop policy if exists "vorstand" on public.kids;
create policy "lesen" on public.kids for select to authenticated using (is_member());
create policy "vorstand" on public.kids for all to authenticated using (is_board()) with check (is_board());

drop policy if exists "lesen" on public.kid_parents;
drop policy if exists "vorstand" on public.kid_parents;
create policy "lesen" on public.kid_parents for select to authenticated using (email = my_email() or is_board());
create policy "vorstand" on public.kid_parents for all to authenticated using (is_board()) with check (is_board());

drop policy if exists "lesen" on public.days;
drop policy if exists "vorstand" on public.days;
create policy "lesen" on public.days for select to authenticated using (is_member());
create policy "vorstand" on public.days for all to authenticated using (is_board()) with check (is_board());

drop policy if exists "lesen" on public.entries;
drop policy if exists "schreiben" on public.entries;
create policy "lesen" on public.entries for select to authenticated using (is_member());
create policy "schreiben" on public.entries for all to authenticated
  using (is_board() or (my_kid(kid_id) and day_id >= current_date))
  with check (is_board() or (my_kid(kid_id) and day_id >= current_date));

drop policy if exists "lesen" on public.draws;
drop policy if exists "vorstand" on public.draws;
create policy "lesen" on public.draws for select to authenticated using (is_member());
create policy "vorstand" on public.draws for delete to authenticated using (is_board());

drop policy if exists "lesen" on public.swaps;
drop policy if exists "anbieten" on public.swaps;
create policy "lesen" on public.swaps for select to authenticated using (is_member());
create policy "anbieten" on public.swaps for insert to authenticated
  with check (status = 'open' and kid2 is distinct from kid1 and (my_kid(kid1) or is_board())
              and exists (select 1 from day_base(day1) x where x = kid1)
              and not exists (select 1 from day_base(day2) x where x = kid1));

-- ───────────── Live-Aktualisierung ─────────────
do $$
declare t text;
begin
  foreach t in array array['settings','kids','kid_parents','days','entries','draws','swaps','profiles'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
exception when undefined_object then null; -- lokal ohne Supabase
end $$;
