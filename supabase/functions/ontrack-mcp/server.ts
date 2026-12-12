// HTTP front door for the OnTrack connector: OAuth resource metadata,
// bearer token checks, and the MCP endpoint (stateless Streamable HTTP).

import { createClient } from '@supabase/supabase-js'
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js'
import { WebStandardStreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js'
import { z } from 'zod'
import {
  bookSessions, cancelSession, completeTask, createTask, type Ctx, getToday, listGroups, listSessions,
  listSupplements, listTasks, logSupplement, SESSION_TYPES, startFocus, stopFocus, undoTask, UserFacingError,
} from './data.ts'
import { DEFAULT_TZ, isValidTimeZone } from './dates.ts'

export const FUNCTION_NAME = 'ontrack-mcp'
export const SERVER_VERSION = '0.1.0'
const WELL_KNOWN = '/.well-known/oauth-protected-resource'

export interface Config {
  supabaseUrl: string
  /** Publishable (anon) key. Never the service role key. */
  anonKey: string
  /** Public URL of this function, e.g. https://<ref>.supabase.co/functions/v1/ontrack-mcp */
  publicBaseUrl: string
  /** Empty = any OnTrack user (each only sees their own data). */
  allowedUserIds: Set<string>
  defaultTz: string
  now?: () => Date
}

export function configFromEnv(env: { get(k: string): string | undefined }): Config {
  const supabaseUrl = env.get('SUPABASE_URL')
  const anonKey = env.get('SUPABASE_ANON_KEY')
  if (!supabaseUrl || !anonKey) throw new Error('SUPABASE_URL and SUPABASE_ANON_KEY must be set')
  const tz = env.get('DEFAULT_TIMEZONE') || DEFAULT_TZ
  return {
    supabaseUrl: supabaseUrl.replace(/\/$/, ''),
    anonKey,
    publicBaseUrl: (env.get('PUBLIC_BASE_URL') || `${supabaseUrl.replace(/\/$/, '')}/functions/v1/${FUNCTION_NAME}`).replace(/\/$/, ''),
    allowedUserIds: new Set((env.get('ALLOWED_USER_IDS') ?? '').split(',').map(s => s.trim().toLowerCase()).filter(Boolean)),
    defaultTz: isValidTimeZone(tz) ? tz : DEFAULT_TZ,
  }
}

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, content-type, mcp-protocol-version, mcp-session-id, last-event-id',
  'Access-Control-Allow-Methods': 'GET, POST, DELETE, OPTIONS',
  'Access-Control-Expose-Headers': 'WWW-Authenticate, mcp-session-id',
}

function json(body: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json', ...CORS, ...extra } })
}

/** Path inside the function: "/mcp", "/.well-known/...", or "". */
function subPath(url: URL): string {
  const marker = `/${FUNCTION_NAME}`
  const i = url.pathname.indexOf(marker)
  const rest = i >= 0 ? url.pathname.slice(i + marker.length) : url.pathname
  return rest.replace(/\/+$/, '')
}

