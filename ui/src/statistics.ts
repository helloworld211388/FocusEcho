import { localDay } from './range'

export const scales = ['周', '月', '年', '总览'] as const
export type Scale = typeof scales[number]
export type Period = { scale: Scale; offset: number; bucket: number | null }

type Item = { start: number; spent: number; completed: boolean }
const date = (y: number, m: number, d = 1) => new Date(y, m, d)
const serial = (d: Date) => Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 86400000
const add = (d: Date, days: number) => date(d.getFullYear(), d.getMonth(), d.getDate() + days)
const md = (d: Date) => (d.getMonth() + 1) + '月' + d.getDate() + '日'
const earlier = (a: Date, b: Date) => a < b ? a : b

// Count calendar dates, including days with no sessions. Never divide a local
// time interval by 24 hours -- a DST transition can change that interval.
export function compare<T extends Item>(items: T[], scale: Scale, offset: number, today = new Date()) {
  const y = today.getFullYear(), m = today.getMonth()
  const now = date(y, m, today.getDate())
  const first = items.reduce((d, item) => earlier(d, new Date(item.start)), now)
  const week = add(now, -((now.getDay() + 6) % 7))
  function start(n: number) {
    if (scale === '周') return add(week, n * 7)
    if (scale === '月') return date(y, m + n)
    if (scale === '年') return date(y + n, 0)
    return date(first.getFullYear(), first.getMonth(), first.getDate())
  }
  const from = start(offset), before = start(offset - 1)
  const end = scale === '总览' ? now : add(start(offset + 1), -1)
  const through = earlier(end, now)
  const partial = through < end
  const throughDay = through.getDate()
  // For an unfinished year align by month/day (including Feb 29), not by ordinal day.
  let previousEnd = add(from, -1)
  if (partial) {
    if (scale === '年') {
      const prevYear = before.getFullYear()
      previousEnd = earlier(date(prevYear, m, throughDay), date(prevYear, m + 1, 0))
    } else previousEnd = earlier(previousEnd, add(before, serial(through) - serial(from)))
  }

  const total = scale === '总览'
  const days = serial(through) - serial(from) + 1
  const bucketCount = scale === '周' ? 7 : scale === '月' ? Math.max(end.getDate(), previousEnd.getDate()) :
    scale === '年' ? 12 : y - first.getFullYear() + 1
  const current = (d: Date) => scale === '年' ? d.getMonth() :
    total ? d.getFullYear() - first.getFullYear() : scale === '月' ? d.getDate() - 1 : (d.getDay() + 6) % 7
  const bins = Array.from({ length: bucketCount }, (_, i) => {
    const day = add(from, i)
    const label = scale === '周' ? '周' + '一二三四五六日'[i] : scale === '月' ? (i + 1) + '日' :
      scale === '年' ? (i + 1) + '月' : (first.getFullYear() + i) + '年'
    return {
      label, full: scale === '周' ? md(day) + ' ' + label : label,
      time: 0, previous: 0, count: 0, date: day.getDate(),
      future: i > current(through),
    }
  })
  const values: { item: T; bucket: number }[] = []
  const active = new Set<number>()
  const until = add(through, 1).getTime(), priorUntil = add(previousEnd, 1).getTime()
  let seconds = 0, previous = 0, completed = 0, priorCount = 0
  for (const item of items) {
    if (item.start < before.getTime() || item.start >= until) continue
    const d = new Date(item.start)
    const bucket = current(d)
    if (d >= from) {
      values.push({ item, bucket })
      active.add(serial(d))
      if (item.completed) completed++
      seconds += item.spent
      bins[bucket].time += item.spent
      bins[bucket].count++
    } else if (!total && item.start < priorUntil) {
      previous += item.spent
      priorCount++
      bins[bucket].previous += item.spent
    }
  }
  const year = from.getFullYear()
  const label = scale === '周' ?
    ((offset || year !== y ? year + '年' : '本周 · ') + md(from) + ' – ' +
      (end.getFullYear() === year ? '' : end.getFullYear() + '年') + md(end)) :
    scale === '月' ? year + '年' + (from.getMonth() + 1) + '月' : scale === '年' ? year + '年' : '全部记录'
  const prior = (scale === '年' ? (offset ? '上一年' : '去年') : '上' + scale) + (partial ? '同期' : '')
  const peak = bins.reduce((best, bin, i) => bin.time > bins[best].time ? i : best, 0)
  return { label, days, prior, seconds, previous, completed, bins, values, active: active.size,
    priorCount, average: Math.floor(seconds / days), peak, total,
    range: localDay(from) + ' 至 ' + localDay(through),
    priorRange: localDay(before) + ' 至 ' + localDay(previousEnd) }
}

export function difference(value: number, prior: number) {
  if (!prior) return ''
  if (value === prior) return '持平'
  const percent = Math.abs(value - prior) / prior * 100
  return (value > prior ? '↑ ' : '↓ ') + (percent < 0.1 ? '<0.1' : Number(percent.toFixed(1))) + '%'
}

export function perfectPeriods(stamps: number[]) {
  const weeks = new Map<string, number>(), months = new Map<string, number>()
  const unique = new Set<string>()
  for (const ms of stamps) {
    const d = new Date(ms), key = localDay(d)
    if (unique.has(key)) continue
    unique.add(key)
    const monday = localDay(add(d, -((d.getDay() + 6) % 7)))
    weeks.set(monday, (weeks.get(monday) || 0) + 1)
    const month = key.slice(0, 7)
    months.set(month, (months.get(month) || 0) + 1)
  }
  return {
    weeks: [...weeks].filter(([, count]) => count === 7).map(([w]) => w).sort().reverse(),
    months: [...months].filter(([key, count]) => {
      const [y, m] = key.split('-').map(Number)
      return count === date(y, m, 0).getDate()
    }).map(([m]) => m).sort().reverse(),
  }
}
