// A small stand-in for Supabase Auth + PostgREST, for tests only.
// It copies the OnTrack row level security rules that matter to the
// connector, so the tests prove the connector cannot see or write
// another user's rows, and records every request it receives.

type Row = Record<string, unknown>

export interface Seed {
  /** access token -> user id */
  tokens: Record<string, string>
  tables: Record<string, Row[]>
}

export interface SeenRequest { method: string; path: string; authorization: string | null; apikey: string | null }

export interface Fake {
  url: string
  tables: Record<string, Row[]>
  requests: SeenRequest[]
  close: () => Promise<void>
}

const PK_DEFAULTS: Record<string, () => Row> = {
  habits: () => ({ is_archived: false, created_at: new Date().toISOString() }),
  habit_logs: () => ({ count: 1, created_at: new Date().toISOString() }),
  sessions: () => ({ status: 'upcoming', visibility: 'private', created_at: new Date().toISOString() }),
  supplement_logs: () => ({ taken: true, created_at: new Date().toISOString() }),
}

function areFriends(tables: Record<string, Row[]>, a: unknown, b: unknown): boolean {
  return (tables.friendships ?? []).some(f => f.status === 'accepted' &&
    ((f.requester_id === a && f.receiver_id === b) || (f.requester_id === b && f.receiver_id === a)))
}

function memberGroups(tables: Record<string, Row[]>, uid: string): Set<unknown> {
  return new Set((tables.group_members ?? []).filter(m => m.user_id === uid).map(m => m.group_id))
}

/** The OnTrack policies, reduced to what the connector touches. */
function canSee(tables: Record<string, Row[]>, table: string, row: Row, uid: string): boolean {
  const groups = memberGroups(tables, uid)
  switch (table) {
    case 'habits': return row.created_by === uid || groups.has(row.group_id)
    case 'habit_logs': return row.user_id === uid
    case 'sessions': return (row.group_id == null && row.created_by === uid) || (row.group_id != null && groups.has(row.group_id)) ||
      (row.visibility === 'friends' && areFriends(tables, row.created_by, uid))
    case 'daily_checkins': return row.user_id === uid
    case 'group_members': return row.user_id === uid || groups.has(row.group_id)
    case 'supplements': return row.user_id === uid
    case 'supplement_logs': return row.user_id === uid
    case 'groups': return groups.has(row.id)
    default: return false
  }
}

function canInsert(tables: Record<string, Row[]>, table: string, row: Row, uid: string): boolean {
  switch (table) {
    case 'habits': return row.created_by === uid
    case 'habit_logs': return row.user_id === uid
    case 'supplement_logs': return row.user_id === uid
    case 'rsvps': return row.user_id === uid
    case 'sessions': return (row.group_id == null && row.created_by === uid) ||
      (row.group_id != null && memberGroups(tables, uid).has(row.group_id))
    default: return false
  }
}

function canChange(table: string, row: Row, uid: string): boolean {
  switch (table) {
    case 'habits': return row.created_by === uid
    case 'habit_logs': return row.user_id === uid
    case 'sessions': return row.created_by === uid
    case 'supplements': return row.user_id === uid
    case 'supplement_logs': return row.user_id === uid
    case 'rsvps': return row.user_id === uid
    default: return false
  }
}

function violates(table: string, row: Row, tables: Record<string, Row[]>, self?: Row): string | null {
  if (table === 'sessions' && !['upcoming', 'cancelled', 'completed'].includes(String(row.status))) return 'sessions_status_check'
  if (table === 'habit_logs') {
    const dup = tables.habit_logs.find(r => r !== self && r.habit_id === row.habit_id && r.user_id === row.user_id && r.logged_date === row.logged_date)
    if (dup) return 'habit_logs_habit_id_user_id_logged_date_key'
  }
  if (table === 'rsvps') {
    if (!['going', 'not_going', 'maybe'].includes(String(row.status))) return 'rsvps_status_check'
    const dup = tables.rsvps.find(r => r !== self && r.session_id === row.session_id && r.user_id === row.user_id)
    if (dup) return 'rsvps_session_id_user_id_key'
  }
  if (table === 'supplement_logs') {
    const dup = tables.supplement_logs.find(r => r !== self && r.supplement_id === row.supplement_id && r.user_id === row.user_id && r.taken_at === row.taken_at)
    if (dup) return 'supplement_logs_supplement_id_user_id_taken_at_key'
  }
  return null
}

const RESERVED = new Set(['select', 'order', 'limit', 'offset', 'on_conflict', 'columns'])

function matches(row: Row, params: URLSearchParams): boolean {
  for (const [key, raw] of params) {
    if (RESERVED.has(key)) continue
    const dot = raw.indexOf('.')
    const op = raw.slice(0, dot)
    const arg = raw.slice(dot + 1)
    const v = row[key]
    switch (op) {
      case 'eq': if (String(v) !== arg) return false; break
      case 'neq': if (String(v) === arg) return false; break
      case 'is': if (arg === 'null' ? v != null : String(v) !== arg) return false; break
      case 'gte': if (v == null || String(v) < arg) return false; break
      case 'lt': if (v == null || String(v) >= arg) return false; break
      case 'like': {
        const re = new RegExp('^' + arg.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/[%*]/g, '.*') + '$')
        if (v == null || !re.test(String(v))) return false
        break
      }
      case 'in': if (!arg.replace(/^\(|\)$/g, '').split(',').includes(String(v))) return false; break
      default: throw new Error(`fake PostgREST: unsupported operator ${op}`)
    }
  }
  return true
}