export function createHandler(cfg: Config) {
  const now = cfg.now ?? (() => new Date())

  function unauthorized(resourcePath: string, error?: string): Response {
    const parts = [`resource_metadata="${cfg.publicBaseUrl}${WELL_KNOWN}${resourcePath}"`]
    if (error) parts.push(`error="${error}"`)
    return json(
      { error: error ?? 'unauthorized', error_description: 'Sign in to OnTrack to use this connector.' },
      401,
      { 'WWW-Authenticate': `Bearer ${parts.join(', ')}` },
    )
  }

  return async function handle(req: Request): Promise<Response> {
    const url = new URL(req.url)
    const path = subPath(url)

    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS })

    // RFC 9728 protected resource metadata. "/.well-known/oauth-protected-resource/mcp"
    // describes the resource at "<base>/mcp".
    if (path.startsWith(WELL_KNOWN)) {
      if (req.method !== 'GET') return json({ error: 'method_not_allowed' }, 405)
      const resourcePath = path.slice(WELL_KNOWN.length)
      return json({
        resource: `${cfg.publicBaseUrl}${resourcePath}`,
        authorization_servers: [`${cfg.supabaseUrl}/auth/v1`],
        bearer_methods_supported: ['header'],
        resource_name: 'OnTrack Focus',
      }, 200, { 'Cache-Control': 'public, max-age=300' })
    }

    if (path !== '' && path !== '/mcp') return json({ error: 'not_found' }, 404)

    // Every MCP request needs the user's bearer token.
    const header = req.headers.get('Authorization') ?? ''
    const token = /^Bearer\s+(.+)$/i.exec(header)?.[1]?.trim()
    if (!token) return unauthorized(path)

    const db = createClient(cfg.supabaseUrl, cfg.anonKey, {
      global: { headers: { Authorization: `Bearer ${token}` } },
      auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    })
    // getClaims throws (not returns an error) on a token that isn't a JWT at all.
    let claimsResult: Awaited<ReturnType<typeof db.auth.getClaims>>
    try {
      claimsResult = await db.auth.getClaims(token)
    } catch {
      return unauthorized(path, 'invalid_token')
    }
    const { data, error } = claimsResult
    const claims = data?.claims as Record<string, unknown> | undefined
    const userId = typeof claims?.sub === 'string' ? claims.sub.toLowerCase() : null
    if (error || !userId || claims?.role !== 'authenticated') return unauthorized(path, 'invalid_token')
    if (cfg.allowedUserIds.size > 0 && !cfg.allowedUserIds.has(userId)) {
      return json({ error: 'forbidden', error_description: 'This OnTrack connector is not open to your account yet.' }, 403)
    }

    // Stateless: no server-initiated streams or sessions to resume.
    if (req.method !== 'POST') {
      return json({ jsonrpc: '2.0', error: { code: -32000, message: 'Method not allowed' }, id: null }, 405, { Allow: 'POST' })
    }

    const server = buildMcpServer({ db, userId, defaultTz: cfg.defaultTz, now })
    const transport = new WebStandardStreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true })
    await server.connect(transport)
    const res = await transport.handleRequest(req)
    const headers = new Headers(res.headers)
    for (const [k, v] of Object.entries(CORS)) headers.set(k, v)
    return new Response(res.body, { status: res.status, headers })
  }
}

// ---------------------------------------------------------------------------
// Tools
// ---------------------------------------------------------------------------

const INSTRUCTIONS = `OnTrack Focus is a habit, supplement, wellbeing and training app. This connector acts as the signed-in OnTrack user and only reaches their own data and their groups.
- "Tasks" are the habits on the OnTrack Home screen. Marking one done logs it for a date (default today in the user's time zone).
- Supplements: list_supplements shows the ones due that day (the user's protocol) and whether each is taken; log_supplement ticks one off.
- Sessions: book_sessions books one or many sessions at set times, personal or in one of the user's groups (list_groups). It skips any time that already has a session in the same place within an hour, so booking by a rule (for example "2pm on every morning-shift day" from the user's calendar or roster) can be re-run safely. Check list_sessions first and tell the user what was booked and skipped.
- Group sessions are seen by everyone in that group. Confirm with the user before booking or cancelling group sessions unless they have clearly asked for it.
- Focus sessions are private: start_focus starts one now, stop_focus ends it and records the minutes, book_sessions with type focus plans one.
- Dates are YYYY-MM-DD. Times without a zone are read in the user's time zone (default ${DEFAULT_TZ}).`

interface ServerDeps { db: Ctx['db']; userId: string; defaultTz: string; now: () => Date }

const tzArg = z.string().optional().describe(`IANA time zone, e.g. Australia/Sydney. Defaults to ${DEFAULT_TZ}.`)
const dateArg = z.string().optional().describe('Date as YYYY-MM-DD. Defaults to today in the user\'s time zone.')
const taskRef = {
  task_id: z.string().uuid().optional().describe('Task id from list_tasks or get_today.'),
  name: z.string().max(100).optional().describe('Task name, if you do not have the id. Must match one task.'),
}

