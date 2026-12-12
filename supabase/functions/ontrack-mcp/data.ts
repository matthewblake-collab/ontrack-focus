// OnTrack reads and writes for the connector.
//
// Every call goes through a Supabase client that carries the signed-in
// user's own access token, so Postgres row level security decides what
// is visible. The explicit user filters below are a second fence, not
// the only one. No service role key is used anywhere in this function.

import type { SupabaseClient } from '@supabase/supabase-js'
import {
  addDays, clockLabel, dayBoundsUtc, isDateString, isHabitDue, isSupplementDue, localDate,
  localLabel, parseStart, scheduleLabel, WEEKDAY_NAMES,
} from './dates.ts'

export interface Ctx {
  db: SupabaseClient
  userId: string
  tz: string
  now: () => Date
}

/** A message meant for Claude and the user, returned as a tool error. */
export class UserFacingError extends Error {}

export const FOCUS_TYPE = 'focus'
const STARTED_PREFIX = 'Focus started '

interface HabitRow {
  id: string
  name: string
  frequency: string
  days_of_week: string | null
  target_count: number | null
  target_date: string | null
  group_id: string | null
  created_by: string
  is_archived: boolean
}

interface SessionRow {
  id: string
  title: string
  description: string | null
  proposed_at: string | null
  status: string
  group_id: string | null
  created_by: string | null
  session_type: string | null
  location?: string | null
  groups?: { name: string } | null
}

const HABIT_COLS = 'id,name,frequency,days_of_week,target_count,target_date,group_id,created_by,is_archived'
const SESSION_COLS = 'id,title,description,proposed_at,status,group_id,created_by,session_type,location,groups(name)'

function check(res: { data: unknown; error: { message: string } | null }, what: string): unknown {
  if (res.error) throw new UserFacingError(`OnTrack could not ${what}: ${res.error.message}`)
  return res.data
}

function resolveDate(ctx: Ctx, date?: string): string {
  if (!date) return localDate(ctx.now(), ctx.tz)
  if (!isDateString(date)) throw new UserFacingError(`"${date}" is not a date like 2026-12-12.`)
  return date
}

// ---------------------------------------------------------------------------
// Tasks (habits on the Home screen)
// ---------------------------------------------------------------------------

export interface TaskView {
  id: string
  name: string
  schedule: string
  due_on_date: boolean
  done: boolean
  progress: string
  shared_with_group: boolean
}

async function activeHabits(ctx: Ctx): Promise<HabitRow[]> {
  const rows = check(
    await ctx.db.from('habits').select(HABIT_COLS).eq('is_archived', false).order('created_at', { ascending: true }),
    'load your tasks',
  ) as HabitRow[]
  return rows ?? []
}

async function logsOn(ctx: Ctx, date: string): Promise<Map<string, number>> {
  const rows = check(
    await ctx.db.from('habit_logs').select('habit_id,count').eq('user_id', ctx.userId).eq('logged_date', date),
    'load what is done',
  ) as { habit_id: string; count: number }[]
  return new Map((rows ?? []).map(r => [r.habit_id, r.count]))
}

function taskView(h: HabitRow, date: string, logs: Map<string, number>): TaskView {
  const target = Math.max(1, h.target_count ?? 1)
  const count = logs.get(h.id) ?? 0
  return {
    id: h.id,
    name: h.name,
    schedule: scheduleLabel(h),
    due_on_date: isHabitDue(h, date),
    done: count >= target,
    progress: `${Math.min(count, target)} of ${target}`,
    shared_with_group: h.group_id !== null,
  }
}

export async function listTasks(ctx: Ctx, args: { date?: string; include_not_due?: boolean }) {
  const date = resolveDate(ctx, args.date)
  const [habits, logs] = await Promise.all([activeHabits(ctx), logsOn(ctx, date)])
  const tasks = habits.map(h => taskView(h, date, logs)).filter(t => args.include_not_due || t.due_on_date)
  return { date, timezone: ctx.tz, tasks }
}

const FREQUENCIES = ['daily', 'specific_days', 'weekly', 'monthly', 'once'] as const
export type Frequency = typeof FREQUENCIES[number]

