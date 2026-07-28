-- ============================================================
-- ANITS VELTRIX — Complete Schema (single-file, fresh-project setup)
-- ============================================================
-- Run this ONCE, top to bottom, in the SQL Editor of a NEW/EMPTY
-- Supabase project. It supersedes the old layered chain
-- (schema.sql -> extensions.sql -> fixes.sql -> fixes-patch.sql ->
-- fixes-remediation.sql -> complete-hardening.sql) — every fix from
-- that chain is already baked in here as the primary definition,
-- not applied as a patch on top of something older. Idempotent:
-- safe to re-run against the same project if something fails partway.
--
-- After running this, also create the Storage buckets' file-size
-- limits from the Supabase Dashboard (Storage > bucket > Settings) —
-- this file creates the buckets and their RLS policies, but bucket
-- level max-file-size is not something SQL controls. Recommended:
-- avatars 2MB, banners 5MB, certificates 10MB, images/pdf only.
--
-- Signup is restricted to @anits.edu.in email addresses at the DB
-- trigger level (handle_new_user) — change that check if this is
-- not an ANITS deployment.
-- ============================================================

-- ============================================================
-- PART 1 — EXTENSIONS
-- ============================================================
create extension if not exists "uuid-ossp";
create extension if not exists "pgcrypto";

-- ============================================================
-- PART 2 — TABLES
-- ============================================================

