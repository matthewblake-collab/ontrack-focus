// HTTP front door for the OnTrack connector: OAuth resource metadata,
// bearer token checks, and the MCP endpoint (stateless Streamable HTTP).

import { createClient } from '@supabase/supabase-js'
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js'
import { WebStandardStreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js'
import { z } from 'zod'
import {
  cancelSession, completeTask, createTask, type Ctx, getToday, listSessions, listTasks,
  scheduleFocus, startFocus, stopFocus, undoTask, UserFacingError,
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
    const { data, error } = await db.auth.getClaims(token)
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

const INSTRUCTIONS = `OnTrack Focus is a habit, wellbeing and training app. This connector acts as the signed-in OnTrack user and only reaches their own data.
- "Tasks" are the habits on the OnTrack Home screen. Marking one done logs it for a date (default today in the user's time zone).
- Focus sessions are private personal sessions. start_focus starts one now, stop_focus ends it and records the minutes, schedule_focus plans one for later. They appear on the OnTrack Home screen and are never shared with groups or friends.
- Group sessions are shown read-only; this connector never creates or changes anything other group members can see.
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
    description: "Today's plan in OnTrack: tasks still to do and done, today's sessions, any running focus session, and whether the daily check-in is done.",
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
    description: 'Lists upcoming sessions from today: focus and personal sessions, plus group sessions the user can see (read-only).',
    inputSchema: {
      days: z.number().int().min(1).max(60).optional().describe('How many days ahead, counting today. Default 7.'),
      include_group: z.boolean().optional().describe('Set false for only your own personal and focus sessions.'),
      timezone: tzArg,
    },
    annotations: readOnly,
  }, run(listSessions))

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

  server.registerTool('schedule_focus', {
    title: 'Schedule focus session',
    description: 'Plans a private focus session for a later time. It shows on the OnTrack Home screen that day.',
    inputSchema: {
      start: z.string().describe('Start time, e.g. 2026-12-12T09:00 (user\'s time zone) or a full ISO time with offset.'),
      title: z.string().max(100).optional(),
      minutes: z.number().int().min(1).max(600).optional(),
      timezone: tzArg,
    },
    annotations: { ...write, idempotentHint: false },
  }, run(scheduleFocus))

  server.registerTool('cancel_session', {
    title: 'Cancel session',
    description: 'Cancels one of your own upcoming personal or focus sessions. Group sessions cannot be cancelled here.',
    inputSchema: { session_id: z.string().uuid(), timezone: tzArg },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false },
  }, run(cancelSession))

  return server
}