function project(tables: Record<string, Row[]>, row: Row, select: string | null, uid: string): Row {
  const out: Row = { ...row }
  if (select?.includes('groups(name)')) {
    const g = (tables.groups ?? []).find(g => g.id === row.group_id && canSee(tables, 'groups', g, uid))
    out.groups = g ? { name: g.name } : null
  }
  return out
}

function sortRows(rows: Row[], order: string | null): Row[] {
  if (!order) return rows
  const [col, dir] = order.split('.')
  return [...rows].sort((a, b) => {
    const x = String(a[col] ?? ''), y = String(b[col] ?? '')
    return dir === 'desc' ? y.localeCompare(x) : x.localeCompare(y)
  })
}

function err(status: number, code: string, message: string): Response {
  return new Response(JSON.stringify({ code, message, details: null, hint: null }), { status, headers: { 'Content-Type': 'application/json' } })
}

export function startFake(seed: Seed): Fake {
  const tables: Record<string, Row[]> = structuredClone(seed.tables)
  for (const t of ['habits', 'habit_logs', 'sessions', 'daily_checkins', 'groups', 'group_members', 'supplements', 'supplement_logs', 'friendships', 'rsvps']) tables[t] ??= []
  const requests: SeenRequest[] = []

  const server = Deno.serve({ port: 0, hostname: '127.0.0.1', onListen() {} }, async (req) => {
    const url = new URL(req.url)
    const authorization = req.headers.get('Authorization')
    requests.push({ method: req.method, path: url.pathname + url.search, authorization, apikey: req.headers.get('apikey') })
    const token = authorization?.replace(/^Bearer\s+/i, '') ?? ''
    const uid = seed.tokens[token]

    if (url.pathname === '/auth/v1/user') {
      if (!uid) return new Response(JSON.stringify({ code: 403, error_code: 'bad_jwt', msg: 'invalid JWT' }), { status: 403 })
      return Response.json({ id: uid, aud: 'authenticated', role: 'authenticated', email: `${uid.slice(0, 4)}@example.com` })
    }

    const m = /^\/rest\/v1\/([a-z_]+)$/.exec(url.pathname)
    if (!m) return new Response('not found', { status: 404 })
    if (!uid) return err(401, 'PGRST301', 'JWT invalid')
    const table = m[1]
    if (!tables[table]) return err(404, '42P01', `relation ${table} does not exist`)

    const params = url.searchParams
    const select = params.get('select')
    const wantsObject = (req.headers.get('Accept') ?? '').includes('vnd.pgrst.object')
    const wantsRows = (req.headers.get('Prefer') ?? '').includes('return=representation')

    const respond = (rows: Row[]): Response => {
      const shaped = rows.map(r => project(tables, r, select, uid))
      if (wantsObject) {
        if (shaped.length !== 1) return err(406, 'PGRST116', `Results contain ${shaped.length} rows`)
        return Response.json(shaped[0])
      }
      return Response.json(shaped)
    }

    if (req.method === 'GET') {
      let rows = tables[table].filter(r => canSee(tables, table, r, uid) && matches(r, params))
      rows = sortRows(rows, params.get('order'))
      const limit = params.get('limit')
      if (limit) rows = rows.slice(0, Number(limit))
      return respond(rows)
    }

    if (req.method === 'POST') {
      const body = await req.json()
      const incoming: Row[] = Array.isArray(body) ? body : [body]
      const created: Row[] = []
      const conflictCols = (req.headers.get('Prefer') ?? '').includes('merge-duplicates') ? params.get('on_conflict')?.split(',') : undefined
      for (const r of incoming) {
        const same = conflictCols && tables[table].find(x => conflictCols.every(c => String(x[c]) === String(r[c])))
        if (same) {
          if (!canChange(table, same, uid)) return err(403, '42501', `row-level security blocks updating "${table}"`)
          Object.assign(same, r)
          created.push(same)
          continue
        }
        const row: Row = { id: crypto.randomUUID(), ...(PK_DEFAULTS[table]?.() ?? {}), ...r }
        if (!canInsert(tables, table, row, uid)) return err(403, '42501', `new row violates row-level security policy for table "${table}"`)
        const bad = violates(table, row, tables)
        if (bad) return err(409, '23505', `violates ${bad}`)
        tables[table].push(row)
        created.push(row)
      }
      return wantsRows ? respond(created) : new Response(null, { status: 201 })
    }

    if (req.method === 'PATCH') {
      const patch = await req.json() as Row
      const targets = tables[table].filter(r => canSee(tables, table, r, uid) && canChange(table, r, uid) && matches(r, params))
      for (const r of targets) {
        const next = { ...r, ...patch }
        const bad = violates(table, next, tables, r)
        if (bad) return err(409, '23514', `violates ${bad}`)
        Object.assign(r, patch)
      }
      return wantsRows ? respond(targets) : new Response(null, { status: 204 })
    }

    if (req.method === 'DELETE') {
      const targets = tables[table].filter(r => canSee(tables, table, r, uid) && canChange(table, r, uid) && matches(r, params))
      tables[table] = tables[table].filter(r => !targets.includes(r))
      return wantsRows ? respond(targets) : new Response(null, { status: 204 })
    }

    return err(405, 'PGRST000', 'method not allowed')
  })

  const addr = server.addr as Deno.NetAddr
  return { url: `http://127.0.0.1:${addr.port}`, tables, requests, close: () => server.shutdown() }
}

/** An unsigned HS256-shaped token. The fake decides validity by exact string. */
export function fakeJwt(sub: string): string {
  const b64 = (o: unknown) => btoa(JSON.stringify(o)).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_')
  return `${b64({ alg: 'HS256', typ: 'JWT' })}.${b64({ sub, role: 'authenticated', aud: 'authenticated', exp: 4102444800, client_id: 'claude-test' })}.c2ln`
}