export function buildMcpServer(deps: ServerDeps): McpServer {
  const server = new McpServer({ name: 'ontrack-focus', version: SERVER_VERSION }, { instructions: INSTRUCTIONS })

  function ctxFor(timezone?: string): Ctx {
    const tz = timezone ?? deps.defaultTz
    if (!isValidTimeZone(tz)) throw new UserFacingError(`"${timezone}" is not a time zone. Use one like Australia/Sydney.`)
    return { db: deps.db, userId: deps.userId, tz, now: deps.now }
  }

  function run<A>(fn: (ctx: Ctx, args: A) => Promise<unknown>) {
    return async (args: A & { timezone?: string }) => {
      try {
        const result = await fn(ctxFor(args.timezone), args)
        return { content: [{ type: 'text' as const, text: JSON.stringify(result, null, 2) }] }
      } catch (e) {
        const message = e instanceof UserFacingError ? e.message : 'Something went wrong talking to OnTrack. Try again.'
        if (!(e instanceof UserFacingError)) console.error('ontrack-mcp tool error', e)
        return { content: [{ type: 'text' as const, text: message }], isError: true }
      }
    }
  }

  const readOnly = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false }
  const write = { readOnlyHint: false, destructiveHint: false, openWorldHint: false }

  server.registerTool('get_today', {
    title: "Today's plan",
    description: "Today's plan in OnTrack: tasks and supplements still to do and done, today's sessions, any running focus session, and whether the daily check-in is done.",
    inputSchema: { date: dateArg, timezone: tzArg },
    annotations: readOnly,
  }, run(getToday))

  server.registerTool('list_tasks', {
    title: 'List tasks',
    description: 'Lists OnTrack tasks (Home screen habits) with their schedule and whether each is done on the date. By default only tasks due that day.',
    inputSchema: {
      date: dateArg,
      include_not_due: z.boolean().optional().describe('Also list tasks not scheduled for that day.'),
      timezone: tzArg,
    },
    annotations: readOnly,
  }, run(listTasks))

  server.registerTool('create_task', {
    title: 'Create task',
    description: 'Creates a new personal task (habit) on the OnTrack Home screen. Not shared with any group or friends.',
    inputSchema: {
      name: z.string().min(1).max(100),
      frequency: z.enum(['daily', 'specific_days', 'weekly', 'monthly', 'once']).optional()
        .describe('daily (default), specific_days (needs days), weekly, monthly, or once (on date).'),
      days: z.array(z.string()).max(7).optional().describe('For specific_days: e.g. ["Mon", "Wed", "Fri"].'),
      date: z.string().optional().describe('For once: the day, YYYY-MM-DD. Defaults to today.'),
      times_per_day: z.number().int().min(1).max(50).optional().describe('How many times a day counts as done. Default 1.'),
      timezone: tzArg,
    },
    annotations: { ...write, idempotentHint: false },
  }, run(createTask))

  server.registerTool('complete_task', {
    title: 'Mark task done',
    description: 'Marks an OnTrack task done for a date (default today).',
    inputSchema: { ...taskRef, date: dateArg, timezone: tzArg },
    annotations: { ...write, idempotentHint: true },
  }, run(completeTask))

  server.registerTool('undo_task', {
    title: 'Undo task',
    description: 'Clears the done mark on an OnTrack task for a date (default today). The task itself stays.',
    inputSchema: { ...taskRef, date: dateArg, timezone: tzArg },
    annotations: { ...write, idempotentHint: true },
  }, run(undoTask))

  server.registerTool('list_sessions', {
    title: 'List sessions',
    description: 'Lists sessions (not cancelled) over a date range: your personal and focus sessions plus sessions in your groups. booked_by_you shows which ones you can cancel.',
    inputSchema: {
      start_date: dateArg,
      days: z.number().int().min(1).max(92).optional().describe('How many days, counting start_date. Default 7.'),
      group: z.string().max(100).optional().describe('Only this group (name or id).'),
      include_group: z.boolean().optional().describe('Set false for only your own personal and focus sessions.'),
      timezone: tzArg,
    },
    annotations: readOnly,
  }, run(listSessions))

  server.registerTool('list_groups', {
    title: 'List groups',
    description: 'Lists the OnTrack groups you belong to, with their ids, for booking group sessions.',
    inputSchema: { timezone: tzArg },
    annotations: readOnly,
  }, run(listGroups))

  server.registerTool('book_sessions', {
    title: 'Book sessions',
    description: 'Books one or more sessions at set start times, personal or in one of your groups. Skips any start that already has a session (yours, or in that group) within an hour, and reports it under skipped.',
    inputSchema: {
      starts: z.array(z.string()).min(1).max(60)
        .describe('Start times, e.g. ["2026-12-14T14:00", "2026-12-16T08:45"] in the user\'s time zone, or full ISO times with an offset.'),
      session_type: z.string().optional()
        .describe(`One of: ${SESSION_TYPES.join(', ')}. Default focus for personal sessions, none for group sessions.`),
      title: z.string().max(100).optional().describe('Defaults to the session type.'),
      group: z.string().max(100).optional().describe('Group name or id from list_groups. Leave out for a personal session.'),
      minutes: z.number().int().min(1).max(600).optional().describe('Planned length, saved in the notes.'),
      location: z.string().max(200).optional(),
      notes: z.string().max(500).optional(),
      share_with_friends: z.boolean().optional().describe('Also show it to your friends. Default false. Never applies to focus sessions.'),
      skip_if_booked: z.boolean().optional().describe('Default true. Set false to book even if something is already near that time.'),
      timezone: tzArg,
    },
    annotations: { ...write, idempotentHint: true },
  }, run(bookSessions))

  server.registerTool('start_focus', {
    title: 'Start focus session',
    description: 'Starts a private focus session now, or starts a scheduled one by id. Only one can run at a time.',
    inputSchema: {
      title: z.string().max(100).optional().describe('What you are focusing on. Default "Focus".'),
      minutes: z.number().int().min(1).max(600).optional().describe('Planned length, for the record.'),
      session_id: z.string().uuid().optional().describe('Start this scheduled focus session instead of a new one.'),
      timezone: tzArg,
    },
    annotations: { ...write, idempotentHint: false },
  }, run(startFocus))

  server.registerTool('stop_focus', {
    title: 'Stop focus session',
    description: 'Stops the running focus session and records how long it ran. abandon=true marks it cancelled instead of completed.',
    inputSchema: {
      session_id: z.string().uuid().optional().describe('Defaults to the running session.'),
      abandon: z.boolean().optional(),
      note: z.string().max(500).optional().describe('Optional note saved with the session.'),
      timezone: tzArg,
    },
    annotations: { ...write, idempotentHint: false },
  }, run(stopFocus))

  server.registerTool('cancel_session', {
    title: 'Cancel session',
    description: 'Cancels an upcoming session you booked, personal or group. Sessions other people booked cannot be cancelled. Group members will see it cancelled.',
    inputSchema: { session_id: z.string().uuid(), timezone: tzArg },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false },
  }, run(cancelSession))

  server.registerTool('list_supplements', {
    title: 'List supplements',
    description: 'Lists the supplements due on a date (your protocol on the Supps tab) and whether each is taken. all=true lists every active supplement.',
    inputSchema: {
      date: dateArg,
      all: z.boolean().optional().describe('Every active supplement, not just those due that day.'),
      timezone: tzArg,
    },
    annotations: readOnly,
  }, run(listSupplements))

  server.registerTool('log_supplement', {
    title: 'Log supplement',
    description: 'Marks a supplement taken for a date (default today), or not taken with taken=false. Taking one lowers its stock count like the app does.',
    inputSchema: {
      supplement_id: z.string().uuid().optional().describe('Supplement id from list_supplements.'),
      name: z.string().max(100).optional().describe('Supplement name, if you do not have the id. Must match one.'),
      date: dateArg,
      taken: z.boolean().optional().describe('Default true.'),
      timezone: tzArg,
    },
    annotations: { ...write, idempotentHint: true },
  }, run(logSupplement))

  return server
}