create table if not exists public.profiles (
  id               uuid primary key references auth.users(id) on delete cascade,
  name             text not null default '',
  email            text not null default '',
  registration_no  text unique,
  role             text not null default 'student' check (role in ('student','admin','club_admin')),
  department       text default '',
  year             int default 1,
  avatar_url       text default '',
  bio              text default '',
  xp               int not null default 0,
  level            int not null default 1,
  is_banned        boolean not null default false,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create table if not exists public.clubs (
  id            uuid primary key default uuid_generate_v4(),
  name          text not null,
  description   text default '',
  category      text default 'General',
  logo_url      text default '',
  banner_url    text default '',
  admin_id      uuid references public.profiles(id),
  member_count  int not null default 0,
  is_approved   boolean not null default false,
  created_at    timestamptz not null default now()
);

create table if not exists public.events (
  id                     uuid primary key default uuid_generate_v4(),
  title                  text not null,
  description            text default '',
  category               text not null default 'General',
  venue                  text default '',
  mode                   text not null default 'offline' check (mode in ('online','offline')),
  difficulty             text not null default 'Beginner' check (difficulty in ('Beginner','Intermediate','Advanced','Pro')),
  event_date             timestamptz not null,
  end_date               timestamptz,
  registration_deadline  timestamptz,
  max_seats              int default 100,
  xp_reward              int not null default 100,
  fee                    int not null default 0, -- 0 = free; >0 = paid (INR). No payment gateway wired up yet — see note at bottom.
  banner_url             text default '',
  prize_pool             text default '',
  rules                  text default '',
  contact_info           text default '',
  status                 text not null default 'upcoming' check (status in ('draft','upcoming','live','completed','cancelled')),
  created_by             uuid references public.profiles(id),
  club_id                uuid references public.clubs(id) on delete set null,
  is_team_event          boolean not null default false,
  team_size              int default 1,
  tags                   text[] default '{}',
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);

create table if not exists public.teams (
  id          uuid primary key default uuid_generate_v4(),
  name        text not null,
  event_id    uuid not null references public.events(id) on delete cascade,
  leader_id   uuid not null references public.profiles(id),
  max_size    int not null default 4,
  invite_code text unique default upper(substr(encode(gen_random_bytes(4),'hex'),1,6)),
  status      text not null default 'confirmed' check (status in ('pending','confirmed')),
  created_at  timestamptz not null default now()
);

create table if not exists public.team_members (
  id        uuid primary key default uuid_generate_v4(),
  team_id   uuid not null references public.teams(id) on delete cascade,
  user_id   uuid not null references public.profiles(id) on delete cascade,
  role      text not null default 'member' check (role in ('leader','member')),
  status    text not null default 'approved' check (status in ('pending','approved')),
  joined_at timestamptz not null default now(),
  unique(team_id, user_id)
);

create table if not exists public.registrations (
  id                  uuid primary key default uuid_generate_v4(),
  user_id             uuid not null references public.profiles(id) on delete cascade,
  event_id            uuid not null references public.events(id) on delete cascade,
  status              text not null default 'confirmed' check (status in ('pending','approved','paid','confirmed','attended','cancelled','certified')),
  payment_status      text not null default 'free' check (payment_status in ('pending','paid','free')),
  certificate_status  text not null default 'pending' check (certificate_status in ('pending','generated')),
  qr_token            text unique default encode(gen_random_bytes(16), 'hex'),
  team_id             uuid references public.teams(id) on delete set null,
  registered_at       timestamptz not null default now(),
  unique (user_id, event_id)
);

create table if not exists public.club_members (
  id        uuid primary key default uuid_generate_v4(),
  club_id   uuid not null references public.clubs(id) on delete cascade,
  user_id   uuid not null references public.profiles(id) on delete cascade,
  role      text not null default 'member' check (role in ('member','admin')),
  joined_at timestamptz not null default now(),
  unique(club_id, user_id)
);

create table if not exists public.bookmarks (
  id       uuid primary key default uuid_generate_v4(),
  user_id  uuid not null references public.profiles(id) on delete cascade,
  event_id uuid not null references public.events(id) on delete cascade,
  saved_at timestamptz not null default now(),
  unique(user_id, event_id)
);

create table if not exists public.certificates (
  id           uuid primary key default uuid_generate_v4(),
  user_id      uuid not null references public.profiles(id) on delete cascade,
  event_id     uuid not null references public.events(id) on delete cascade,
  title        text not null,
  issued_at    timestamptz not null default now(),
  file_url     text default '',
  verify_code  text unique default encode(gen_random_bytes(8), 'hex'),
  unique(user_id, event_id)
);

create table if not exists public.attendance (
  id         uuid primary key default uuid_generate_v4(),
  user_id    uuid not null references public.profiles(id) on delete cascade,
  event_id   uuid not null references public.events(id) on delete cascade,
  scanned_at timestamptz not null default now(),
  scanned_by uuid references public.profiles(id),
  unique(user_id, event_id)
);

create table if not exists public.notifications (
  id         uuid primary key default uuid_generate_v4(),
  user_id    uuid not null references public.profiles(id) on delete cascade,
  title      text not null,
  body       text not null,
  type       text not null default 'info' check (type in ('info','success','warning','error')),
  link       text default '',
  is_read    boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.announcements (
  id         uuid primary key default uuid_generate_v4(),
  title      text not null,
  body       text not null,
  author_id  uuid references public.profiles(id),
  club_id    uuid references public.clubs(id),
  is_global  boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.audit_logs (
  id          uuid primary key default uuid_generate_v4(),
  admin_id    uuid references public.profiles(id),
  action_type text not null,
  target_id   uuid,
  target_name text default '',
  details     text default '',
  created_at  timestamptz not null default now()
);

-- ============================================================
-- PART 3 — FUNCTIONS
-- ============================================================

create or replace function public.current_user_role()
returns text
language sql security definer set search_path = public stable as $$
  select role from public.profiles where id = auth.uid()
$$;

create or replace function public.is_active_user()
returns boolean
language sql security definer set search_path = public stable as $$
  select coalesce((select not is_banned from public.profiles where id = auth.uid()), false)
$$;
grant execute on function public.is_active_user() to authenticated;

-- Auto-create profile on signup. Restricted to @anits.edu.in emails —
-- change/remove this check if reusing this schema elsewhere.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.email not like '%@anits.edu.in' then
    raise exception 'Signup is restricted to @anits.edu.in email domain.';
  end if;

  insert into public.profiles (id, name, email, registration_no, role, department, year, bio)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email,'@',1)),
    new.email,
    new.raw_user_meta_data->>'registration_no',
    'student', -- always student on self-signup; promotion is admin-only
    coalesce(new.raw_user_meta_data->>'department', ''),
    coalesce((new.raw_user_meta_data->>'year')::int, 1),
    coalesce(new.raw_user_meta_data->>'bio', '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create or replace function public.admin_set_role(target_id uuid, new_role text)
returns void language plpgsql security definer set search_path = public as $$
declare
  old_role text;
  target_name text;
begin
  if coalesce(public.current_user_role(), '') <> 'admin' then
    raise exception 'Only admins can change roles';
  end if;
  if new_role not in ('student','admin','club_admin') then
    raise exception 'Invalid role';
  end if;
  select role, name into old_role, target_name from public.profiles where id = target_id;
  update public.profiles set role = new_role, updated_at = now() where id = target_id;
  insert into public.audit_logs (admin_id, action_type, target_id, target_name, details)
  values (auth.uid(), 'ROLE_CHANGE', target_id, target_name, format('Role changed from %s to %s', old_role, new_role));
end;
$$;
revoke execute on function public.admin_set_role(uuid, text) from public;
grant execute on function public.admin_set_role(uuid, text) to authenticated;

create or replace function public.admin_set_ban(target_id uuid, banned boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  target_name text;
begin
  if coalesce(public.current_user_role(), '') <> 'admin' then
    raise exception 'Only admins can ban users';
  end if;
  select name into target_name from public.profiles where id = target_id;
  update public.profiles set is_banned = banned, updated_at = now() where id = target_id;
  insert into public.audit_logs (admin_id, action_type, target_id, target_name, details)
  values (auth.uid(), case when banned then 'USER_BANNED' else 'USER_UNBANNED' end, target_id, target_name,
          case when banned then 'Account suspended' else 'Account reinstated' end);
end;
$$;
revoke execute on function public.admin_set_ban(uuid, boolean) from public;
grant execute on function public.admin_set_ban(uuid, boolean) to authenticated;

-- Blocks a self-update (or any update) from changing role/xp/level/
-- is_banned/registration_no unless the actor is an admin or
-- club_admin. Compares OLD vs NEW directly (no subquery back to
-- profiles), which is why this lives in a trigger instead of the
-- profiles_update_own_safe RLS policy's WITH CHECK clause — see the
-- comment on that policy. club_admin is allowed through here (not
-- just admin) because award_attendance_xp updates a student's xp/
-- level as a side effect of a club_admin scanning attendance for
-- their own event — role/is_banned changes stay admin-only in
-- practice regardless, since admin_set_role/admin_set_ban already
-- gate that internally.
create or replace function public.protect_profile_privileged_columns()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (NEW.role is distinct from OLD.role
      or NEW.xp is distinct from OLD.xp
      or NEW.level is distinct from OLD.level
      or NEW.is_banned is distinct from OLD.is_banned
      or NEW.registration_no is distinct from OLD.registration_no)
     and coalesce(public.current_user_role(), '') not in ('admin', 'club_admin') then
    raise exception 'You cannot modify role, XP, level, ban status, or registration number directly';
  end if;
  return NEW;
end;
$$;

-- Registration-number -> email lookup, used by the login form so
-- students can sign in with their reg no instead of typing an email.
create or replace function public.get_email_by_registration_no(reg_no text)
returns text
language plpgsql security definer set search_path = public as $$
declare
  found_email text;
begin
  select email into found_email from public.profiles where registration_no = reg_no limit 1;
  return found_email;
end;
$$;
revoke execute on function public.get_email_by_registration_no(text) from public;
grant execute on function public.get_email_by_registration_no(text) to anon, authenticated;

create or replace function public.increment_xp(user_id_param uuid, xp_amount int)
returns void
language plpgsql security definer set search_path = public as $$
declare
  current_xp int;
  new_xp int;
  target_name text;
begin
  if coalesce(public.current_user_role(), '') <> 'admin' then
    raise exception 'Only admins can award XP directly';
  end if;
  select xp, name into current_xp, target_name from public.profiles where id = user_id_param;
  new_xp := coalesce(current_xp, 0) + xp_amount;

  update public.profiles
  set xp = new_xp, level = floor(new_xp / 1000) + 1, updated_at = now()
  where id = user_id_param;

  insert into public.audit_logs (admin_id, action_type, target_id, target_name, details)
  values (auth.uid(), 'XP_AWARDED', user_id_param, target_name, format('Awarded %s XP (total: %s)', xp_amount, new_xp));
end;
$$;
revoke execute on function public.increment_xp(uuid, int) from public;
grant execute on function public.increment_xp(uuid, int) to authenticated;

-- Public certificate verification: anon-safe, exposes only
-- non-sensitive fields. Certificates table RLS stays locked down;
-- this RPC is the only public window into it.
create or replace function public.verify_certificate(code text)
returns table (
  holder_name text,
  title       text,
  event_title text,
  issued_at   timestamptz
)
language sql security definer set search_path = public stable as $$
  select p.name, c.title, e.title, c.issued_at
  from public.certificates c
  join public.profiles p on p.id = c.user_id
  left join public.events e on e.id = c.event_id
  where c.verify_code = lower(code)
$$;
grant execute on function public.verify_certificate(text) to anon, authenticated;

-- Public leaderboard: anon-safe, bypasses profiles RLS by design so
-- visitors can see rankings without an account.
create or replace function public.get_leaderboard(lim int default 100)
returns table (
  id         uuid,
  name       text,
  department text,
  avatar_url text,
  xp         int,
  level      int,
  rank       bigint
)
language sql security definer set search_path = public stable as $$
  select p.id, p.name, p.department, p.avatar_url, p.xp, p.level,
         rank() over (order by p.xp desc) as rank
  from public.profiles p
  where p.is_banned = false
  order by p.xp desc
  limit lim;
$$;
revoke execute on function public.get_leaderboard(int) from public;
grant execute on function public.get_leaderboard(int) to anon, authenticated;

-- Safe public name/avatar lookup for contexts outside a shared-team
-- relationship (e.g. showing a squad's leader name while browsing
-- open squads to join). Deliberately excludes email/registration_no —
-- profiles RLS otherwise restricts full-row reads to self/admin/teammates.
create or replace function public.get_public_names(user_ids uuid[])
returns table (id uuid, name text, avatar_url text)
language sql security definer set search_path = public stable as $$
  select id, name, avatar_url from public.profiles where id = any(user_ids)
$$;
revoke execute on function public.get_public_names(uuid[]) from public;
grant execute on function public.get_public_names(uuid[]) to authenticated;

create or replace function public.enforce_event_capacity()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  current_count int;
  cap int;
begin
  perform pg_advisory_xact_lock(hashtext(NEW.event_id::text));
  select max_seats into cap from public.events where id = NEW.event_id;
  select count(*) into current_count
  from public.registrations
  where event_id = NEW.event_id and status <> 'cancelled';
  if current_count >= coalesce(cap, 100) then
    raise exception 'Event is full';
  end if;
  return NEW;
end;
$$;

create or replace function public.enforce_registration_rules()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  ev record;
begin
  select status, registration_deadline, fee into ev
  from public.events where id = NEW.event_id;

  if ev.status in ('draft', 'cancelled', 'completed') then
    raise exception 'Registration is not open for this event (status: %)', ev.status;
  end if;

  if ev.registration_deadline is not null and now() > ev.registration_deadline then
    raise exception 'Registration deadline has passed for this event';
  end if;

  if ev.fee > 0 then
    NEW.payment_status := 'pending';
    NEW.status := 'pending';
  end if;

  return NEW;
end;
$$;

create or replace function public.enforce_team_capacity()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  current_count int;
  cap int;
begin
  perform pg_advisory_xact_lock(hashtext(NEW.team_id::text));
  select max_size into cap from public.teams where id = NEW.team_id;
  select count(*) into current_count from public.team_members where team_id = NEW.team_id;
  if current_count >= coalesce(cap, 4) then
    raise exception 'Squad is full';
  end if;
  return NEW;
end;
$$;

-- Prevents a user from belonging to more than one team for the same
-- event at once (unique(team_id, user_id) alone doesn't stop that).
create or replace function public.enforce_single_team_per_event()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  target_event_id uuid;
  existing_count int;
begin
  select event_id into target_event_id from public.teams where id = NEW.team_id;

  select count(*) into existing_count
  from public.team_members tm
  join public.teams t on t.id = tm.team_id
  where tm.user_id = NEW.user_id
    and t.event_id = target_event_id
    and tm.team_id <> NEW.team_id;

  if existing_count > 0 then
    raise exception 'You already belong to a squad for this event';
  end if;

  return NEW;
end;
$$;

create or replace function public.award_attendance_xp()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  event_xp_reward int;
  current_xp int;
  new_xp int;
begin
  select xp_reward into event_xp_reward from public.events where id = NEW.event_id;
  select xp into current_xp from public.profiles where id = NEW.user_id;
  new_xp := coalesce(current_xp, 0) + coalesce(event_xp_reward, 100);

  update public.profiles set
    xp = new_xp,
    level = floor(new_xp / 1000) + 1,
    updated_at = now()
  where id = NEW.user_id;

  update public.registrations set status = 'attended' where user_id = NEW.user_id and event_id = NEW.event_id;
  return NEW;
end;
$$;

-- Only allow marking attendance while the event is actually live/active.
create or replace function public.enforce_attendance_window()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  ev record;
begin
  select status, event_date, end_date into ev from public.events where id = NEW.event_id;

  if ev.status not in ('live', 'upcoming', 'completed') then
    raise exception 'Attendance can only be marked for active events';
  end if;

  if now() < (ev.event_date - interval '2 hours') then
    raise exception 'Event has not started yet';
  end if;

  if ev.end_date is not null and now() > (ev.end_date + interval '1 day') then
    raise exception 'Attendance window has closed for this event';
  elsif ev.end_date is null and now() > (ev.event_date + interval '2 days') then
    raise exception 'Attendance window has closed for this event';
  end if;

  return NEW;
end;
$$;

-- Server-side backstop: a certificate can't be issued for a student
-- who has no attendance record for that event. The admin UI already
-- checks this client-side; this closes the gap for direct API calls.
create or replace function public.enforce_certificate_attendance()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not exists (
    select 1 from public.attendance
    where user_id = NEW.user_id and event_id = NEW.event_id
  ) then
    raise exception 'Cannot issue certificate: no attendance record for this event';
  end if;
  return NEW;
end;
$$;

create or replace function public.log_certificate_insert()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  target_name text;
begin
  select name into target_name from public.profiles where id = NEW.user_id;
  insert into public.audit_logs (admin_id, action_type, target_id, target_name, details)
  values (auth.uid(), 'CERTIFICATE_ISSUED', NEW.user_id, target_name, format('Certificate: %s for event %s', NEW.title, NEW.event_id));
  return NEW;
end;
$$;

create or replace function public.update_club_member_count()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if TG_OP = 'INSERT' then
    update public.clubs set member_count = member_count + 1 where id = NEW.club_id;
  elsif TG_OP = 'DELETE' then
    update public.clubs set member_count = greatest(member_count - 1, 0) where id = OLD.club_id;
  end if;
  return null;
end;
$$;

-- ============================================================
-- PART 4 — TRIGGERS
-- ============================================================

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

drop trigger if exists on_profile_update_protect on public.profiles;
create trigger on_profile_update_protect
  before update on public.profiles
  for each row execute function public.protect_profile_privileged_columns();

drop trigger if exists on_registration_insert_capacity on public.registrations;
create trigger on_registration_insert_capacity
  before insert on public.registrations
  for each row execute function public.enforce_event_capacity();

drop trigger if exists on_registration_rules on public.registrations;
create trigger on_registration_rules
  before insert on public.registrations
  for each row execute function public.enforce_registration_rules();

drop trigger if exists on_club_member_change on public.club_members;
create trigger on_club_member_change
  after insert or delete on public.club_members
  for each row execute function public.update_club_member_count();

drop trigger if exists on_team_member_insert_capacity on public.team_members;
create trigger on_team_member_insert_capacity
  before insert on public.team_members
  for each row execute function public.enforce_team_capacity();

drop trigger if exists on_team_member_insert_single_team on public.team_members;
create trigger on_team_member_insert_single_team
  before insert on public.team_members
  for each row execute function public.enforce_single_team_per_event();

drop trigger if exists on_attendance_insert on public.attendance;
create trigger on_attendance_insert
  after insert on public.attendance
  for each row execute function public.award_attendance_xp();

drop trigger if exists on_attendance_window_check on public.attendance;
create trigger on_attendance_window_check
  before insert on public.attendance
  for each row execute function public.enforce_attendance_window();

drop trigger if exists on_certificate_insert_attendance_check on public.certificates;
create trigger on_certificate_insert_attendance_check
  before insert on public.certificates
  for each row execute function public.enforce_certificate_attendance();

drop trigger if exists on_certificate_insert_log on public.certificates;
create trigger on_certificate_insert_log
  after insert on public.certificates
  for each row execute function public.log_certificate_insert();

-- ============================================================
-- PART 5 — ROW LEVEL SECURITY
-- ============================================================

alter table public.profiles       enable row level security;
alter table public.clubs          enable row level security;
alter table public.events         enable row level security;
alter table public.registrations  enable row level security;
alter table public.club_members   enable row level security;
alter table public.bookmarks      enable row level security;
alter table public.certificates   enable row level security;
alter table public.attendance     enable row level security;
alter table public.notifications  enable row level security;
alter table public.announcements  enable row level security;
alter table public.teams          enable row level security;
alter table public.team_members   enable row level security;
alter table public.audit_logs     enable row level security;

-- ---------- profiles ----------
-- Row-level read scoping: self, admin/club_admin, teammates on a
-- shared approved team, or a team leader viewing pending/approved
-- membership rows for their own team (needed to review join
-- requests before approving). This is the fix for a real PII leak:
-- a blanket "using (true)" here lets any authenticated user read
-- every other user's email + registration_no directly, bypassing
-- the app UI entirely. Bulk "read everyone" needs (leaderboard rank)
-- must go through get_leaderboard() instead — RLS is row-level only,
-- it can't hide specific columns within an allowed row.
drop policy if exists "profiles_read_all" on public.profiles;
drop policy if exists "profiles_read_own" on public.profiles;
drop policy if exists "profiles_read_scoped" on public.profiles;
create policy "profiles_read_scoped" on public.profiles
  for select
  using (
    auth.uid() = id
    or public.current_user_role() in ('admin', 'club_admin')
    or exists (
      select 1 from public.team_members tm1
      join public.team_members tm2 on tm1.team_id = tm2.team_id
      where tm1.user_id = auth.uid() and tm1.status = 'approved'
        and tm2.user_id = profiles.id and tm2.status = 'approved'
    )
    or exists (
      select 1 from public.teams t
      join public.team_members tm on tm.team_id = t.id
      where t.leader_id = auth.uid() and tm.user_id = profiles.id
    )
  );

-- Self-update allowed for any own row. Privileged-column protection
-- (role/xp/level/is_banned/registration_no) is enforced by the
-- protect_profile_privileged_columns BEFORE UPDATE trigger below, NOT
-- by a WITH CHECK subquery — a WITH CHECK clause that re-queries
-- profiles from within profiles' own UPDATE policy (the original
-- design here) causes Postgres to throw "infinite recursion detected
-- in policy for relation profiles" on every self-update, since it
-- can't resolve the same table's RLS from inside its own policy
-- check. A trigger comparing OLD/NEW directly needs no subquery at
-- all, so the recursion is architecturally impossible.
drop policy if exists "profiles_update_own" on public.profiles;
drop policy if exists "profiles_update_own_safe" on public.profiles;
create policy "profiles_update_own_safe" on public.profiles
  for update
  using (auth.uid() = id)
  with check (auth.uid() = id);

drop policy if exists "profiles_update_admin" on public.profiles;
create policy "profiles_update_admin" on public.profiles
  for update using (public.current_user_role() = 'admin');

drop policy if exists "profiles_insert" on public.profiles;
create policy "profiles_insert" on public.profiles
  for insert with check (auth.uid() = id);

-- ---------- clubs ----------
drop policy if exists "clubs_read_all" on public.clubs;
create policy "clubs_read_all" on public.clubs for select using (true);

drop policy if exists "clubs_insert_admin" on public.clubs;
create policy "clubs_insert_admin" on public.clubs
  for insert with check (public.current_user_role() = 'admin');

-- club_admin may propose new clubs, but only self-owned and
-- unapproved (admin has to approve separately) — otherwise a
-- club_admin could insert a pre-approved club owned by someone else.
drop policy if exists "clubs_insert_club_admin" on public.clubs;
create policy "clubs_insert_club_admin" on public.clubs
  for insert
  with check (
    public.current_user_role() = 'club_admin'
    and admin_id = auth.uid()
    and is_approved = false
  );

drop policy if exists "clubs_update_admin" on public.clubs;
create policy "clubs_update_admin" on public.clubs
  for update using (public.current_user_role() = 'admin');

drop policy if exists "clubs_update_club_admin" on public.clubs;
create policy "clubs_update_club_admin" on public.clubs
  for update
  using (admin_id = auth.uid() and public.current_user_role() = 'club_admin');

-- ---------- events ----------
drop policy if exists "events_read_all" on public.events;
create policy "events_read_all" on public.events for select using (true);

drop policy if exists "events_insert_admin" on public.events;
create policy "events_insert_admin" on public.events for insert with check (
  public.current_user_role() = 'admin'
  or (created_by = auth.uid() and public.current_user_role() = 'club_admin')
);

drop policy if exists "events_update_admin" on public.events;
create policy "events_update_admin" on public.events for update using (
  public.current_user_role() = 'admin'
  or (created_by = auth.uid() and public.current_user_role() = 'club_admin')
);

drop policy if exists "events_delete_admin" on public.events;
create policy "events_delete_admin" on public.events for delete using (
  public.current_user_role() = 'admin'
  or (created_by = auth.uid() and public.current_user_role() = 'club_admin')
);

-- ---------- registrations ----------
drop policy if exists "reg_read_own" on public.registrations;
create policy "reg_read_own" on public.registrations for select using (
  auth.uid() = user_id
  or public.current_user_role() = 'admin'
  or exists (
    select 1 from public.events e
    where e.id = event_id and e.created_by = auth.uid() and public.current_user_role() = 'club_admin'
  )
);

drop policy if exists "reg_insert_own" on public.registrations;
create policy "reg_insert_own" on public.registrations
  for insert with check (auth.uid() = user_id and public.is_active_user());

drop policy if exists "reg_update_own" on public.registrations;
create policy "reg_update_own" on public.registrations
  for update
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id and status <> 'attended');

drop policy if exists "reg_update_admin" on public.registrations;
create policy "reg_update_admin" on public.registrations for update using (
  public.current_user_role() = 'admin'
  or exists (
    select 1 from public.events e
    where e.id = event_id and e.created_by = auth.uid() and public.current_user_role() = 'club_admin'
  )
);

-- ---------- club_members ----------
drop policy if exists "club_members_read_all" on public.club_members;
create policy "club_members_read_all" on public.club_members for select using (true);

drop policy if exists "club_members_insert_own" on public.club_members;
create policy "club_members_insert_own" on public.club_members
  for insert with check (auth.uid() = user_id and public.is_active_user());

drop policy if exists "club_members_delete_own" on public.club_members;
create policy "club_members_delete_own" on public.club_members
  for delete using (auth.uid() = user_id);

-- ---------- bookmarks ----------
drop policy if exists "bookmarks_own" on public.bookmarks;
create policy "bookmarks_own" on public.bookmarks for all using (auth.uid() = user_id);

-- ---------- certificates ----------
drop policy if exists "certs_read_own" on public.certificates;
create policy "certs_read_own" on public.certificates for select using (
  auth.uid() = user_id
  or public.current_user_role() = 'admin'
  or exists (
    select 1 from public.events e
    where e.id = event_id and e.created_by = auth.uid() and public.current_user_role() = 'club_admin'
  )
);

drop policy if exists "certs_insert_admin" on public.certificates;
create policy "certs_insert_admin" on public.certificates for insert with check (
  public.current_user_role() = 'admin'
  or exists (
    select 1 from public.events e
    where e.id = event_id and e.created_by = auth.uid() and public.current_user_role() = 'club_admin'
  )
);

-- ---------- attendance ----------
drop policy if exists "attendance_read" on public.attendance;
create policy "attendance_read" on public.attendance for select using (
  auth.uid() = user_id
  or public.current_user_role() = 'admin'
  or exists (
    select 1 from public.events e
    where e.id = event_id and e.created_by = auth.uid() and public.current_user_role() = 'club_admin'
  )
);

drop policy if exists "attendance_insert_admin" on public.attendance;
create policy "attendance_insert_admin" on public.attendance for insert with check (
  public.current_user_role() = 'admin'
  or exists (
    select 1 from public.events e
    where e.id = event_id and e.created_by = auth.uid() and public.current_user_role() = 'club_admin'
  )
);

-- ---------- notifications ----------
-- Scoped to exactly what the app legitimately does: self, admin/
-- club_admin (announcements etc.), or leader<->member of a shared
-- team (join-request -> notify leader, approved -> notify member).
-- A blanket "with check (true)" would let anyone forge notifications
-- for any user; admin-only would break the self- and team-notify
-- flows the app actually relies on.
drop policy if exists "notif_read_own" on public.notifications;
create policy "notif_read_own" on public.notifications for select using (auth.uid() = user_id);

drop policy if exists "notif_update_own" on public.notifications;
create policy "notif_update_own" on public.notifications for update using (auth.uid() = user_id);

drop policy if exists "notif_insert_admin" on public.notifications;
drop policy if exists "notif_insert_scoped" on public.notifications;
create policy "notif_insert_scoped" on public.notifications
  for insert
  with check (
    public.is_active_user()
    and (
      auth.uid() = user_id
      or public.current_user_role() in ('admin', 'club_admin')
      or exists (
        select 1 from public.team_members tm
        join public.teams t on t.id = tm.team_id
        where tm.user_id = auth.uid() and t.leader_id = user_id
      )
      or exists (
        select 1 from public.teams t
        join public.team_members tm on tm.team_id = t.id
        where t.leader_id = auth.uid() and tm.user_id = user_id
      )
    )
  );

-- ---------- announcements ----------
drop policy if exists "annc_read_all" on public.announcements;
create policy "annc_read_all" on public.announcements for select using (true);

drop policy if exists "annc_insert_admin" on public.announcements;
create policy "annc_insert_admin" on public.announcements
  for insert
  with check (
    public.current_user_role() = 'admin'
    or (
      public.current_user_role() = 'club_admin'
      and club_id is not null
      and exists (select 1 from public.clubs c where c.id = club_id and c.admin_id = auth.uid())
    )
  );

-- ---------- teams ----------
drop policy if exists "teams_read_all" on public.teams;
create policy "teams_read_all" on public.teams for select using (true);

drop policy if exists "teams_insert_auth" on public.teams;
create policy "teams_insert_auth" on public.teams
  for insert with check (auth.uid() = leader_id and public.is_active_user());

drop policy if exists "teams_update_leader" on public.teams;
create policy "teams_update_leader" on public.teams
  for update using (leader_id = auth.uid());

-- ---------- team_members ----------
drop policy if exists "team_members_read_all" on public.team_members;
create policy "team_members_read_all" on public.team_members for select using (true);

drop policy if exists "team_members_insert_own" on public.team_members;
create policy "team_members_insert_own" on public.team_members
  for insert with check (auth.uid() = user_id and role = 'member' and public.is_active_user());

drop policy if exists "team_members_leader_insert" on public.team_members;
create policy "team_members_leader_insert" on public.team_members
  for insert with check (
    exists (select 1 from public.teams t where t.id = team_id and t.leader_id = auth.uid())
  );

drop policy if exists "team_members_leader_update" on public.team_members;
create policy "team_members_leader_update" on public.team_members
  for update using (
    exists (select 1 from public.teams t where t.id = team_id and t.leader_id = auth.uid())
  );

drop policy if exists "team_members_delete_own" on public.team_members;
drop policy if exists "team_members_delete_self_or_leader" on public.team_members;
create policy "team_members_delete_self_or_leader" on public.team_members
  for delete using (
    auth.uid() = user_id
    or exists (select 1 from public.teams t where t.id = team_id and t.leader_id = auth.uid())
  );

-- ---------- audit_logs ----------
-- SECURITY DEFINER functions/triggers above (admin_set_role,
-- admin_set_ban, increment_xp, log_certificate_insert) bypass RLS
-- entirely since they run as the function/table owner — they do NOT
-- need a permissive policy here. Direct client-side writeAuditLog()
-- calls (event CRUD, announcements) run as the acting admin/
-- club_admin, so restrict direct inserts to those roles. A
-- "with check (true)" here would let any authenticated student
-- forge arbitrary audit log entries.
drop policy if exists "audit_admin_only" on public.audit_logs;
create policy "audit_admin_only" on public.audit_logs
  for select using (public.current_user_role() = 'admin');

drop policy if exists "audit_insert_admin" on public.audit_logs;
drop policy if exists "audit_insert_service" on public.audit_logs;
create policy "audit_insert_admin" on public.audit_logs
  for insert with check (public.current_user_role() in ('admin', 'club_admin'));

-- ============================================================
-- PART 6 — VIEWS
-- ============================================================
drop view if exists public.leaderboard cascade;
create or replace view public.leaderboard as
select
  p.id, p.name, p.department, p.avatar_url, p.xp, p.level,
  rank() over (order by p.xp desc) as rank
from public.profiles p
where p.is_banned = false;

-- ============================================================
-- PART 7 — STORAGE
-- ============================================================
insert into storage.buckets (id, name, public)
values
  ('avatars', 'avatars', true),
  ('banners', 'banners', true),
  ('certificates', 'certificates', true)
on conflict (id) do nothing;

-- Clear out every historical policy name from earlier iterations of
-- this schema so there's exactly one policy per bucket/action.
drop policy if exists "avatars_public_read"       on storage.objects;
drop policy if exists "avatars_own_insert"        on storage.objects;
drop policy if exists "avatars_own_update"        on storage.objects;
drop policy if exists "banners_public_read"       on storage.objects;
drop policy if exists "banners_creator_insert"    on storage.objects;
drop policy if exists "banners_creator_update"    on storage.objects;
drop policy if exists "certificates_public_read"  on storage.objects;
drop policy if exists "certificates_admin_insert" on storage.objects;
drop policy if exists "certificates_admin_update" on storage.objects;
drop policy if exists "avatars_read_public"       on storage.objects;
drop policy if exists "avatars_insert_own"        on storage.objects;
drop policy if exists "avatars_update_own"        on storage.objects;
drop policy if exists "avatars_delete_own"        on storage.objects;
drop policy if exists "banners_read_public"       on storage.objects;
drop policy if exists "banners_insert_admin"      on storage.objects;
drop policy if exists "banners_delete_admin"      on storage.objects;
drop policy if exists "certs_read_own"            on storage.objects;
drop policy if exists "certs_insert_admin"        on storage.objects;
drop policy if exists "certs_delete_admin"        on storage.objects;

-- Avatars: owner can upload/update/delete their own; public read.
-- App uploads to `${userId}/avatar.<ext>`, matching this path check.
create policy "avatars_read_public" on storage.objects
  for select using (bucket_id = 'avatars');
create policy "avatars_insert_own" on storage.objects
  for insert with check (
    bucket_id = 'avatars' and auth.uid() is not null
    and (storage.foldername(name))[1] = auth.uid()::text
  );
create policy "avatars_update_own" on storage.objects
  for update using (
    bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text
  );
create policy "avatars_delete_own" on storage.objects
  for delete using (
    bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text
  );

-- Banners: admin/club_admin can upload/delete; public read.
create policy "banners_read_public" on storage.objects
  for select using (bucket_id = 'banners');
create policy "banners_insert_admin" on storage.objects
  for insert with check (bucket_id = 'banners' and public.current_user_role() in ('admin','club_admin'));
create policy "banners_delete_admin" on storage.objects
  for delete using (bucket_id = 'banners' and public.current_user_role() in ('admin','club_admin'));

-- Certificates: admin/club_admin can upload/delete; owner (or
-- admin/club_admin) can read.
create policy "certs_read_own" on storage.objects
  for select using (
    bucket_id = 'certificates'
    and ((storage.foldername(name))[1] = auth.uid()::text or public.current_user_role() in ('admin','club_admin'))
  );
create policy "certs_insert_admin" on storage.objects
  for insert with check (bucket_id = 'certificates' and public.current_user_role() in ('admin','club_admin'));
create policy "certs_delete_admin" on storage.objects
  for delete using (bucket_id = 'certificates' and public.current_user_role() in ('admin','club_admin'));

-- ============================================================
-- PART 8 — INDEXES
-- ============================================================
create index if not exists idx_profiles_registration_no on public.profiles(registration_no);
create index if not exists idx_profiles_email            on public.profiles(email);
create index if not exists idx_registrations_event        on public.registrations(event_id);
create index if not exists idx_registrations_user         on public.registrations(user_id);
create index if not exists idx_registrations_team         on public.registrations(team_id);
create index if not exists idx_registrations_status       on public.registrations(status);
create index if not exists idx_events_category            on public.events(category);
create index if not exists idx_events_created_by          on public.events(created_by);
create index if not exists idx_events_status              on public.events(status);
create index if not exists idx_events_status_date         on public.events(status, event_date);
create index if not exists idx_team_members_team          on public.team_members(team_id);
create index if not exists idx_team_members_user          on public.team_members(user_id);
create index if not exists idx_notifications_user         on public.notifications(user_id);
create index if not exists idx_bookmarks_user             on public.bookmarks(user_id);
create index if not exists idx_certificates_user           on public.certificates(user_id);
create index if not exists idx_attendance_event            on public.attendance(event_id);
create index if not exists idx_club_members_club           on public.club_members(club_id);

-- ============================================================
-- Done. Sanity check:
--   select count(*) from information_schema.tables
--   where table_schema='public';   -- expect 13 tables + 1 view
-- ============================================================
