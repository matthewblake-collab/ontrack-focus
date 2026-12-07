-- DRAFT. NOT APPLIED. Needs Matt's yes before it runs.
-- Written 2026-12-07 against project wqkisslixduowewuaiae.
--
-- What it does, in plain words:
--   1. Database functions that only signed-in users need can no longer be called
--      by someone who is not signed in.
--   2. Functions that only the database itself runs (triggers) can no longer be
--      called by anyone from outside.
--   3. create_welcome_friendship can only be called for your own account. Today any
--      caller can pass any user id and make Matt send that person a friend request.
--
-- No tables, columns or policies change. Works with the live 1.6.0 and 1.6.1 apps:
-- every function the app calls keeps its signed-in access.
--
-- Left alone on purpose:
--   get_my_group_ids, user_is_invited_to_challenge  (used inside policies; they
--     return nothing without a signed-in user, so there is nothing to close)
--   increment_blog_view  (the public website calls it without a sign-in)
--   update_updated_at_column  (already locked)

-- 1. Signed-in users only
revoke execute on function public.accept_group_invite(uuid)        from public, anon;
revoke execute on function public.create_welcome_friendship(uuid)  from public, anon;
revoke execute on function public.delete_user()                    from public, anon;
revoke execute on function public.get_group_by_invite_code(text)   from public, anon;
revoke execute on function public.get_user_by_friend_code(text)    from public, anon;
revoke execute on function public.search_connected_users(text)     from public, anon;

-- 2. Trigger-only functions: nobody calls these directly
revoke execute on function public.handle_new_user()                 from public, anon, authenticated;
revoke execute on function public.set_foundation_member_on_signup() from public, anon, authenticated;
revoke execute on function public.notify_push_dispatcher()          from public, anon, authenticated;
revoke execute on function public.set_updated_at()                  from public, anon, authenticated;

-- 3. Welcome friend request: only for the caller's own account
create or replace function public.create_welcome_friendship(new_user_id uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  matt_id uuid := 'd4513d7c-0acc-4917-83b3-cb350a09a5f7';
begin
  -- New: the caller must be the new user.
  if auth.uid() is null or auth.uid() <> new_user_id then
    raise exception 'not allowed';
  end if;

  -- Skip if this IS Matt
  if new_user_id = matt_id then
    return;
  end if;

  -- Insert the welcome friendship (Matt -> new user), ignore if it already exists
  insert into friendships (requester_id, receiver_id, status)
  values (matt_id, new_user_id, 'pending')
  on conflict (requester_id, receiver_id) do nothing;
end;
$function$;

-- Check after applying (expect: no "anon" and no leading "=X" on the ten functions above):
-- select proname, array_to_string(proacl, ',') from pg_proc
--  where pronamespace = 'public'::regnamespace and prosecdef order by 1;