export async function createTask(ctx: Ctx, args: {
  name: string
  frequency?: Frequency
  days?: string[]
  date?: string
  times_per_day?: number
}) {
  const name = args.name.trim()
  if (name.length === 0 || name.length > 100) throw new UserFacingError('A task name needs 1 to 100 characters.')
  const frequency = args.frequency ?? 'daily'
  if (!FREQUENCIES.includes(frequency)) throw new UserFacingError(`Frequency must be one of ${FREQUENCIES.join(', ')}.`)

  let daysOfWeek: string | null = null
  if (frequency === 'specific_days') {
    const days = (args.days ?? []).map(d => d.trim().slice(0, 3)).map(d => d.charAt(0).toUpperCase() + d.slice(1).toLowerCase())
    const bad = days.filter(d => !WEEKDAY_NAMES.includes(d))
    if (days.length === 0 || bad.length > 0) {
      throw new UserFacingError('For specific days, give days like ["Mon", "Wed", "Fri"].')
    }
    daysOfWeek = WEEKDAY_NAMES.filter(d => days.includes(d)).join(',')
  }
  const targetDate = frequency === 'once' ? resolveDate(ctx, args.date) : null
  const target = args.times_per_day ?? 1
  if (!Number.isInteger(target) || target < 1 || target > 50) throw new UserFacingError('times_per_day must be a whole number from 1 to 50.')

  const inserted = check(
    await ctx.db.from('habits').insert({
      created_by: ctx.userId,
      group_id: null,
      name,
      frequency,
      days_of_week: daysOfWeek,
      target_count: target > 1 ? target : null,
      target_date: targetDate,
      is_archived: false,
      is_private: false,
      visible_to_friends: false,
    }).select(HABIT_COLS).single(),
    'create the task',
  ) as HabitRow
  const today = localDate(ctx.now(), ctx.tz)
  return { created: taskView(inserted, today, new Map()) }
}

async function resolveHabit(ctx: Ctx, ref: { task_id?: string; name?: string }): Promise<HabitRow> {
  const habits = await activeHabits(ctx)
  if (ref.task_id) {
    const hit = habits.find(h => h.id === ref.task_id)
    if (!hit) throw new UserFacingError('No active task with that id. Use list_tasks to see your tasks.')
    return hit
  }
  const wanted = (ref.name ?? '').trim().toLowerCase()
  if (!wanted) throw new UserFacingError('Give either task_id or the task name.')
  const exact = habits.filter(h => h.name.trim().toLowerCase() === wanted)
  if (exact.length === 1) return exact[0]
  const partial = exact.length > 1 ? exact : habits.filter(h => h.name.toLowerCase().includes(wanted))
  if (partial.length === 1) return partial[0]
  if (partial.length === 0) throw new UserFacingError(`No task matches "${ref.name}". Use list_tasks to see your tasks.`)
  throw new UserFacingError(
    `"${ref.name}" matches ${partial.length} tasks: ${partial.map(h => `${h.name} (${h.id})`).join('; ')}. Use task_id.`,
  )
}

export async function completeTask(ctx: Ctx, args: { task_id?: string; name?: string; date?: string }) {
  const date = resolveDate(ctx, args.date)
  const habit = await resolveHabit(ctx, args)
  const target = Math.max(1, habit.target_count ?? 1)
  const existing = check(
    await ctx.db.from('habit_logs').select('id,count')
      .eq('habit_id', habit.id).eq('user_id', ctx.userId).eq('logged_date', date).maybeSingle(),
    'check the task',
  ) as { id: string; count: number } | null

  if (existing && existing.count >= target) {
    return { already_done: true, task: habit.name, date }
  }
  if (existing) {
    check(
      await ctx.db.from('habit_logs').update({ count: target }).eq('id', existing.id).eq('user_id', ctx.userId),
      'mark the task done',
    )
  } else {
    check(
      await ctx.db.from('habit_logs').insert({ habit_id: habit.id, user_id: ctx.userId, logged_date: date, count: target }),
      'mark the task done',
    )
  }
  return { done: true, task: habit.name, date }
}

export async function undoTask(ctx: Ctx, args: { task_id?: string; name?: string; date?: string }) {
  const date = resolveDate(ctx, args.date)
  const habit = await resolveHabit(ctx, args)
  const removed = check(
    await ctx.db.from('habit_logs').delete()
      .eq('habit_id', habit.id).eq('user_id', ctx.userId).eq('logged_date', date).select('id'),
    'undo the task',
  ) as { id: string }[]
  return { undone: (removed ?? []).length > 0, task: habit.name, date }
}

