-- ============================================================
-- ANITS VELTRIX — Complete Hardening Migration v2
-- Run AFTER fixes-remediation.sql
-- Idempotent: safe to run multiple times in Supabase SQL Editor
-- ============================================================

-- ============================================================
-- 1. PERFORMANCE: Missing indexes
-- ============================================================
create index if not exists idx_profiles_registration_no on public.profiles(registration_no);
create index if not exists idx_profiles_email            on public.profiles(email);
create index if not exists idx_events_status_date        on public.events(status, event_date);
create index if not exists idx_registrations_status      on public.registrations(status);

-- ============================================================
-- 2. EVENTS: Add fee column for paid event support
-- ============================================================
alter table public.events
  add column if not exists fee int not null default 0;

-- ============================================================
-- 3. LEADERBOARD: Public-safe function (SECURITY DEFINER bypasses RLS)
--    Allows anonymous visitors to read leaderboard without auth.
-- ============================================================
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
language sql
security definer
set search_path = public
stable
as $$
  select
    p.id,
    p.name,
    p.department,
    p.avatar_url,
    p.xp,
    p.level,
    rank() over (order by p.xp desc) as rank
  from public.profiles p
  where p.is_banned = false
  order by p.xp desc
  limit lim;
$$;

revoke execute on function public.get_leaderboard(int) from public;
grant execute on function public.get_leaderboard(int) to anon, authenticated;

-- ============================================================
-- 4. CLUBS: Allow club_admin to UPDATE their own club
-- ============================================================
drop policy if exists "clubs_update_club_admin" on public.clubs;
create policy "clubs_update_club_admin" on public.clubs
  for update
  using (
    admin_id = auth.uid()
    and exists(select 1 from public.profiles p where p.id = auth.uid() and p.role = 'club_admin')
  );

