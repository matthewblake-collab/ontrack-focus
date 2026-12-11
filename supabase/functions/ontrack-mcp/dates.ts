// Date and time helpers for the OnTrack connector.
//
// The edge function runs in UTC, but OnTrack stores "which day" as the
// phone's local calendar date (habit_logs.logged_date is a plain
// YYYY-MM-DD). Everything here works from an IANA time zone so the
// connector agrees with the app about what "today" is.

export const DEFAULT_TZ = 'Australia/Sydney'

const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const
export type Weekday = typeof WEEKDAYS[number]
export const WEEKDAY_NAMES: readonly string[] = WEEKDAYS

export function isValidTimeZone(tz: string): boolean {
  try {
    new Intl.DateTimeFormat('en-AU', { timeZone: tz })
    return true
  } catch {
    return false
  }
}

export function isDateString(s: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) return false
  const [y, m, d] = s.split('-').map(Number)
  const dt = new Date(Date.UTC(y, m - 1, d))
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d
}

interface WallClock { year: number; month: number; day: number; hour: number; minute: number; second: number }

function wallClock(instant: Date, tz: string): WallClock {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: tz,
    hourCycle: 'h23',
    year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit',
  }).formatToParts(instant)
  const get = (t: string) => Number(parts.find(p => p.type === t)?.value ?? '0')
  return { year: get('year'), month: get('month'), day: get('day'), hour: get('hour'), minute: get('minute'), second: get('second') }
}

/** Milliseconds the zone is ahead of UTC at this instant (Sydney summer = +11h). */
function offsetMs(instant: Date, tz: string): number {
  const w = wallClock(instant, tz)
  const asUtc = Date.UTC(w.year, w.month - 1, w.day, w.hour, w.minute, w.second)
  return asUtc - Math.floor(instant.getTime() / 1000) * 1000
}

/** The local calendar date (YYYY-MM-DD) of an instant in a zone. */
export function localDate(instant: Date, tz: string): string {
  const w = wallClock(instant, tz)
  return `${w.year}-${pad(w.month)}-${pad(w.day)}`
}

/** Weekday abbreviation the app stores in habits.days_of_week ("Mon", "Tue", ...). */
export function weekdayOf(dateStr: string): Weekday {
  const [y, m, d] = dateStr.split('-').map(Number)
  return WEEKDAYS[new Date(Date.UTC(y, m - 1, d)).getUTCDay()]
}

export function addDays(dateStr: string, days: number): string {
  const [y, m, d] = dateStr.split('-').map(Number)
  const dt = new Date(Date.UTC(y, m - 1, d + days))
  return `${dt.getUTCFullYear()}-${pad(dt.getUTCMonth() + 1)}-${pad(dt.getUTCDate())}`
}

/**
 * Converts a local wall-clock time in a zone to the UTC instant.
 * Accepts "YYYY-MM-DDTHH:mm" (or with :ss). A time that falls in the
 * spring-forward gap moves forward by the gap, like a phone clock does.
 */
export function zonedToUtc(local: string, tz: string): Date {
  const m = /^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2}))?$/.exec(local)
  if (!m) throw new Error(`Expected a local time like 2026-12-12T09:00, got "${local}"`)
  const [, y, mo, d, h, mi, s] = m
  const guess = Date.UTC(+y, +mo - 1, +d, +h, +mi, s ? +s : 0)
  let result = guess - offsetMs(new Date(guess), tz)
  // Second pass settles times near a daylight-saving change.
  result = guess - offsetMs(new Date(result), tz)
  return new Date(result)
}

/** UTC instants for the start of a local day and the start of the next one. */
export function dayBoundsUtc(dateStr: string, tz: string): { start: Date; end: Date } {
  return {
    start: zonedToUtc(`${dateStr}T00:00`, tz),
    end: zonedToUtc(`${addDays(dateStr, 1)}T00:00`, tz),
  }
}

/**
 * Parses a start time from a tool call. An ISO string with Z or an offset
 * is taken as is; a bare local time is read in the user's zone.
 */
export function parseStart(input: string, tz: string): Date {
  const trimmed = input.trim()
  if (/[zZ]$|[+-]\d{2}:?\d{2}$/.test(trimmed)) {
    const d = new Date(trimmed)
    if (isNaN(d.getTime())) throw new Error(`Could not read the time "${input}"`)
    return d
  }
  return zonedToUtc(trimmed, tz)
}