// ---------------------------------------------------------------------------
// Sessions. Focus sessions are personal sessions (no group) with
// session_type "focus" and visibility "private": the app already shows
// personal sessions on Home, and no group member is ever told about them.
// ---------------------------------------------------------------------------

export interface SessionView {
  id: string
  title: string
  when: string | null
  status: string
  kind: 'focus' | 'personal' | 'group'
  type: string | null
  group: string | null
  group_id: string | null
  booked_by_you: boolean
  running: boolean
  location: string | null
  notes: string | null
}

function isRunning(s: SessionRow): boolean {
  return s.session_type === FOCUS_TYPE && s.status === 'upcoming' && s.group_id === null &&
    (s.description ?? '').startsWith(STARTED_PREFIX)
}

function sessionView(ctx: Ctx, s: SessionRow): SessionView {
  return {
    id: s.id,
    title: s.title,
    when: s.proposed_at ? localLabel(new Date(s.proposed_at), ctx.tz) : null,
    status: s.status,
    kind: s.group_id ? 'group' : s.session_type === FOCUS_TYPE ? 'focus' : 'personal',
    type: s.session_type,
    group: s.groups?.name ?? null,
    group_id: s.group_id,
    booked_by_you: s.created_by === ctx.userId,
    running: isRunning(s),
    location: s.location ?? null,
    notes: s.description,
  }
}

export async function listSessions(ctx: Ctx, args: { start_date?: string; days?: number; group?: string; include_group?: boolean }) {
  const days = Math.min(Math.max(args.days ?? 7, 1), 92)
  const from = resolveDate(ctx, args.start_date)
  const start = dayBoundsUtc(from, ctx.tz).start
  const end = dayBoundsUtc(addDays(from, days - 1), ctx.tz).end
  let q = ctx.db.from('sessions').select(SESSION_COLS)
    .neq('status', 'cancelled')
    .gte('proposed_at', start.toISOString())
    .lt('proposed_at', end.toISOString())
  let groupName: string | null = null
  if (args.group) {
    const g = await resolveGroup(ctx, args.group)
    groupName = g.name
    q = q.eq('group_id', g.id)
  } else if (args.include_group === false) {
    q = q.is('group_id', null).eq('created_by', ctx.userId)
  }
  const rows = check(await q.order('proposed_at', { ascending: true }).limit(300), 'load your sessions') as SessionRow[]
  // Sessions friends shared with you are visible under RLS too; only list your own and your groups'.
  const mine = await myGroupIds(ctx)
  const shown = (rows ?? []).filter(s => s.group_id ? mine.has(s.group_id) : s.created_by === ctx.userId)
  return { from, days, timezone: ctx.tz, group: groupName, sessions: shown.map(s => sessionView(ctx, s)) }
}

// ---------------------------------------------------------------------------
// Groups
// ---------------------------------------------------------------------------

interface GroupRef { id: string; name: string }

async function myGroups(ctx: Ctx): Promise<GroupRef[]> {
  const rows = check(
    await ctx.db.from('group_members').select('group_id,groups(name)').eq('user_id', ctx.userId),
    'load your groups',
  ) as { group_id: string; groups: { name: string } | null }[]
  return (rows ?? []).map(r => ({ id: r.group_id, name: r.groups?.name ?? 'Group' }))
}

async function myGroupIds(ctx: Ctx): Promise<Set<string>> {
  return new Set((await myGroups(ctx)).map(g => g.id))
}

export async function listGroups(ctx: Ctx, _args: unknown) {
  return { groups: await myGroups(ctx) }
}

async function resolveGroup(ctx: Ctx, ref: string): Promise<GroupRef> {
  const groups = await myGroups(ctx)
  const wanted = ref.trim().toLowerCase()
  const byId = groups.find(g => g.id.toLowerCase() === wanted)
  if (byId) return byId
  const exact = groups.filter(g => g.name.trim().toLowerCase() === wanted)
  if (exact.length === 1) return exact[0]
  const partial = exact.length > 1 ? exact : groups.filter(g => g.name.toLowerCase().includes(wanted))
  if (partial.length === 1) return partial[0]
  if (partial.length === 0) throw new UserFacingError(`You are not in a group matching "${ref}". Use list_groups.`)
  throw new UserFacingError(`"${ref}" matches ${partial.length} groups: ${partial.map(g => `${g.name} (${g.id})`).join('; ')}. Use the group id.`)
}

