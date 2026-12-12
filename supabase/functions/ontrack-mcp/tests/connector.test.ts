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
const G2 = 'cccccccc-0000-4000-8000-000000000004' // a group A is not in
const TOKEN_A = fakeJwt(A)
const TOKEN_B = fakeJwt(B)
const ANON = 'sb_publishable_test_only'

function seed() {
  return {
    tokens: { [TOKEN_A]: A, [TOKEN_B]: B },
    tables: {
      groups: [{ id: G, name: 'Gym crew' }, { id: G2, name: 'Other crew' }],
      group_members: [{ group_id: G, user_id: A }, { group_id: G, user_id: B }, { group_id: G2, user_id: B }],
      friendships: [{ requester_id: A, receiver_id: B, status: 'accepted' }],
      supplements: [
        { id: 's-mag', user_id: A, name: 'Magnesium', dose: null, dose_amount: 1, dose_units: 'capsule', timing: 'evening', custom_time: null, days_of_week: 'everyday', in_protocol: true, is_active: true, stock_quantity: 30, start_date: null, created_at: '2026-11-01T00:00:00Z' },
        { id: 's-vitd', user_id: A, name: 'Vitamin D', dose: '1000 IU', dose_amount: null, dose_units: null, timing: 'morning', custom_time: null, days_of_week: '2,4,6', in_protocol: true, is_active: true, stock_quantity: null, start_date: null, created_at: '2026-11-01T00:00:00Z' },
        { id: 's-fish', user_id: A, name: 'Fish oil', dose: null, dose_amount: 2, dose_units: 'capsules', timing: 'custom', custom_time: '07:30', days_of_week: 'weekly|1798675200', in_protocol: true, is_active: true, stock_quantity: 0, start_date: '2026-12-05', created_at: '2026-11-01T00:00:00Z' },
        { id: 's-creat', user_id: A, name: 'Creatine', dose: '5 g', dose_amount: null, dose_units: null, timing: 'morning', custom_time: null, days_of_week: 'everyday', in_protocol: false, is_active: true, stock_quantity: null, start_date: null, created_at: '2026-11-01T00:00:00Z' },
        { id: 's-old', user_id: A, name: 'Old supp', dose: null, dose_amount: null, dose_units: null, timing: 'morning', custom_time: null, days_of_week: 'everyday', in_protocol: true, is_active: false, stock_quantity: null, start_date: null, created_at: '2026-11-01T00:00:00Z' },
        { id: 's-b', user_id: B, name: 'B supp', dose: null, dose_amount: null, dose_units: null, timing: 'morning', custom_time: null, days_of_week: 'everyday', in_protocol: true, is_active: true, stock_quantity: 10, start_date: null, created_at: '2026-11-01T00:00:00Z' },
      ],
      supplement_logs: [],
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
        { id: '11111111-0000-4000-8000-000000000004', group_id: G2, created_by: B, title: 'Other crew swim', description: null, proposed_at: '2026-12-12T08:00:00.000Z', status: 'upcoming', session_type: 'Swim', visibility: 'group' },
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

Deno.test('a token that is not a JWT at all: 401, not a crash', async () => {
  const t = await setup()
  try {
    const res = await fetch(t.mcpUrl, { method: 'POST', headers: { Authorization: 'Bearer abc.def.ghi', 'Content-Type': 'application/json' }, body: '{}' })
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
    assertEquals((await a.listTools()).tools.length, 13)
  } finally { await t.close() }
})

Deno.test('tools are listed with read-only hints on the readers', async () => {
  const t = await setup()
  try {
    const { tools } = await (await t.connect(TOKEN_A)).listTools()
    assertEquals(tools.map(x => x.name).sort(), [
      'book_sessions', 'cancel_session', 'complete_task', 'create_task', 'get_today', 'list_groups',
      'list_sessions', 'list_supplements', 'list_tasks', 'log_supplement', 'start_focus', 'stop_focus', 'undo_task',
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
    // Group session is visible with its group name. B's personal session is shared with friends,
    // so RLS lets A read it, but it is not A's plan and is left out.
    assertEquals(today.sessions.map((s: { title: string }) => s.title), ['Group run'])
    assertEquals(today.sessions[0].group, 'Gym crew')
    assertEquals(today.sessions[0].when, '2026-12-12 6:00pm')
    assertEquals(today.supplements_left.map((x: { name: string }) => x.name), ['Magnesium', 'Fish oil'])
    assertEquals(today.supplements_left[1].timing, '07:30')
    assertEquals(today.supplements_left[0].dose, '1 capsule')
    assertEquals(today.supplements_taken, [])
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

Deno.test('book a personal focus session: bare times are Sydney time, the past is refused', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    // 9am already has "Planned writing", so only 10:30 is booked.
    const res = await t.call(a, 'book_sessions', { starts: ['2026-12-13T09:00', '2026-12-13T10:30'], title: 'Plan the week', minutes: 45 })
    assertEquals(res.skipped[0].existing.title, 'Planned writing')
    assertEquals(res.booked.length, 1)
    assertEquals(res.booked[0].when, '2026-12-13 10:30am')
    assertEquals(res.booked[0].kind, 'focus')
    const row = t.fake.tables.sessions.find(s => s.title === 'Plan the week')!
    assertEquals(row.proposed_at, '2026-12-12T23:30:00.000Z')
    assertEquals(row.visibility, 'private')
    assertEquals(row.description, 'Planned focus, 45 min')
    assertEquals(t.fake.tables.rsvps.length, 0) // personal sessions have no RSVPs
    // One bad time in the list books nothing at all.
    const before = t.fake.tables.sessions.length
    assertMatch((await t.call(a, 'book_sessions', { starts: ['2026-12-20T09:00', '2026-12-12T08:00'] })).error, /already passed/)
    assertEquals(t.fake.tables.sessions.length, before)
  } finally { await t.close() }
})

Deno.test('book group sessions by rule, and a re-run books nothing twice', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    // e.g. 2pm after Monday's morning shift, 8:45am before Wednesday's afternoon shift
    const starts = ['2026-12-14T14:00', '2026-12-16T08:45']
    const first = await t.call(a, 'book_sessions', { starts, group: 'gym', session_type: 'weights' })
    assertEquals(first.group, 'Gym crew')
    assertEquals(first.booked.map((s: { when: string }) => s.when), ['2026-12-14 2:00pm', '2026-12-16 8:45am'])
    assertEquals(first.skipped, [])
    const rows = t.fake.tables.sessions.filter(s => s.group_id === G && s.created_by === A)
    assertEquals(rows.length, 2)
    assertEquals(rows.map(r => r.session_type), ['Weights', 'Weights'])
    assertEquals(rows.map(r => r.title), ['Weights', 'Weights'])
    assertEquals(rows.map(r => r.visibility), ['group', 'group'])
    assertEquals(rows[0].proposed_at, '2026-12-14T03:00:00.000Z')
    // Booking a group session RSVPs you going, like the app.
    assertEquals(t.fake.tables.rsvps.map(r => [r.session_id, r.user_id, r.status]), rows.map(r => [r.id, A, 'going']))

    const again = await t.call(a, 'book_sessions', { starts, group: G, session_type: 'Weights' })
    assertEquals(again.booked, [])
    assertEquals(again.skipped.map((x: { reason: string }) => x.reason), ['already booked within an hour', 'already booked within an hour'])
    assertEquals(t.fake.tables.sessions.filter(s => s.group_id === G && s.created_by === A).length, 2)

    const listed = await t.call(a, 'list_sessions', { start_date: '2026-12-14', days: 3, group: 'Gym crew' })
    assertEquals(listed.sessions.map((s: { when: string; booked_by_you: boolean }) => [s.when, s.booked_by_you]),
      [['2026-12-14 2:00pm', true], ['2026-12-16 8:45am', true]])
  } finally { await t.close() }
})

Deno.test('booking skips a time next to a session the group already has', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    const res = await t.call(a, 'book_sessions', {
      starts: ['2026-12-12T18:30', '2026-12-13T07:00', '2026-12-13T07:30'], group: 'Gym crew', session_type: 'Run',
    })
    assertEquals(res.skipped[0].existing.title, 'Group run')
    assertEquals(res.skipped[1].reason, 'repeats another start in this request')
    assertEquals(res.booked.map((s: { when: string }) => s.when), ['2026-12-13 7:00am'])
  } finally { await t.close() }
})

Deno.test('booking refuses groups you are not in, focus in a group, and unknown types', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    assertMatch((await t.call(a, 'book_sessions', { starts: ['2026-12-14T14:00'], group: 'Other crew' })).error, /not in a group/)
    assertMatch((await t.call(a, 'book_sessions', { starts: ['2026-12-14T14:00'], group: G2 })).error, /not in a group/)
    assertMatch((await t.call(a, 'book_sessions', { starts: ['2026-12-14T14:00'], group: 'Gym crew', session_type: 'focus' })).error, /Focus sessions are personal/)
    assertMatch((await t.call(a, 'book_sessions', { starts: ['2026-12-14T14:00'], session_type: 'Pilates' })).error, /Session type must be one of/)
    assertEquals(t.fake.tables.sessions.filter(s => s.group_id === G2).length, 1)
    const groups = await t.call(a, 'list_groups')
    assertEquals(groups.groups, [{ id: G, name: 'Gym crew' }])
  } finally { await t.close() }
})

