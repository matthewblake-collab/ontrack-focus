-- DRAFT. NOT APPLIED. Needs Matt's yes before it runs.
-- Written 2026-12-07 against project wqkisslixduowewuaiae.
--
-- What it does, in plain words:
--   A counter of how many AI insights each person asks for per day, so the
--   ai-insight function can stop at a daily limit. Today any signed-in user can
--   call it without limit and send it any text, on Matt's Anthropic bill.
--
-- This table does nothing on its own. It goes in together with a new version of
-- the ai-insight function (a deploy, which also needs Matt's yes) that:
--   - counts each call here and refuses past the daily limit,
--   - caps the length of what the app can send,
--   - sets the instructions on the server instead of trusting the app's text,
--   - moves off the old model name.
--
-- New table: ai_usage (needs approval, floor 6).
-- The app cannot read or write it: row security is on with no policies.
-- Only the function, using the service key, touches it.

create table public.ai_usage (
  user_id uuid not null references public.profiles(id) on delete cascade,
  day     date not null default ((now() at time zone 'utc')::date),
  calls   integer not null default 0,
  primary key (user_id, day)
);

alter table public.ai_usage enable row level security;
revoke all on public.ai_usage from anon, authenticated;

-- Check after applying:
-- select relrowsecurity from pg_class where oid = 'public.ai_usage'::regclass;   -- true
-- select count(*) from pg_policies where tablename = 'ai_usage';                 -- 0
