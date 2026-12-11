// End to end: a real MCP client talks to the connector over HTTP, and the
// connector talks to a fake Supabase that enforces OnTrack's RLS rules.

import { assert, assertEquals, assertMatch, assertStringIncludes } from 'jsr:@std/assert@1'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js'
import { type Config, createHandler } from '../server.ts'
import { fakeJwt, startFake } from './fake_supabase.ts'

const A = 'aaaaaaaa-0000-4000-8000-000000000001' // the connector user
const B = 'bbbbbbbb-0000-4000-8000-000000000002' // a friend in the same group
const G = 'cccccccc-0000-4000-8000-000000000003'
const TOKEN_A = fakeJwt(A)
const TOKEN_B = fakeJwt(B)
const ANON = 'sb_publishable_test_only'

function seed() {
  return {
    tokens: { [TOKEN_A]: A, [TOKEN_B]: B },
    tables: {
      groups: [{ id: G, name: 'Gym crew' }],
      group_members: [{ group_id: G, user_id: A }, { group_id: G, user_id: B }],
      habits: [
        { id: 'h-water', created_by: A, group_id: null, name: 'Drink water', frequency: 'daily', days_of_week: null, target_count: null, target_date: null, is_archived: false, created_at: '2026-01-01T00:00:00Z' },
        { id: 'h-stretch', created_by: A, group_id: null, name: 'Stretch', frequency: 'specific_days', days_of_week: 'Mon,Wed,Fri', target_count: null, target_date: null, is_archived: false, created_at: '2026-01-02T00:00:00Z' },
        { id: 'h-physio', created_by: A, group_id: null, name: 'Call physio', frequency: 'once', days_of_week: null, target_count: null, target_date: '2026-12-12', is_archived: false, created_at: '2026-01-03T00:00:00Z' },
        { id: 'h-old', created_by: A, group_id: null, name: 'Old habit', frequency: 'daily', days_of_week: null, target_count: null, target_date: null, is_archived: true, created_at: '2026-01-04T00:00:00Z' },
        { id: 'h-steps', created_by: B, group_id: G, name: 'Team steps', frequency: 'daily', days_of_week: null, target_count: 2, target_date: null, is_archived: false, created_at: '2026-01-05T00:00:00Z' },
        { id: 'h-bsecret', created_by: B, group_id: null, name: 'B private habit', frequency: 'daily', days_of_week: null, target_count: null, target_date: null, is_archived: false, created_at: '2026-01-06T00:00:00Z' },
      ],
      habit_logs: [
        { id: 'l-b', habit_id: 'h-bsecret', user_id: B, logged_date: '2026-12-12', count: 1 },
      ],
      sessions: [
        { id: '11111111-0000-4000-8000-000000000001', group_id: G, created_by: B, title: 'Group run', description: null, proposed_at: '2026-12-12T07:00:00.000Z', status: 'upcoming', session_type: 'Run', visibility: 'friends' },
        { id: '11111111-0000-4000-8000-000000000002', group_id: null, created_by: B, title: 'B personal gym', description: null, proposed_at: '2026-12-12T03:00:00.000Z', status: 'upcoming', session_type: 'Weights', visibility: 'friends' },
        { id: '11111111-0000-4000-8000-000000000003', group_id: null, created_by: A, title: 'Planned writing', description: null, proposed_at: '2026-12-12T22:00:00.000Z', status: 'upcoming', session_type: 'focus', visibility: 'private' },
      ],
      daily_checkins: [],
    },
  }
}

// Saturday 12 December 2026, 11:30am in Sydney.
const START = new Date('2026-12-12T00:30:00Z')

async function setup(opts: { allowed?: string[] } = {}) {
  const fake = startFake(seed())
  let clock = START
  const cfg: Config = {
    supabaseUrl: fake.url,
    anonKey: ANON,
    publicBaseUrl: '',
    allowedUserIds: new Set(opts.allowed ?? []),
    defaultTz: 'Australia/Sydney',
    now: () => clock,
  }
  const handler = createHandler(cfg)
  const server = Deno.serve({ port: 0, hostname: '127.0.0.1', onListen() {} }, handler)
  const port = (server.addr as Deno.NetAddr).port
  cfg.publicBaseUrl = `http://127.0.0.1:${port}/functions/v1/ontrack-mcp`
  const mcpUrl = `${cfg.publicBaseUrl}/mcp`

  const clients: Client[] = []
  async function connect(token: string) {
    const client = new Client({ name: 'test', version: '1.0.0' })
    await client.connect(new StreamableHTTPClientTransport(new URL(mcpUrl), {
      requestInit: { headers: { Authorization: `Bearer ${token}` } },
    }))
    clients.push(client)
    return client
  }
  async function call(client: Client, name: string, args: Record<string, unknown> = {}) {
    const res = await client.callTool({ name, arguments: args })
    const text = (res.content as { type: string; text: string }[])[0].text
    if (res.isError) return { error: text }
    return JSON.parse(text)
  }
  return {
    fake, cfg, mcpUrl, connect, call,
    advance(minutes: number) { clock = new Date(clock.getTime() + minutes * 60_000) },
    async close() {
      for (const c of clients) await c.close()
      await server.shutdown()
      await fake.close()
    },
  }
}

