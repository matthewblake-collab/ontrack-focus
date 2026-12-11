import { assertEquals, assertThrows } from 'jsr:@std/assert@1'
import {
  addDays, clockLabel, dayBoundsUtc, isDateString, isHabitDue, isSupplementDue, localDate, parseStart, weekdayOf, zonedToUtc,
} from '../dates.ts'

const SYD = 'Australia/Sydney'

Deno.test('local date follows the Sydney calendar, not UTC', () => {
  assertEquals(localDate(new Date('2026-12-11T13:30:00Z'), SYD), '2026-12-12') // 12:30am Sat in Sydney
  assertEquals(localDate(new Date('2026-12-11T12:30:00Z'), SYD), '2026-12-11') // 11:30pm Fri
})

Deno.test('local wall time converts to UTC across daylight saving', () => {
  assertEquals(zonedToUtc('2026-12-12T09:00', SYD).toISOString(), '2026-12-11T22:00:00.000Z') // AEDT +11
  assertEquals(zonedToUtc('2026-07-01T09:00', SYD).toISOString(), '2026-06-30T23:00:00.000Z') // AEST +10
  assertEquals(zonedToUtc('2026-04-05T12:00', SYD).toISOString(), '2026-04-05T02:00:00.000Z') // day DST ends
  assertEquals(zonedToUtc('2026-12-12T09:00', 'UTC').toISOString(), '2026-12-12T09:00:00.000Z')
})

Deno.test('day bounds cover one local day', () => {
  const { start, end } = dayBoundsUtc('2026-12-12', SYD)
  assertEquals(start.toISOString(), '2026-12-11T13:00:00.000Z')
  assertEquals(end.toISOString(), '2026-12-12T13:00:00.000Z')
})

Deno.test('start times: offsets kept, bare times read in the zone, junk refused', () => {
  assertEquals(parseStart('2026-12-12T09:00:00+10:00', SYD).toISOString(), '2026-12-11T23:00:00.000Z')
  assertEquals(parseStart('2026-12-12T09:00Z', SYD).toISOString(), '2026-12-12T09:00:00.000Z')
  assertEquals(parseStart('2026-12-12 09:30', SYD).toISOString(), '2026-12-11T22:30:00.000Z')
  assertThrows(() => parseStart('tomorrow morning', SYD))
})

Deno.test('small helpers', () => {
  assertEquals(weekdayOf('2026-12-12'), 'Sat')
  assertEquals(addDays('2026-12-31', 1), '2027-01-01')
  assertEquals(isDateString('2026-02-30'), false)
  assertEquals(isDateString('2026-02-28'), true)
  assertEquals(clockLabel(new Date('2026-12-11T22:05:00Z'), SYD), '9:05am')
  assertEquals(clockLabel(new Date('2026-12-12T01:00:00Z'), SYD), '12:00pm')
})

Deno.test('habit due rules match the app Home screen', () => {
  const base = { days_of_week: null, target_date: null, is_archived: false }
  assertEquals(isHabitDue({ ...base, frequency: 'daily' }, '2026-12-12'), true)
  assertEquals(isHabitDue({ ...base, frequency: 'weekly' }, '2026-12-12'), true)
  assertEquals(isHabitDue({ ...base, frequency: 'specific_days', days_of_week: 'Mon,Wed,Fri' }, '2026-12-12'), false)
  assertEquals(isHabitDue({ ...base, frequency: 'specific_days', days_of_week: 'Sat,Sun' }, '2026-12-12'), true)
  assertEquals(isHabitDue({ ...base, frequency: 'once', target_date: '2026-12-12' }, '2026-12-12'), true)
  assertEquals(isHabitDue({ ...base, frequency: 'once', target_date: '2026-12-13' }, '2026-12-12'), false)
  assertEquals(isHabitDue({ ...base, frequency: 'daily', is_archived: true }, '2026-12-12'), false)
})

Deno.test('supplement due rules match the app Supps tab', () => {
  const base = { start_date: null as string | null, created_at: '2026-12-01T03:00:00Z' }
  const due = (days: string, date: string, extra: Partial<typeof base> = {}) =>
    isSupplementDue({ ...base, ...extra, days_of_week: days }, date, 'Australia/Sydney')
  assertEquals(due('everyday', '2026-12-12'), true)
  assertEquals(due('', '2026-12-12'), true)
  assertEquals(due('7', '2026-12-12'), true) // 7 = Saturday
  assertEquals(due('1,2', '2026-12-12'), false)
  // 2026-12-12T00:30Z is the 12th in Sydney; 2026-12-11T12:00Z is 11pm on the 11th.
  assertEquals(due('custom|1797035400', '2026-12-12'), true)
  assertEquals(due('custom|1796990400', '2026-12-12'), false)
  assertEquals(due('weekly|1798675200', '2026-12-15', { start_date: '2026-12-01' }), true)
  assertEquals(due('weekly|1798675200', '2026-12-14', { start_date: '2026-12-01' }), false)
  assertEquals(due('fortnightly|1798675200', '2026-12-15', { start_date: '2026-12-01' }), true)
  assertEquals(due('fortnightly|1798675200', '2026-12-08', { start_date: '2026-12-01' }), false)
  assertEquals(due('weekly|1796990400', '2026-12-15', { start_date: '2026-12-01' }), false) // ended
  assertEquals(due('monthly|1830000000', '2027-01-01', { start_date: '2026-12-01' }), true)
  assertEquals(due('monthly|1830000000', '2027-01-02', { start_date: '2026-12-01' }), false)
  assertEquals(due('once', '2026-12-01'), true) // created 2pm on the 1st, Sydney
  assertEquals(due('once', '2026-12-02'), false)
})