async function runningFocus(ctx: Ctx): Promise<SessionRow | null> {
  const rows = check(
    await ctx.db.from('sessions').select(SESSION_COLS)
      .eq('created_by', ctx.userId).is('group_id', null)
      .eq('session_type', FOCUS_TYPE).eq('status', 'upcoming')
      .like('description', `${STARTED_PREFIX}%`)
      .order('proposed_at', { ascending: false }).limit(1),
    'check for a running focus session',
  ) as SessionRow[]
  return rows?.[0] ?? null
}

async function ownPersonalSession(ctx: Ctx, id: string): Promise<SessionRow> {
  const row = check(
    await ctx.db.from('sessions').select(SESSION_COLS)
      .eq('id', id).eq('created_by', ctx.userId).is('group_id', null).maybeSingle(),
    'find the session',
  ) as SessionRow | null
  if (!row) throw new UserFacingError('No personal session of yours with that id. Group sessions cannot be changed here.')
  return row
}

function checkMinutes(minutes: number | undefined): number | undefined {
  if (minutes === undefined) return undefined
  if (!Number.isInteger(minutes) || minutes < 1 || minutes > 600) {
    throw new UserFacingError('Minutes must be a whole number from 1 to 600.')
  }
  return minutes
}

function cleanTitle(title: string | undefined, fallback: string): string {
  const t = (title ?? '').trim() || fallback
  if (t.length > 100) throw new UserFacingError('A session title can be at most 100 characters.')
  return t
}

export async function startFocus(ctx: Ctx, args: { title?: string; minutes?: number; session_id?: string }) {
  const minutes = checkMinutes(args.minutes)
  const running = await runningFocus(ctx)
  if (running) {
    throw new UserFacingError(
      `"${running.title}" has been running since ${clockLabel(new Date(running.proposed_at!), ctx.tz)}. Stop it first with stop_focus.`,
    )
  }
  const now = ctx.now()
  const plan = minutes ? ` (plan ${minutes} min)` : ''
  const description = `${STARTED_PREFIX}${clockLabel(now, ctx.tz)}${plan}`

  if (args.session_id) {
    const s = await ownPersonalSession(ctx, args.session_id)
    if (s.status !== 'upcoming') throw new UserFacingError(`That session is ${s.status}, so it cannot be started.`)
    const updated = check(
      await ctx.db.from('sessions')
        .update({ proposed_at: now.toISOString(), description, session_type: FOCUS_TYPE })
        .eq('id', s.id).eq('created_by', ctx.userId).is('group_id', null)
        .select(SESSION_COLS).single(),
      'start the session',
    ) as SessionRow
    return { started: sessionView(ctx, updated) }
  }

  const inserted = check(
    await ctx.db.from('sessions').insert({
      group_id: null,
      created_by: ctx.userId,
      title: cleanTitle(args.title, 'Focus'),
      status: 'upcoming',
      proposed_at: now.toISOString(),
      session_type: FOCUS_TYPE,
      visibility: 'private',
      description,
    }).select(SESSION_COLS).single(),
    'start a focus session',
  ) as SessionRow
  return { started: sessionView(ctx, inserted) }
}

export async function stopFocus(ctx: Ctx, args: { session_id?: string; abandon?: boolean; note?: string }) {
  const s = args.session_id ? await ownPersonalSession(ctx, args.session_id) : await runningFocus(ctx)
  if (!s || !isRunning(s)) throw new UserFacingError('No focus session is running.')
  const now = ctx.now()
  const startedAt = new Date(s.proposed_at!)
  const minutes = Math.max(0, Math.round((now.getTime() - startedAt.getTime()) / 60000))
  const note = (args.note ?? '').trim().slice(0, 500)
  const summary = args.abandon
    ? `Focus stopped early after ${minutes} min`
    : `Focused ${clockLabel(startedAt, ctx.tz)} to ${clockLabel(now, ctx.tz)} (${minutes} min)`
  const updated = check(
    await ctx.db.from('sessions')
      .update({ status: args.abandon ? 'cancelled' : 'completed', description: note ? `${summary}. ${note}` : summary })
      .eq('id', s.id).eq('created_by', ctx.userId).is('group_id', null)
      .select(SESSION_COLS).single(),
    'stop the session',
  ) as SessionRow
  return { stopped: sessionView(ctx, updated), minutes }
}

/** The session types the app offers, plus focus. */
export const SESSION_TYPES = ['focus', 'Weights', 'Cardio', 'Hybrid', 'Hike', 'Sports Training', 'Swim', 'Yoga', 'Cycling', 'Run', 'Other'] as const
const CLASH_WINDOW_MS = 60 * 60_000