Deno.test('no token: 401 that points Claude at the sign-in metadata', async () => {
  const t = await setup()
  try {
    const res = await fetch(t.mcpUrl, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' })
    assertEquals(res.status, 401)
    assertStringIncludes(res.headers.get('WWW-Authenticate') ?? '', `resource_metadata="${t.cfg.publicBaseUrl}/.well-known/oauth-protected-resource/mcp"`)
    await res.body?.cancel()
  } finally { await t.close() }
})

Deno.test('protected resource metadata names Supabase Auth as the sign-in server', async () => {
  const t = await setup()
  try {
    const res = await fetch(`${t.cfg.publicBaseUrl}/.well-known/oauth-protected-resource/mcp`)
    const body = await res.json()
    assertEquals(body.resource, t.mcpUrl)
    assertEquals(body.authorization_servers, [`${t.fake.url}/auth/v1`])
  } finally { await t.close() }
})

Deno.test('forged or unknown token: 401 invalid_token', async () => {
  const t = await setup()
  try {
    const res = await fetch(t.mcpUrl, { method: 'POST', headers: { Authorization: `Bearer ${fakeJwt('someone-else')}`, 'Content-Type': 'application/json' }, body: '{}' })
    assertEquals(res.status, 401)
    assertStringIncludes(res.headers.get('WWW-Authenticate') ?? '', 'error="invalid_token"')
    await res.body?.cancel()
  } finally { await t.close() }
})

Deno.test('allow list keeps other OnTrack accounts out', async () => {
  const t = await setup({ allowed: [A] })
  try {
    const res = await fetch(t.mcpUrl, { method: 'POST', headers: { Authorization: `Bearer ${TOKEN_B}`, 'Content-Type': 'application/json' }, body: '{}' })
    assertEquals(res.status, 403)
    await res.body?.cancel()
    const a = await t.connect(TOKEN_A)
    assertEquals((await a.listTools()).tools.length, 10)
  } finally { await t.close() }
})

Deno.test('tools are listed with read-only hints on the readers', async () => {
  const t = await setup()
  try {
    const { tools } = await (await t.connect(TOKEN_A)).listTools()
    assertEquals(tools.map(x => x.name).sort(), [
      'cancel_session', 'complete_task', 'create_task', 'get_today', 'list_sessions',
      'list_tasks', 'schedule_focus', 'start_focus', 'stop_focus', 'undo_task',
    ])
    assertEquals(tools.find(x => x.name === 'get_today')?.annotations?.readOnlyHint, true)
    assertEquals(tools.find(x => x.name === 'cancel_session')?.annotations?.destructiveHint, true)
  } finally { await t.close() }
})

Deno.test("today's plan shows only what the user may see, on the Sydney day", async () => {
  const t = await setup()
  try {
    const today = await t.call(await t.connect(TOKEN_A), 'get_today')
    assertEquals(today.date, '2026-12-12')
    assertEquals(today.tasks_left.map((x: { name: string }) => x.name), ['Drink water', 'Call physio', 'Team steps'])
    assertEquals(today.tasks_done, [])
    // Group session is visible with its group name; B's personal session is not.
    assertEquals(today.sessions.map((s: { title: string }) => s.title), ['Group run'])
    assertEquals(today.sessions[0].group, 'Gym crew')
    assertEquals(today.sessions[0].when, '2026-12-12 6:00pm')
    assertEquals(today.daily_checkin_done, false)
    assertEquals(today.running_focus, null)
  } finally { await t.close() }
})

Deno.test('mark done, done again, undo: only ever writes the user\'s own log', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    assertEquals((await t.call(a, 'complete_task', { name: 'water' })).done, true)
    assertEquals((await t.call(a, 'complete_task', { task_id: undefined, name: 'Drink water' })).already_done, true)
    const steps = await t.call(a, 'complete_task', { name: 'team steps' })
    assertEquals(steps.done, true)
    const logs = t.fake.tables.habit_logs.filter(l => l.user_id === A)
    assertEquals(logs.length, 2)
    assertEquals(logs.find(l => l.habit_id === 'h-steps')?.count, 2) // group habit target is 2 a day
    const listed = await t.call(a, 'list_tasks')
    assertEquals(listed.tasks.find((x: { name: string }) => x.name === 'Drink water').done, true)
    assertEquals((await t.call(a, 'undo_task', { name: 'Drink water' })).undone, true)
    assertEquals(t.fake.tables.habit_logs.filter(l => l.user_id === A).length, 1)
    // B's own log is untouched.
    assertEquals(t.fake.tables.habit_logs.filter(l => l.user_id === B).length, 1)
  } finally { await t.close() }
})

Deno.test('task names that match more than one task ask for the id', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    await t.call(a, 'create_task', { name: 'Water the plants' })
    const res = await t.call(a, 'complete_task', { name: 'water' })
    assertMatch(res.error, /matches 2 tasks/)
  } finally { await t.close() }
})

