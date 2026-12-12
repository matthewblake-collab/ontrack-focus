// Edge Function: ontrack-mcp
//
// Remote MCP server so Claude (custom connector) can read and update the
// signed-in user's OnTrack data: tasks, focus sessions, today's plan.
//
// Auth: OAuth 2.1 through Supabase Auth's OAuth server. Claude gets a
// user access token; every database call uses that token with the
// publishable key, so row level security applies. No service role key.
//
// Env (SUPABASE_URL and SUPABASE_ANON_KEY are injected by Supabase):
//   ALLOWED_USER_IDS  optional, comma-separated user ids allowed to connect
//   DEFAULT_TIMEZONE  optional, default Australia/Sydney
//   PUBLIC_BASE_URL   optional, default <SUPABASE_URL>/functions/v1/ontrack-mcp
//
// Deploy (JWT check is done inside, so the gateway check must be off):
//   supabase functions deploy ontrack-mcp --no-verify-jwt
// Connector URL: https://<project-ref>.supabase.co/functions/v1/ontrack-mcp/mcp

import 'jsr:@supabase/functions-js/edge-runtime.d.ts'
import { configFromEnv, createHandler } from './server.ts'

Deno.serve(createHandler(configFromEnv(Deno.env)))
