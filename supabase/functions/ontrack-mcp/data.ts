// OnTrack reads and writes for the connector.
//
// Every call goes through a Supabase client that carries the signed-in
// user's own access token, so Postgres row level security decides what
// is visible. The explicit user filters below are a second fence, not
// the only one. No service role key is used anywhere in this function.

import type { SupabaseClient } from '@supabase/supabase-js'
import {
  addDays, clockLabel, dayBoundsUtc, isDateString, isHabitDue, localDate,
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
  groups?: { name: string } | null
}

const HABIT_COLS = 'id,name,frequency,days_of_week,target_count,target_date,group_id,created_by,is_archived'
const SESSION_COLS = 'id,title,description,proposed_at,status,group_id,created_by,session_type,groups(name)'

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
  group: string | null
  running: boolean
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
    group: s.groups?.name ?? null,
    running: isRunning(s),
    notes: s.description,
  }
}

export async function listSessions(ctx: Ctx, args: { days?: number; include_group?: boolean }) {
  const days = Math.min(Math.max(args.days ?? 7, 1), 60)
  const now = ctx.now()
  const today = localDate(now, ctx.tz)
  const start = dayBoundsUtc(today, ctx.tz).start
  const end = dayBoundsUtc(addDays(today, days - 1), ctx.tz).end
  let q = ctx.db.from('sessions').select(SESSION_COLS)
    .neq('status', 'cancelled')
    .gte('proposed_at', start.toISOString())
    .lt('proposed_at', end.toISOString())
  if (args.include_group === false) q = q.is('group_id', null).eq('created_by', ctx.userId)
  const rows = check(await q.order('proposed_at', { ascending: true }).limit(100), 'load your sessions') as SessionRow[]
  return { from: today, days, timezone: ctx.tz, sessions: (rows ?? []).map(s => sessionView(ctx, s)) }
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

export async function scheduleFocus(ctx: Ctx, args: { start: string; title?: string; minutes?: number }) {
  const minutes = checkMinutes(args.minutes)
  let when: Date
  try {
    when = parseStart(args.start, ctx.tz)
  } catch (e) {
    throw new UserFacingError((e as Error).message)
  }
  if (isNaN(when.getTime())) throw new UserFacingError(`Could not read the time "${args.start}".`)
  const now = ctx.now().getTime()
  if (when.getTime() < now - 5 * 60_000) throw new UserFacingError('That time has already passed. Use start_focus to start now.')
  if (when.getTime() > now + 366 * 86_400_000) throw new UserFacingError('Sessions can be scheduled up to a year ahead.')

  const inserted = check(
    await ctx.db.from('sessions').insert({
      group_id: null,
      created_by: ctx.userId,
      title: cleanTitle(args.title, 'Focus'),
      status: 'upcoming',
      proposed_at: when.toISOString(),
      session_type: FOCUS_TYPE,
      visibility: 'private',
      description: minutes ? `Planned focus, ${minutes} min` : null,
    }).select(SESSION_COLS).single(),
    'schedule the session',
  ) as SessionRow
  return { scheduled: sessionView(ctx, inserted) }
}

export async function cancelSession(ctx: Ctx, args: { session_id: string }) {
  const s = await ownPersonalSession(ctx, args.session_id)
  if (s.status !== 'upcoming') throw new UserFacingError(`That session is already ${s.status}.`)
  const updated = check(
    await ctx.db.from('sessions').update({ status: 'cancelled' })
      .eq('id', s.id).eq('created_by', ctx.userId).is('group_id', null)
      .select(SESSION_COLS).single(),
    'cancel the session',
  ) as SessionRow
  return { cancelled: sessionView(ctx, updated) }
}

// ---------------------------------------------------------------------------
// Today's plan
// ---------------------------------------------------------------------------

export async function getToday(ctx: Ctx, args: { date?: string }) {
  const date = resolveDate(ctx, args.date)
  const { start, end } = dayBoundsUtc(date, ctx.tz)
  const [tasks, sessions, checkin, running] = await Promise.all([
    listTasks(ctx, { date }),
    ctx.db.from('sessions').select(SESSION_COLS)
      .neq('status', 'cancelled')
      .gte('proposed_at', start.toISOString())
      .lt('proposed_at', end.toISOString())
      .order('proposed_at', { ascending: true }),
    ctx.db.from('daily_checkins').select('id').eq('user_id', ctx.userId).eq('checkin_date', date).limit(1),
    runningFocus(ctx),
  ])
  const sessionRows = check(sessions, "load today's sessions") as SessionRow[]
  const checkinRows = check(checkin, "check today's check-in") as { id: string }[]
  const left = tasks.tasks.filter(t => !t.done)
  return {
    date,
    timezone: ctx.tz,
    summary: `${tasks.tasks.length - left.length} of ${tasks.tasks.length} tasks done` +
      `, ${(sessionRows ?? []).length} session(s) today` +
      (running ? `, focus running: "${running.title}"` : ''),
    tasks_left: left,
    tasks_done: tasks.tasks.filter(t => t.done).map(t => ({ id: t.id, name: t.name })),
    sessions: (sessionRows ?? []).map(s => sessionView(ctx, s)),
    running_focus: running ? sessionView(ctx, running) : null,
    daily_checkin_done: (checkinRows ?? []).length > 0,
  }
}