Deno.test('another user cannot reach this user\'s task, even by id', async () => {
  const t = await setup()
  try {
    const b = await t.connect(TOKEN_B)
    const res = await t.call(b, 'complete_task', { name: 'Drink water' })
    assertMatch(res.error, /No task matches/)
    assertEquals(t.fake.tables.habit_logs.filter(l => l.habit_id === 'h-water').length, 0)
  } finally { await t.close() }
})

Deno.test('create task: specific days are tidied, owner is the signed-in user', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    const res = await t.call(a, 'create_task', { name: '  Meditate ', frequency: 'specific_days', days: ['fri', 'MON'] })
    assertEquals(res.created.name, 'Meditate')
    const row = t.fake.tables.habits.find(h => h.name === 'Meditate')!
    assertEquals(row.days_of_week, 'Mon,Fri')
    assertEquals(row.created_by, A)
    assertEquals(row.group_id, null)
    assertMatch((await t.call(a, 'create_task', { name: 'x', frequency: 'specific_days', days: ['Funday'] })).error, /specific days/)
  } finally { await t.close() }
})

Deno.test('focus: start, refuse a second, stop records minutes', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    const started = await t.call(a, 'start_focus', { title: 'Deep work', minutes: 25 })
    assertEquals(started.started.running, true)
    assertEquals(started.started.kind, 'focus')
    assertMatch((await t.call(a, 'start_focus', {})).error, /Deep work" has been running since 11:30am/)
    t.advance(37)
    const stopped = await t.call(a, 'stop_focus')
    assertEquals(stopped.minutes, 37)
    assertEquals(stopped.stopped.status, 'completed')
    assertEquals(stopped.stopped.notes, 'Focused 11:30am to 12:07pm (37 min)')
    const row = t.fake.tables.sessions.find(s => s.title === 'Deep work')!
    assertEquals(row.visibility, 'private')
    assertEquals(row.group_id, null)
    assertEquals(row.created_by, A)
    assertMatch((await t.call(a, 'stop_focus')).error, /No focus session is running/)
  } finally { await t.close() }
})

Deno.test('focus: a scheduled session can be started by id', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    const res = await t.call(a, 'start_focus', { session_id: '11111111-0000-4000-8000-000000000003' })
    assertEquals(res.started.title, 'Planned writing')
    assertEquals(res.started.when, '2026-12-12 11:30am')
  } finally { await t.close() }
})

Deno.test('schedule focus reads bare times in Sydney time and refuses the past', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    const res = await t.call(a, 'schedule_focus', { start: '2026-12-13T09:00', title: 'Plan the week', minutes: 45 })
    assertEquals(res.scheduled.when, '2026-12-13 9:00am')
    assertEquals(t.fake.tables.sessions.find(s => s.title === 'Plan the week')!.proposed_at, '2026-12-12T22:00:00.000Z')
    assertMatch((await t.call(a, 'schedule_focus', { start: '2026-12-12T08:00' })).error, /already passed/)
    const upcoming = await t.call(a, 'list_sessions', { days: 2, include_group: false })
    assertEquals(upcoming.sessions.map((s: { title: string }) => s.title), ['Planned writing', 'Plan the week'])
  } finally { await t.close() }
})

Deno.test('cancel: own personal session yes, group session no', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    assertMatch((await t.call(a, 'cancel_session', { session_id: '11111111-0000-4000-8000-000000000001' })).error, /Group sessions cannot be changed/)
    assertEquals(t.fake.tables.sessions.find(s => s.title === 'Group run')!.status, 'upcoming')
    const res = await t.call(a, 'cancel_session', { session_id: '11111111-0000-4000-8000-000000000003' })
    assertEquals(res.cancelled.status, 'cancelled')
  } finally { await t.close() }
})

Deno.test('bad time zone is a clear tool error', async () => {
  const t = await setup()
  try {
    const res = await t.call(await t.connect(TOKEN_A), 'get_today', { timezone: 'Mars/Olympus' })
    assertMatch(res.error, /not a time zone/)
  } finally { await t.close() }
})

Deno.test('every call to Supabase used the publishable key and the user\'s own token', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    await t.call(a, 'get_today')
    await t.call(a, 'complete_task', { name: 'Drink water' })
    await t.call(a, 'start_focus', {})
    await t.call(a, 'stop_focus', {})
    assert(t.fake.requests.length > 5)
    for (const r of t.fake.requests) {
      assertEquals(r.apikey, ANON, `${r.method} ${r.path} used another key`)
      assertEquals(r.authorization, `Bearer ${TOKEN_A}`, `${r.method} ${r.path} used another token`)
    }
    // Nothing was written under anyone else's id.
    const touched = [
      ...t.fake.tables.habit_logs.filter(l => l.id !== 'l-b').map(l => l.user_id),
      ...t.fake.tables.sessions.filter(s => !String(s.id).startsWith('11111111')).map(s => s.created_by),
    ]
    assert(touched.length > 0 && touched.every(id => id === A))
  } finally { await t.close() }
})
