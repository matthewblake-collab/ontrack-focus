-- DRAFT. NOT APPLIED. Needs Matt's yes before it runs.
-- Written 2026-12-07 against project wqkisslixduowewuaiae.
--
-- What it does, in plain words:
--   A recycle bin for deleted groups. Just before a group is deleted, the database
--   saves a full copy of it (members, sessions, RSVPs, attendance, comments, chat,
--   habits and their logs, supplement rules, invites) into one hidden table.
--   The delete then goes ahead exactly as it does today. Copies older than 30 days
--   are cleared out the next time any group is deleted.
--
-- Why this and not a "deleted" flag on the group:
--   A flag would mean rewriting the group policy and checking nine others, on a
--   live database with no backups. This adds one table and one trigger and changes
--   no existing policy, so the live 1.6.0 and 1.6.1 apps behave exactly as now.
--   It would have saved 98 Savages.
--
-- New table: deleted_groups (needs approval, floor 6).
-- The app cannot read or write it: row security is on with no policies.
-- Getting a group back is a restore from the saved copy, run by hand on request.
--
-- If the copy fails, the delete is refused with an error rather than going ahead
-- with nothing saved.

create table public.deleted_groups (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null,
  group_name  text not null,
  deleted_by  uuid,
  deleted_at  timestamptz not null default now(),
  snapshot    jsonb not null
);

alter table public.deleted_groups enable row level security;
revoke all on public.deleted_groups from anon, authenticated;

create or replace function public.archive_group_before_delete()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  snap jsonb;
begin
  snap := jsonb_build_object(
    'group', to_jsonb(old),
    'group_members', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from group_members t where t.group_id = old.id),
    'group_invites', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from group_invites t where t.group_id = old.id),
    'group_messages', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from group_messages t where t.group_id = old.id),
    'message_reads', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from message_reads t
                       where t.message_id in (select id from group_messages where group_id = old.id)),
    'group_supplement_rules', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from group_supplement_rules t where t.group_id = old.id),
    'supplement_group_sharing', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from supplement_group_sharing t where t.group_id = old.id),
    'habits', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from habits t where t.group_id = old.id),
    'habit_logs', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from habit_logs t
                       where t.habit_id in (select id from habits where group_id = old.id)),
    'habit_members', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from habit_members t
                       where t.habit_id in (select id from habits where group_id = old.id)),
    'sessions', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from sessions t where t.group_id = old.id),
    'attendance', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from attendance t
                       where t.session_id in (select id from sessions where group_id = old.id)),
    'availability_windows', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from availability_windows t
                       where t.session_id in (select id from sessions where group_id = old.id)),
    'comments', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from comments t
                       where t.session_id in (select id from sessions where group_id = old.id)),
    'rsvps', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                        from rsvps t
                       where t.session_id in (select id from sessions where group_id = old.id)),
    -- Challenges are not deleted with a group (their group link is just cleared),
    -- so only their ids are noted, to re-link on a restore.
    'challenge_ids', (select coalesce(jsonb_agg(c.id), '[]'::jsonb)
                        from challenges c where c.group_id = old.id)
  );

  insert into deleted_groups (group_id, group_name, deleted_by, snapshot)
  values (old.id, old.name, auth.uid(), snap);

  -- House-keeping: drop copies older than 30 days.
  delete from deleted_groups where deleted_at < now() - interval '30 days';

  return old;  -- the delete carries on as normal
end;
$function$;

revoke execute on function public.archive_group_before_delete() from public, anon, authenticated;

create trigger groups_archive_before_delete
before delete on public.groups
for each row execute function public.archive_group_before_delete();

-- Test plan (before the real apply):
--   Run all of the above plus a throwaway group, one member and a delete inside a
--   single transaction, read the saved copy, then ROLLBACK so nothing is kept.
-- Check after applying:
--   select tgname from pg_trigger where tgrelid = 'public.groups'::regclass and not tgisinternal;
--   select relrowsecurity from pg_class where oid = 'public.deleted_groups'::regclass;   -- true
--   select count(*) from pg_policies where tablename = 'deleted_groups';                 -- 0