Deno.test("list sessions leaves out friends' shared sessions and groups you are not in", async () => {
  const t = await setup()
  try {
    const listed = await t.call(await t.connect(TOKEN_A), 'list_sessions', { days: 2 })
    assertEquals(listed.sessions.map((s: { title: string }) => s.title), ['Group run', 'Planned writing'])
  } finally { await t.close() }
})

Deno.test('cancel: sessions you booked yes (group too), sessions others booked no', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    assertMatch((await t.call(a, 'cancel_session', { session_id: '11111111-0000-4000-8000-000000000001' })).error, /other people booked/)
    assertEquals(t.fake.tables.sessions.find(s => s.title === 'Group run')!.status, 'upcoming')
    const res = await t.call(a, 'cancel_session', { session_id: '11111111-0000-4000-8000-000000000003' })
    assertEquals(res.cancelled.status, 'cancelled')
    const booked = await t.call(a, 'book_sessions', { starts: ['2026-12-14T14:00'], group: 'Gym crew', session_type: 'Weights' })
    const gone = await t.call(a, 'cancel_session', { session_id: booked.booked[0].id })
    assertEquals(gone.cancelled.kind, 'group')
    assertEquals(gone.cancelled.status, 'cancelled')
  } finally { await t.close() }
})

Deno.test('supplements: due list, tick off, stock goes down once, untick', async () => {
  const t = await setup()
  try {
    const a = await t.connect(TOKEN_A)
    const all = await t.call(a, 'list_supplements', { all: true })
    assertEquals(all.supplements.map((x: { name: string }) => x.name), ['Magnesium', 'Vitamin D', 'Fish oil', 'Creatine'])
    // Vitamin D is Mon, Wed, Fri: due on Monday 14th, not Saturday 12th.
    const monday = await t.call(a, 'list_supplements', { date: '2026-12-14' })
    assertEquals(monday.supplements.map((x: { name: string }) => x.name), ['Magnesium', 'Vitamin D'])

    const taken = await t.call(a, 'log_supplement', { name: 'magnesium' })
    assertEquals(taken.taken, true)
    assertEquals(taken.stock_left, 29)
    assertEquals((await t.call(a, 'log_supplement', { name: 'Magnesium' })).unchanged, true)
    assertEquals(t.fake.tables.supplements.find(x => x.id === 's-mag')!.stock_quantity, 29)
    const log = t.fake.tables.supplement_logs.find(l => l.supplement_id === 's-mag')!
    assertEquals([log.user_id, log.taken_at, log.taken], [A, '2026-12-12', true])

    const today = await t.call(a, 'get_today')
    assertEquals(today.supplements_taken.map((x: { name: string }) => x.name), ['Magnesium'])

    const untaken = await t.call(a, 'log_supplement', { name: 'Magnesium', taken: false })
    assertEquals(untaken.taken, false)
    assertEquals(t.fake.tables.supplement_logs.filter(l => l.supplement_id === 's-mag').map(l => l.taken), [false])
    assertEquals(t.fake.tables.supplements.find(x => x.id === 's-mag')!.stock_quantity, 29)

    // Out of stock stays at 0, not negative.
    assertEquals((await t.call(a, 'log_supplement', { name: 'Fish oil' })).stock_left, 0)
  } finally { await t.close() }
})