-- ============================================================
-- 5. CLUBS: Club INSERT — allow club_admin to propose new clubs.
--    A club_admin can only self-assign as the club's own owner and
--    must come in unapproved (admin has to approve separately) —
--    otherwise a club_admin could insert a pre-approved club owned
--    by someone else. Admins may insert freely (they can also
--    approve directly).
-- ============================================================
drop policy if exists "clubs_insert_club_admin" on public.clubs;
create policy "clubs_insert_club_admin" on public.clubs
  for insert
  with check (
    exists(select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin')
    or (
      exists(select 1 from public.profiles p where p.id = auth.uid() and p.role = 'club_admin')
      and admin_id = auth.uid()
      and is_approved = false
    )
  );

-- ============================================================
-- 6. CLUB_MEMBERS: Enforce active user (banned users can't join)
-- ============================================================
drop policy if exists "club_members_insert_own" on public.club_members;
create policy "club_members_insert_own" on public.club_members
  for insert
  with check (auth.uid() = user_id and public.is_active_user());

-- ============================================================
-- 7. ANNOUNCEMENTS: Club admins can post to their own club
-- ============================================================
drop policy if exists "annc_insert_admin" on public.announcements;
create policy "annc_insert_admin" on public.announcements
  for insert
  with check (
    exists(select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin')
    or (
      exists(select 1 from public.profiles p where p.id = auth.uid() and p.role = 'club_admin')
      and club_id is not null
      and exists(select 1 from public.clubs c where c.id = club_id and c.admin_id = auth.uid())
    )
  );

-- ============================================================
-- 8. TEAMS: Add UPDATE policy so leader can rename/modify team
-- ============================================================
drop policy if exists "teams_update_leader" on public.teams;
create policy "teams_update_leader" on public.teams
  for update
  using (leader_id = auth.uid());

-- ============================================================
-- 9. NOTIFICATIONS: Scope insert to legitimate senders only.
--    The app inserts notifications client-side in several places
--    (registration confirmation, team-created, join-request →
--    notify leader, join-approved → notify member). A blanket
--    "with check (true)" lets anyone forge notifications for any
--    user; admin-only breaks all of the self- and team-notify
--    flows above. Scope it to exactly what the app legitimately
--    does: self, admin/club_admin (announcements etc.), or
--    leader<->member of a shared team.
-- ============================================================
drop policy if exists "notif_insert_admin" on public.notifications;
create policy "notif_insert_scoped" on public.notifications
  for insert
  with check (
    public.is_active_user()
    and (
      auth.uid() = user_id
      or exists(select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin','club_admin'))
      or exists ( -- caller is a member of a team led by the notification target
        select 1 from public.team_members tm
        join public.teams t on t.id = tm.team_id
        where tm.user_id = auth.uid() and t.leader_id = user_id
      )
      or exists ( -- caller leads a team the notification target belongs to
        select 1 from public.teams t
        join public.team_members tm on tm.team_id = t.id
        where t.leader_id = auth.uid() and tm.user_id = user_id
      )
    )
  );

-- ============================================================
-- 10. REGISTRATIONS: Block registration for draft/cancelled events
--     Also block if registration_deadline has passed.
-- ============================================================
create or replace function public.enforce_registration_rules()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  ev record;
begin
  select status, registration_deadline, fee, max_seats into ev
  from public.events
  where id = NEW.event_id;

  if ev.status in ('draft', 'cancelled', 'completed') then
    raise exception 'Registration is not open for this event (status: %)', ev.status;
  end if;

  if ev.registration_deadline is not null and now() > ev.registration_deadline then
    raise exception 'Registration deadline has passed for this event';
  end if;

  -- If paid event, set payment_status to 'pending'
  if ev.fee > 0 then
    NEW.payment_status := 'pending';
    NEW.status := 'pending';
  end if;

  return NEW;
end;
$$;

drop trigger if exists on_registration_rules on public.registrations;
create trigger on_registration_rules
  before insert on public.registrations
  for each row execute function public.enforce_registration_rules();

-- ============================================================
-- 11. STORAGE: Row-Level Security policies for storage.objects
--     Superseding the earlier, differently-named policies from
--     fixes.sql / fixes-remediation.sql with the same intent —
--     drop those old names so there's exactly one policy per
--     bucket/action instead of duplicate permissive policies.
-- ============================================================
drop policy if exists "avatars_own_insert"        on storage.objects;
drop policy if exists "avatars_own_update"        on storage.objects;
drop policy if exists "avatars_public_read"       on storage.objects;
drop policy if exists "banners_public_read"       on storage.objects;
drop policy if exists "banners_creator_insert"    on storage.objects;
drop policy if exists "banners_creator_update"    on storage.objects;
drop policy if exists "certificates_admin_insert" on storage.objects;
drop policy if exists "certificates_admin_update" on storage.objects;
drop policy if exists "certificates_public_read"  on storage.objects;

-- Avatars: owner can upload/update their own avatar; public read
drop policy if exists "avatars_insert_own"  on storage.objects;
drop policy if exists "avatars_update_own"  on storage.objects;
drop policy if exists "avatars_read_public" on storage.objects;
drop policy if exists "avatars_delete_own"  on storage.objects;

create policy "avatars_read_public"
  on storage.objects for select
  using (bucket_id = 'avatars');

create policy "avatars_insert_own"
  on storage.objects for insert
  with check (
    bucket_id = 'avatars'
    and auth.uid() is not null
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "avatars_update_own"
  on storage.objects for update
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "avatars_delete_own"
  on storage.objects for delete
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- Banners: admin/club_admin can upload; public read
drop policy if exists "banners_read_public" on storage.objects;
drop policy if exists "banners_insert_admin" on storage.objects;
drop policy if exists "banners_delete_admin" on storage.objects;

create policy "banners_read_public"
  on storage.objects for select
  using (bucket_id = 'banners');

create policy "banners_insert_admin"
  on storage.objects for insert
  with check (
    bucket_id = 'banners'
    and exists(
      select 1 from public.profiles p
      where p.id = auth.uid()
      and p.role in ('admin','club_admin')
    )
  );

create policy "banners_delete_admin"
  on storage.objects for delete
  using (
    bucket_id = 'banners'
    and exists(
      select 1 from public.profiles p
      where p.id = auth.uid()
      and p.role in ('admin','club_admin')
    )
  );

-- Certificates: admin/club_admin can upload; owner can read their own
drop policy if exists "certs_read_own"      on storage.objects;
drop policy if exists "certs_insert_admin"  on storage.objects;
drop policy if exists "certs_delete_admin"  on storage.objects;

create policy "certs_read_own"
  on storage.objects for select
  using (
    bucket_id = 'certificates'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or exists(select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin','club_admin'))
    )
  );

create policy "certs_insert_admin"
  on storage.objects for insert
  with check (
    bucket_id = 'certificates'
    and exists(
      select 1 from public.profiles p
      where p.id = auth.uid()
      and p.role in ('admin','club_admin')
    )
  );

create policy "certs_delete_admin"
  on storage.objects for delete
  using (
    bucket_id = 'certificates'
    and exists(
      select 1 from public.profiles p
      where p.id = auth.uid()
      and p.role in ('admin','club_admin')
    )
  );

-- ============================================================
-- 12. AUDIT LOGS: Trigger-based auto-logging for admin actions
-- ============================================================

-- Override admin_set_role to auto-log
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

-- Override admin_set_ban to auto-log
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

-- Override increment_xp to auto-log
create or replace function public.increment_xp(user_id_param uuid, xp_amount int)
returns void
language plpgsql
security definer
set search_path = public
as $$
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
  set
    xp = new_xp,
    level = floor(new_xp / 1000) + 1,
    updated_at = now()
  where id = user_id_param;

  insert into public.audit_logs (admin_id, action_type, target_id, target_name, details)
  values (auth.uid(), 'XP_AWARDED', user_id_param, target_name, format('Awarded %s XP (total: %s)', xp_amount, new_xp));
end;
$$;
revoke execute on function public.increment_xp(uuid, int) from public;
grant execute on function public.increment_xp(uuid, int) to authenticated;

-- Auto-log certificate issuance via trigger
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

drop trigger if exists on_certificate_insert_log on public.certificates;
create trigger on_certificate_insert_log
  after insert on public.certificates
  for each row execute function public.log_certificate_insert();

-- Audit log inserts: SECURITY DEFINER functions (admin_set_role, admin_set_ban,
-- increment_xp, log_certificate_insert trigger) bypass RLS entirely because
-- they run as the function/table owner — they do NOT need a permissive
-- policy here. The client-side writeAuditLog() calls (event CRUD,
-- announcements) run as the acting admin/club_admin, so restrict direct
-- inserts to those roles. A "with check (true)" here would let any
-- authenticated student forge arbitrary audit log entries.
drop policy if exists "audit_insert_admin" on public.audit_logs;
drop policy if exists "audit_insert_service" on public.audit_logs;
create policy "audit_insert_admin"
  on public.audit_logs for insert
  with check (
    exists(select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin','club_admin'))
  );

-- ============================================================
-- 13. PROFILE: Lock registration_no from self-update
-- ============================================================
drop policy if exists "profiles_update_own_safe" on public.profiles;
create policy "profiles_update_own_safe" on public.profiles
  for update
  using (auth.uid() = id)
  with check (
    auth.uid() = id
    and role       = (select role            from public.profiles where id = auth.uid())
    and xp         = (select xp              from public.profiles where id = auth.uid())
    and level      = (select level           from public.profiles where id = auth.uid())
    and is_banned  = (select is_banned       from public.profiles where id = auth.uid())
    and registration_no = (select registration_no from public.profiles where id = auth.uid())
  );

-- ============================================================
-- 14. ATTENDANCE: Prevent marking attendance for past/future events
--    (only allow when event is 'live' or within 1 day of event_date)
-- ============================================================
create or replace function public.enforce_attendance_window()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  ev record;
begin
  select status, event_date, end_date into ev from public.events where id = NEW.event_id;

  -- Allow attendance if event is 'live', or within the event window (event_date to end_date or +1 day)
  if ev.status not in ('live', 'upcoming', 'completed') then
    raise exception 'Attendance can only be marked for active events';
  end if;

  -- Soft window check: within 1 day after event_date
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

drop trigger if exists on_attendance_window_check on public.attendance;
create trigger on_attendance_window_check
  before insert on public.attendance
  for each row execute function public.enforce_attendance_window();

-- ============================================================
-- 15. Refresh leaderboard view to match updated profiles RLS
--     (keep view in place; RPC is now preferred for public access)
-- ============================================================
drop view if exists public.leaderboard cascade;
create or replace view public.leaderboard as
select
  p.id,
  p.name,
  p.department,
  p.avatar_url,
  p.xp,
  p.level,
  rank() over (order by p.xp desc) as rank
from public.profiles p
where p.is_banned = false;

-- ============================================================
-- 16. PII LEAK FIX: "profiles_read_all" (schema.sql) is
--     `using (true)` — ANY authenticated user can currently
--     read EVERY other user's email + registration_no directly
--     via supabase.from("profiles").select("email,registration_no"),
--     bypassing the app UI entirely. RLS is row-level, not
--     column-level, so the only real fix is to restrict which
--     ROWS are visible to non-self/non-admin callers.
--
--     Scope kept intentionally narrow so nothing in the app UI
--     breaks: self, admin/club_admin (existing legitimate
--     dashboards), teammates on an approved shared team, and a
--     team leader viewing pending join-requesters for their own
--     team (needed for AdminCertificateIssuer-style identity
--     review before approving). Bulk "everyone's profile" reads
--     (leaderboard rank calc) must go through the get_leaderboard
--     RPC instead — see app-side fix in the same change set.
--
--     Uses public.current_user_role() (SECURITY DEFINER) rather
--     than a raw subquery on profiles, to avoid the infinite-
--     recursion issue that extensions.sql already had to work
--     around once for this exact table.
-- ============================================================
drop policy if exists "profiles_read_all" on public.profiles;
create policy "profiles_read_scoped" on public.profiles
  for select
  using (
    auth.uid() = id
    or public.current_user_role() in ('admin', 'club_admin')
    or exists ( -- shares an approved team with the target row
      select 1 from public.team_members tm1
      join public.team_members tm2 on tm1.team_id = tm2.team_id
      where tm1.user_id = auth.uid() and tm1.status = 'approved'
        and tm2.user_id = profiles.id and tm2.status = 'approved'
    )
    or exists ( -- caller leads a team the target row has any membership row in (incl. pending requests)
      select 1 from public.teams t
      join public.team_members tm on tm.team_id = t.id
      where t.leader_id = auth.uid() and tm.user_id = profiles.id
    )
  );

-- Safe public lookup for names/avatars needed outside a shared-team
-- context (e.g. showing a team's leader name while browsing open
-- squads to join). Deliberately excludes email/registration_no.
create or replace function public.get_public_names(user_ids uuid[])
returns table (id uuid, name text, avatar_url text)
language sql
security definer
set search_path = public
stable
as $$
  select id, name, avatar_url from public.profiles where id = any(user_ids)
$$;
revoke execute on function public.get_public_names(uuid[]) from public;
grant execute on function public.get_public_names(uuid[]) to authenticated;

-- ============================================================
-- 17. TEAMS: Prevent a user from belonging to more than one
--     team for the same event at a time (was previously
--     unenforced — only unique(team_id, user_id) existed, which
--     doesn't stop joining/creating a second team for the same
--     event while already on one).
-- ============================================================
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

drop trigger if exists on_team_member_insert_single_team on public.team_members;
create trigger on_team_member_insert_single_team
  before insert on public.team_members
  for each row execute function public.enforce_single_team_per_event();
