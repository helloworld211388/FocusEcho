import type { RuleHistory } from './host'

export function localDay(d: Date) {
  return [
    d.getFullYear(),
    String(d.getMonth() + 1).padStart(2, '0'),
    String(d.getDate()).padStart(2, '0'),
  ].join('-')
}

export function dateRange(months: number, today = new Date()) {
  const next = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1)
  const year = next.getFullYear(),
    month = next.getMonth() - months
  const from = months
    ? new Date(year, month, Math.min(next.getDate(), new Date(year, month + 1, 0).getDate()))
    : new Date(year, month, next.getDate() - 7)
  return { from: localDay(from), through: localDay(today) }
}

export function adherence(r: RuleHistory) {
  const known = r.kept + r.missed
  return known ? Math.round((100 * r.kept) / known) + '%' : '待确认'
}