/** "9:05am" in the user's zone, for text written into session descriptions. */
export function clockLabel(instant: Date, tz: string): string {
  const w = wallClock(instant, tz)
  const h12 = w.hour % 12 === 0 ? 12 : w.hour % 12
  return `${h12}:${pad(w.minute)}${w.hour < 12 ? 'am' : 'pm'}`
}

/** "2026-12-12 9:05am" in the user's zone, for tool output. */
export function localLabel(instant: Date, tz: string): string {
  return `${localDate(instant, tz)} ${clockLabel(instant, tz)}`
}

function pad(n: number): string {
  return String(n).padStart(2, '0')
}

// ---------------------------------------------------------------------------
// Habit schedule. Mirrors HabitViewModel.habitsForDate in the iOS app so the
// connector and the Home screen agree on what is due.
// ---------------------------------------------------------------------------

export interface HabitScheduleFields {
  frequency: string
  days_of_week: string | null
  target_date: string | null
  is_archived: boolean
}

export function isHabitDue(h: HabitScheduleFields, dateStr: string): boolean {
  if (h.is_archived) return false
  if (h.frequency === 'once') return h.target_date === dateStr
  switch (h.frequency) {
    case 'specific_days': {
      const days = (h.days_of_week ?? '').split(',').map(s => s.trim())
      return days.includes(weekdayOf(dateStr))
    }
    // daily, weekly, monthly, and anything unknown show every day in the app.
    default:
      return true
  }
}

export function scheduleLabel(h: HabitScheduleFields): string {
  switch (h.frequency) {
    case 'once': return h.target_date ? `Once on ${h.target_date}` : 'Once'
    case 'specific_days': return h.days_of_week ? `On ${h.days_of_week.split(',').join(', ')}` : 'Specific days'
    case 'weekly': return 'Weekly target'
    case 'monthly': return 'Monthly target'
    default: return 'Every day'
  }
}

// ---------------------------------------------------------------------------
// Supplement schedule, mirroring Supplement.isScheduled in the iOS app.
// days_of_week formats:
//   "everyday" or ""          every day
//   "1,2,3"                   weekdays, 1 = Sun ... 7 = Sat
//   "custom|<ts>,<ts>"        Unix timestamps; due on those local days
//   "weekly|<endTs>"          every 7 days from the anchor until endTs
//   "fortnightly|<endTs>"     every 14 days from the anchor until endTs
//   "monthly|<endTs>"         same day of month as the anchor until endTs
//   "once"                    the anchor day only
// The anchor is start_date (YYYY-MM-DD) if set, else the local day it was created.
// ---------------------------------------------------------------------------

export interface SupplementScheduleFields {
  days_of_week: string | null
  start_date: string | null
  created_at: string
}

function dayDiff(from: string, to: string): number {
  return Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000)
}

export function isSupplementDue(s: SupplementScheduleFields, dateStr: string, tz: string): boolean {
  const days = (s.days_of_week ?? '').trim()
  if (days === '' || days === 'everyday') return true
  if (days.startsWith('custom|')) {
    return days.slice(7).split(',').some(chunk => {
      const ts = Number(chunk)
      return Number.isFinite(ts) && chunk.trim() !== '' && localDate(new Date(ts * 1000), tz) === dateStr
    })
  }
  const anchor = s.start_date && isDateString(s.start_date) ? s.start_date : localDate(new Date(s.created_at), tz)
  const ruled = /^(weekly|fortnightly|monthly)\|(.+)$/.exec(days)
  if (ruled) {
    const endTs = Number(ruled[2])
    if (!Number.isFinite(endTs)) return false
    const end = localDate(new Date(endTs * 1000), tz)
    if (dateStr < anchor || dateStr > end) return false
    if (ruled[1] === 'monthly') return dateStr.slice(8) === anchor.slice(8)
    return dayDiff(anchor, dateStr) % (ruled[1] === 'weekly' ? 7 : 14) === 0
  }
  if (days === 'once') return dateStr === anchor
  const weekday = String(WEEKDAYS.indexOf(weekdayOf(dateStr)) + 1)
  return days.split(',').some(d => d.trim() === weekday)
}