Deno.test("another user cannot see or tick off this user's supplements", async () => {
  const t = await setup()
  try {
    const b = await t.connect(TOKEN_B)
    assertMatch((await t.call(b, 'log_supplement', { name: 'Magnesium' })).error, /No supplement matches/)
    assertEquals((await t.call(b, 'list_supplements', { all: true })).supplements.map((x: { name: string }) => x.name), ['B supp'])
    assertEquals(t.fake.tables.supplement_logs.length, 0)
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
    await t.call(a, 'book_sessions', { starts: ['2026-12-14T14:00'], group: 'Gym crew', session_type: 'Weights' })
    await t.call(a, 'log_supplement', { name: 'Magnesium' })
    assert(t.fake.requests.length > 5)
    for (const r of t.fake.requests) {
      assertEquals(r.apikey, ANON, `${r.method} ${r.path} used another key`)
      assertEquals(r.authorization, `Bearer ${TOKEN_A}`, `${r.method} ${r.path} used another token`)
    }
    // Nothing was written under anyone else's id.
    const touched = [
      ...t.fake.tables.habit_logs.filter(l => l.id !== 'l-b').map(l => l.user_id),
      ...t.fake.tables.sessions.filter(s => !String(s.id).startsWith('11111111')).map(s => s.created_by),
      ...t.fake.tables.supplement_logs.map(l => l.user_id),
    ]
    assert(touched.length > 0 && touched.every(id => id === A))
  } finally { await t.close() }
})
