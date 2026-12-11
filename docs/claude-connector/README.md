# OnTrack Focus connector for Claude

A remote MCP server that lets Claude (Duet, claude.ai, Desktop, Code) read and update your own OnTrack data.
It's on branch `feature/claude-connector`. Nothing is deployed and no production setting has been changed.

## The plan

| Piece | Where | What it does |
|---|---|---|
| MCP server | `supabase/functions/ontrack-mcp/` (Edge Function on OnTrack's own project `wqkisslixduowewuaiae`) | 10 tools over Streamable HTTP. Stateless. |
| Sign-in | Supabase Auth's OAuth 2.1 server (beta, free on every plan) | Claude gets a normal OnTrack user token through OAuth with PKCE. |
| Consent screen | `ontrack-dashboard/app/oauth/consent/page.tsx` (the Netlify premium dashboard) | Sign in, see what Claude can and can't do, then Allow or Deny. |

**Safety model**
- The function only ever uses the publishable key plus the user's own token. Row level security decides every read and write. There is no service role key anywhere in it.
- Every write also filters on the user's id as a second check.
- `ALLOWED_USER_IDS` can limit the connector to Matt's account while it's new.
- Dynamic client registration stays off. Claude is registered by hand as the only OAuth app.
- It never writes anything another person can see:
  - focus sessions are personal (`group_id` null, `visibility` private);
  - group sessions are read-only;
  - no attendance rows are written, because that table fires push notifications.

**Mapping to the app (no schema change)**
- "Tasks" are the `habits` on Home. "Done" means a `habit_logs` row for that day, matching `HabitViewModel.habitsForDate`.
- Focus sessions are `sessions` rows with `session_type` `focus`. They already show on Home through `fetchAllSessions`:
  - start: `status` upcoming, `proposed_at` set to now, description "Focus started 9:05am";
  - stop: `status` completed, description "Focused 9:05am to 9:42am (37 min)".
  - The table only allows the statuses upcoming, cancelled and completed. So the "Focus started" text is what marks a session as running.
- "Today" means the user's calendar day in Australia/Sydney by default. Any tool can take `timezone`.
- Supplements are left out on purpose: they hold personal medical items. They can be added later behind a switch if Matt wants that.

## Tools

| Tool | Kind |
|---|---|
| `get_today` | Read. Tasks left and done, today's sessions, a running focus session, whether the check-in is done (done or not only, never the answers). |
| `list_tasks` | Read. |
| `create_task` | Write, personal habit. Works daily, on specific days, weekly, monthly or once. |
| `complete_task`, `undo_task` | Write. Takes an id, or a name that matches exactly one task. |
| `list_sessions` | Read. Personal, focus and visible group sessions. |
| `start_focus`, `stop_focus`, `schedule_focus` | Write, private focus session. |
| `cancel_session` | Write. Only your own personal or focus sessions. |

## Tests (run on the branch)

```bash
cd supabase/functions/ontrack-mcp && deno task test
```

There are 22 tests, all passing. They have a real MCP client talk to the function over HTTP. The function talks to a fake Supabase that copies OnTrack's RLS rules. The tests cover:
- no token returns a 401 that points at the sign-in metadata;
- a forged token is refused;
- the allow list is enforced;
- the Sydney day and daylight saving are handled;
- marking tasks done and undoing them;
- a friend can't reach Matt's tasks;
- the focus start, stop and schedule cycle;
- group sessions can't be cancelled;
- every Supabase call used the publishable key and the user's own token.

`deno check` is clean. The consent page passes `tsc` and lint, and its sign-in step renders (`consent-signin.png`).

**Not tested yet:** the real Supabase OAuth server, because it isn't switched on, and a real Claude connection. Those need the steps below.

## Steps left for Matt (in order)

1. **Check where Supabase sends the consent step.** Go to Supabase › OnTrack › Authentication › URL Configuration and read the **Site URL**.
   - If it's `https://ontrack-premium-dashboard.netlify.app`: nothing to change.
   - If it's anything else, leave it alone (sign-up and password emails use it). Add one redirect on that site instead: `/oauth/consent` → `https://ontrack-premium-dashboard.netlify.app/oauth/consent` (302, the query string is kept). Claude can make that change.
   - Under **Redirect URLs**, add `https://ontrack-premium-dashboard.netlify.app/oauth/consent`. The emailed sign-in link needs this.
2. **Turn on the OAuth server.** Go to Authentication › OAuth Server:
   - switch it on;
   - set Authorization Path to `/oauth/consent`;
   - leave dynamic client registration **off**.
3. **Register Claude.** Go to Authentication › OAuth Apps › Add client:
   - name: `Claude`;
   - type: Public;
   - redirect URIs: `https://claude.ai/api/mcp/auth_callback` and `https://claude.com/api/mcp/auth_callback`.
   - Copy the Client ID.
4. **Merge and deploy the consent page.** Merge `feature/claude-connector`, then deploy the dashboard (`netlify deploy --prod --build` from `ontrack-dashboard`, as in the deploy runbook).
5. **Deploy the function.** Run `supabase functions deploy ontrack-mcp --no-verify-jwt --project-ref wqkisslixduowewuaiae`, then set the secret `ALLOWED_USER_IDS=d4513d7c-0acc-4917-83b3-cb350a09a5f7` to keep it to Matt's account for now. Claude can run both once Matt says yes.
6. **Add it in Claude.** Go to Settings › Connectors (or Plugins) › Add custom connector:
   - name: `OnTrack Focus`;
   - URL: `https://wqkisslixduowewuaiae.supabase.co/functions/v1/ontrack-mcp/mcp`;
   - Advanced settings › OAuth Client ID: the ID from step 3.
   - Connect, sign in on the OnTrack page, and press Allow.
7. **First live check.** Ask Claude "what's on my OnTrack today?" This one only reads. Then mark one task done and look at Home on the phone.

**Things to watch on the first connect**
- If Claude asks for the `openid` scope while the project still signs tokens with the old shared secret (HS256), Supabase can't issue the token. The fix is moving Auth to asymmetric signing keys, which is Matt's call because it touches every sign-in.
- If the connect fails at the authorise step, check the Auth logs for a rejected `resource` parameter.

**Why the Duet Supabase connector can't see OnTrack:** OnTrack lives in the "MB Apps" Supabase organisation, separate from juicebox-os and payproof. This connector doesn't need it anyway: it runs inside OnTrack's own project.
