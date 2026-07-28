-- ============================================================
-- HOTFIX: profiles RLS infinite recursion breaking every signup/login.
-- Run this once in the Supabase SQL Editor. Idempotent.
-- ============================================================

-- Replace the recursive WITH CHECK (5 subqueries re-querying profiles
-- from within profiles' own UPDATE policy) with a plain self-check.
-- Privileged-column protection moves to a trigger instead (below),
-- which compares OLD/NEW directly and needs no subquery at all.
drop policy if exists "profiles_update_own" on public.profiles;
drop policy if exists "profiles_update_own_safe" on public.profiles;
create policy "profiles_update_own_safe" on public.profiles
  for update
  using (auth.uid() = id)
  with check (auth.uid() = id);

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

drop trigger if exists on_profile_update_protect on public.profiles;
create trigger on_profile_update_protect
  before update on public.profiles
  for each row execute function public.protect_profile_privileged_columns();