function parseWhen(ctx: Ctx, input: string): Date {
  let when: Date
  try {
    when = parseStart(input, ctx.tz)
  } catch (e) {
    throw new UserFacingError((e as Error).message)
  }
  if (isNaN(when.getTime())) throw new UserFacingError(`Could not read the time "${input}".`)
  const now = ctx.now().getTime()
  if (when.getTime() < now - 5 * 60_000) throw new UserFacingError(`${input} has already passed.`)
  if (when.getTime() > now + 366 * 86_400_000) throw new UserFacingError('Sessions can be booked up to a year ahead.')
  return when
}

export async function bookSessions(ctx: Ctx, args: {
  starts: string[]
  title?: string
  session_type?: string
  group?: string
  minutes?: number
  location?: string
  notes?: string
  share_with_friends?: boolean
  skip_if_booked?: boolean
}) {
  if (!args.starts?.length || args.starts.length > 60) throw new UserFacingError('Give 1 to 60 start times.')
  const minutes = checkMinutes(args.minutes)
  const group = args.group ? await resolveGroup(ctx, args.group) : null

  const rawType = (args.session_type ?? (group ? '' : FOCUS_TYPE)).trim()
  const type = rawType ? SESSION_TYPES.find(t => t.toLowerCase() === rawType.toLowerCase()) : null
  if (rawType && !type) throw new UserFacingError(`Session type must be one of: ${SESSION_TYPES.join(', ')}.`)
  const isFocus = type === FOCUS_TYPE
  if (isFocus && group) throw new UserFacingError('Focus sessions are personal. Pick another type for a group session.')

  const location = (args.location ?? '').trim().slice(0, 200) || null
  const notes = (args.notes ?? '').trim().slice(0, 500)
  const title = cleanTitle(args.title, isFocus ? 'Focus' : type ?? 'Session')
  const description = notes || (minutes ? (isFocus ? `Planned focus, ${minutes} min` : `${minutes} min`) : null)
  const visibility = isFocus ? 'private' : args.share_with_friends ? 'friends' : group ? 'group' : 'private'

  // Read every start first so one bad time books nothing.
  const wanted = args.starts.map(input => ({ input, when: parseWhen(ctx, input) }))

  const skipped: { start: string; reason: string; existing?: SessionView }[] = []
  let existing: SessionRow[] = []
  if (args.skip_if_booked !== false) {
    const times = wanted.map(w => w.when.getTime())
    let q = ctx.db.from('sessions').select(SESSION_COLS)
      .neq('status', 'cancelled')
      .gte('proposed_at', new Date(Math.min(...times) - CLASH_WINDOW_MS).toISOString())
      .lt('proposed_at', new Date(Math.max(...times) + CLASH_WINDOW_MS).toISOString())
    q = group ? q.eq('group_id', group.id) : q.is('group_id', null).eq('created_by', ctx.userId)
    existing = (check(await q.limit(1000), 'check for sessions already booked') as SessionRow[]) ?? []
  }

  const rows: Record<string, unknown>[] = []
  const taken: number[] = []
  for (const w of wanted) {
    const t = w.when.getTime()
    const clash = existing.find(s => s.proposed_at && Math.abs(new Date(s.proposed_at).getTime() - t) < CLASH_WINDOW_MS)
    if (clash) {
      skipped.push({ start: w.input, reason: 'already booked within an hour', existing: sessionView(ctx, clash) })
      continue
    }
    if (taken.some(x => Math.abs(x - t) < CLASH_WINDOW_MS)) {
      skipped.push({ start: w.input, reason: 'repeats another start in this request' })
      continue
    }
    taken.push(t)
    rows.push({
      group_id: group?.id ?? null,
      created_by: ctx.userId,
      title,
      status: 'upcoming',
      proposed_at: w.when.toISOString(),
      session_type: type ?? null,
      visibility,
      location,
      description,
    })
  }

  let booked: SessionRow[] = []
  if (rows.length > 0) {
    booked = (check(await ctx.db.from('sessions').insert(rows).select(SESSION_COLS), 'book the sessions') as SessionRow[]) ?? []
  }
  // Same as the app: whoever books a group session is going to it. The push
  // dispatcher skips self-notifications, so this tells no one.
  const groupBooked = booked.filter(s => s.group_id)
  if (groupBooked.length > 0) {
    const now = ctx.now().toISOString()
    await ctx.db.from('rsvps').upsert(
      groupBooked.map(s => ({ session_id: s.id, user_id: ctx.userId, status: 'going', updated_at: now })),
      { onConflict: 'session_id,user_id' },
    )
  }
  return {
    timezone: ctx.tz,
    group: group?.name ?? null,
    booked: booked.map(s => sessionView(ctx, s)),
    skipped,
  }
}

