-- DRAFT. NOT APPLIED. Needs Matt's yes before it runs.
-- Written 2026-12-07 against project wqkisslixduowewuaiae.
--
-- What it does, in plain words:
--   Two new tables so people can report something nasty and block another user.
--   Apple expects both in any app where users post to each other (guideline 1.2).
--   OnTrack has group chat, session comments and a friends feed, and has neither.
--
-- These tables do nothing on their own. They go in together with the app screens
-- (a Report and a Block option on chat messages, comments and profiles), which ship
-- in the next app version. Apply this only when that work starts.
--
-- New tables: reports, blocked_users (need approval, floor 6).
-- The content_type list below is a first cut; it is settled when the screens are built.

create table public.reports (
  id               uuid primary key default gen_random_uuid(),
  reporter_id      uuid not null references public.profiles(id) on delete cascade,
  reported_user_id uuid references public.profiles(id) on delete set null,
  content_type     text not null
                   check (content_type in ('user', 'group_message', 'comment', 'group', 'session')),
  content_id       uuid,
  reason           text not null,
  details          text,
  status           text not null default 'open'
                   check (status in ('open', 'actioned', 'dismissed')),
  created_at       timestamptz not null default now()
);

alter table public.reports enable row level security;

-- A user can file a report as themselves and see only their own reports.
-- Matt reads all reports from the Supabase dashboard.
create policy reports_insert on public.reports
  for insert to authenticated
  with check (auth.uid() = reporter_id);

create policy reports_select_own on public.reports
  for select to authenticated
  using (auth.uid() = reporter_id);

create table public.blocked_users (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);

alter table public.blocked_users enable row level security;

-- A user manages only their own block list. Nobody can see who blocked them.
create policy blocked_users_select on public.blocked_users
  for select to authenticated
  using (auth.uid() = blocker_id);

create policy blocked_users_insert on public.blocked_users
  for insert to authenticated
  with check (auth.uid() = blocker_id);

create policy blocked_users_delete on public.blocked_users
  for delete to authenticated
  using (auth.uid() = blocker_id);

-- Check after applying:
-- select tablename, policyname, cmd, roles, qual, with_check from pg_policies
--  where tablename in ('reports', 'blocked_users') order by 1, 3;