export async function cancelSession(ctx: Ctx, args: { session_id: string }) {
  const s = check(
    await ctx.db.from('sessions').select(SESSION_COLS).eq('id', args.session_id).eq('created_by', ctx.userId).maybeSingle(),
    'find the session',
  ) as SessionRow | null
  if (!s) throw new UserFacingError('No session you booked has that id. Sessions other people booked cannot be cancelled here.')
  if (s.status !== 'upcoming') throw new UserFacingError(`That session is already ${s.status}.`)
  const updated = check(
    await ctx.db.from('sessions').update({ status: 'cancelled' })
      .eq('id', s.id).eq('created_by', ctx.userId)
      .select(SESSION_COLS).single(),
    'cancel the session',
  ) as SessionRow
  return { cancelled: sessionView(ctx, updated) }
}

// ---------------------------------------------------------------------------
// Supplements (the Supps tab). Home shows the ones in the protocol that are
// scheduled for the day; "taken" is a supplement_logs row for that day.
// ---------------------------------------------------------------------------

interface SupplementRow {
  id: string
  name: string
  dose: string | null
  dose_amount: number | null
  dose_units: string | null
  timing: string | null
  custom_time: string | null
  days_of_week: string | null
  in_protocol: boolean
  stock_quantity: number | null
  start_date: string | null
  created_at: string
}

const SUPP_COLS = 'id,name,dose,dose_amount,dose_units,timing,custom_time,days_of_week,in_protocol,stock_quantity,start_date,created_at'

export interface SupplementView {
  id: string
  name: string
  dose: string | null
  timing: string | null
  in_protocol: boolean
  due_on_date: boolean
  taken: boolean
  stock_left: number | null
}

async function activeSupplements(ctx: Ctx): Promise<SupplementRow[]> {
  return (check(
    await ctx.db.from('supplements').select(SUPP_COLS).eq('user_id', ctx.userId).eq('is_active', true)
      .order('created_at', { ascending: true }),
    'load your supplements',
  ) as SupplementRow[]) ?? []
}

async function supplementLogsOn(ctx: Ctx, date: string): Promise<Map<string, { id: string; taken: boolean }>> {
  const rows = check(
    await ctx.db.from('supplement_logs').select('id,supplement_id,taken').eq('user_id', ctx.userId).eq('taken_at', date),
    'load which supplements are taken',
  ) as { id: string; supplement_id: string; taken: boolean }[]
  return new Map((rows ?? []).map(r => [r.supplement_id, { id: r.id, taken: r.taken === true }]))
}

function supplementView(ctx: Ctx, s: SupplementRow, date: string, logs: Map<string, { taken: boolean }>): SupplementView {
  const amount = s.dose_amount != null ? `${s.dose_amount}${s.dose_units ? ` ${s.dose_units}` : ''}` : null
  return {
    id: s.id,
    name: s.name,
    dose: s.dose || amount,
    timing: s.timing === 'custom' && s.custom_time ? s.custom_time : s.timing,
    in_protocol: s.in_protocol,
    due_on_date: s.in_protocol && isSupplementDue(s, date, ctx.tz),
    taken: logs.get(s.id)?.taken ?? false,
    stock_left: s.stock_quantity,
  }
}

export async function listSupplements(ctx: Ctx, args: { date?: string; all?: boolean }) {
  const date = resolveDate(ctx, args.date)
  const [supps, logs] = await Promise.all([activeSupplements(ctx), supplementLogsOn(ctx, date)])
  const views = supps.map(s => supplementView(ctx, s, date, logs)).filter(v => args.all || v.due_on_date)
  return { date, timezone: ctx.tz, supplements: views }
}

async function resolveSupplement(ctx: Ctx, ref: { supplement_id?: string; name?: string }): Promise<SupplementRow> {
  const supps = await activeSupplements(ctx)
  if (ref.supplement_id) {
    const hit = supps.find(s => s.id === ref.supplement_id)
    if (!hit) throw new UserFacingError('No active supplement with that id. Use list_supplements.')
    return hit
  }
  const wanted = (ref.name ?? '').trim().toLowerCase()
  if (!wanted) throw new UserFacingError('Give either supplement_id or the supplement name.')
  const exact = supps.filter(s => s.name.trim().toLowerCase() === wanted)
  if (exact.length === 1) return exact[0]
  const partial = exact.length > 1 ? exact : supps.filter(s => s.name.toLowerCase().includes(wanted))
  if (partial.length === 1) return partial[0]
  if (partial.length === 0) throw new UserFacingError(`No supplement matches "${ref.name}". Use list_supplements.`)
  throw new UserFacingError(
    `"${ref.name}" matches ${partial.length} supplements: ${partial.map(s => `${s.name} (${s.id})`).join('; ')}. Use supplement_id.`,
  )
}

export async function logSupplement(ctx: Ctx, args: { supplement_id?: string; name?: string; date?: string; taken?: boolean }) {
  const date = resolveDate(ctx, args.date)
  const supp = await resolveSupplement(ctx, args)
  const taken = args.taken !== false
  const existing = (await supplementLogsOn(ctx, date)).get(supp.id)

  if ((existing?.taken ?? false) === taken) {
    return { unchanged: true, supplement: supp.name, date, taken }
  }
  if (existing) {
    check(
      await ctx.db.from('supplement_logs').update({ taken }).eq('id', existing.id).eq('user_id', ctx.userId),
      'update the supplement',
    )
  } else {
    check(
      await ctx.db.from('supplement_logs').insert({ supplement_id: supp.id, user_id: ctx.userId, taken_at: date, taken: true }),
      'log the supplement',
    )
  }
  // Same as the app: taking a dose takes it off the stock count.
  let stockLeft = supp.stock_quantity
  if (taken && supp.stock_quantity != null && supp.stock_quantity > 0) {
    stockLeft = supp.stock_quantity - (supp.dose_amount ?? 1)
    check(
      await ctx.db.from('supplements').update({ stock_quantity: stockLeft }).eq('id', supp.id).eq('user_id', ctx.userId),
      'update the stock count',
    )
  }
  return { supplement: supp.name, date, taken, stock_left: stockLeft }
}

// ---------------------------------------------------------------------------
// Today's plan
// ---------------------------------------------------------------------------

export async function getToday(ctx: Ctx, args: { date?: string }) {
  const date = resolveDate(ctx, args.date)
  const { start, end } = dayBoundsUtc(date, ctx.tz)
  const [tasks, supps, groupIds, sessions, checkin, running] = await Promise.all([
    listTasks(ctx, { date }),
    listSupplements(ctx, { date }),
    myGroupIds(ctx),
    ctx.db.from('sessions').select(SESSION_COLS)
      .neq('status', 'cancelled')
      .gte('proposed_at', start.toISOString())
      .lt('proposed_at', end.toISOString())
      .order('proposed_at', { ascending: true }),
    ctx.db.from('daily_checkins').select('id').eq('user_id', ctx.userId).eq('checkin_date', date).limit(1),
    runningFocus(ctx),
  ])
  const sessionRows = ((check(sessions, "load today's sessions") as SessionRow[]) ?? [])
    .filter(s => s.group_id ? groupIds.has(s.group_id) : s.created_by === ctx.userId)
  const checkinRows = check(checkin, "check today's check-in") as { id: string }[]
  const left = tasks.tasks.filter(t => !t.done)
  return {
    date,
    timezone: ctx.tz,
    summary: `${tasks.tasks.length - left.length} of ${tasks.tasks.length} tasks done` +
      `, ${supps.supplements.filter(s => s.taken).length} of ${supps.supplements.length} supplements taken` +
      `, ${sessionRows.length} session(s) today` +
      (running ? `, focus running: "${running.title}"` : ''),
    tasks_left: left,
    tasks_done: tasks.tasks.filter(t => t.done).map(t => ({ id: t.id, name: t.name })),
    supplements_left: supps.supplements.filter(s => !s.taken),
    supplements_taken: supps.supplements.filter(s => s.taken).map(s => ({ id: s.id, name: s.name })),
    sessions: sessionRows.map(s => sessionView(ctx, s)),
    running_focus: running ? sessionView(ctx, running) : null,
    daily_checkin_done: (checkinRows ?? []).length > 0,
  }
}
