import assert from 'node:assert/strict'
import test from 'node:test'
import { endpoint, priceDraft, rates, matches } from './src/forms'
import { call, chartLabel, clock, duration, navigate } from './src/host'

test('host receives the same actions over WebKit and a desktop port', async () => {
  const port = { postMessage: async (message: unknown) => message }
  for (const bridge of [{ webkit: { messageHandlers: { focusEcho: port } } }, { focusEchoHost: port }]) {
    globalThis.window = bridge
    assert.deepEqual(await navigate('工作记录', 'session'), {
      action: 'navigate',
      page: '工作记录',
      id: 'session',
    })
    assert.deepEqual(await call('start', { minutes: '37' }), { action: 'start', minutes: '37' })
  }
  globalThis.window = {}
  await assert.rejects(call('ready'), /无法连接/)
})

test('timer keeps total minutes and pads seconds', () => {
  assert.equal(clock(3600), '60:00')
  assert.equal(clock(29 * 60 + 1), '29:01')
  assert.equal(clock(0), '00:00')
})

test('endpoint preview accepts base and full URLs and rejects unsafe or incompatible targets', () => {
  const base = { api: 'Responses', address: 'https://example.org' }
  assert.equal(endpoint(base), 'https://example.org/v1/responses')
  assert.equal(
    endpoint({ ...base, address: 'http://localhost:4321/api/responses/' }),
    'http://localhost:4321/api/responses',
  )
  for (const address of [
    'http://example.org',
    'https://example.org/v1/chat/completions',
    'https://example.org?key=abc',
    'https://example.org/#fragment',
  ]) {
    assert.equal(endpoint({ ...base, address }), '')
  }
})

test('prices preserve explicit zeroes, optional rates and separate write periods', () => {
  const draft = priceDraft({ input: 1.25, output: 0, shortWrite: 2, longWrite: 3 })
  assert.deepEqual(rates(draft), { input: 1.25, output: 0, cached: undefined, shortWrite: 2, longWrite: 3 })
  assert.deepEqual(rates({ ...draft, split: false, write: '0' }), {
    input: 1.25,
    output: 0,
    cached: undefined,
    write: 0,
  })
  for (const input of ['', '-2', '7abcd', '1,23.4', 'NaN', '0.0.9']) {
    assert.throws(() => rates({ ...draft, input }))
  }
})

test('application search matches localized name, filename or bundle ID', () => {
  const app = { name: '邮件', bundle: 'com.example.Mail', filename: 'Client.app' }
  for (const q of ['邮', 'EXAMPLE', 'client', ' mail ']) assert.equal(matches(app, q), true)
  assert.equal(matches(app, 'unrelated'), false)
})

test('day labels and timeline agree for partial minutes', () => {
  assert.equal(chartLabel(0), '')
  assert.equal(chartLabel(59), '59 秒')
  assert.equal(chartLabel(60), '1 分')
  assert.equal(chartLabel(299), '4 分')
  assert.equal(duration(299), '4 分钟')
  assert.equal(chartLabel(3601), '60 分')
})

import { dateRange, adherence } from './src/range'

test('growth dates include today and clamp at leap months', () => {
  assert.deepEqual(dateRange(6, new Date(2026, 5, 30)), { from: '2026-01-01', through: '2026-06-30' })
  assert.deepEqual(dateRange(1, new Date(2024, 2, 29)), { from: '2024-02-29', through: '2024-03-29' })
  assert.deepEqual(dateRange(0, new Date(2025, 0, 4)), { from: '2024-12-29', through: '2025-01-04' })
})

test('adherence uses only resolved checks', () => {
  assert.equal(adherence({ kept: 0, missed: 0, unknown: 10, name: '习惯' }), '待确认')
  assert.equal(adherence({ kept: 1, missed: 3, unknown: 15, name: '习惯' }), '25%')
})

import { goalLines } from './src/forms'

test('goals split on newlines only and ignore blank rows', () => {
  assert.deepEqual(goalLines(' 录视频 \r\n\n 试用产品 \n找书、看书 '), ['录视频', '试用产品', '找书、看书'])
  assert.deepEqual(goalLines(' \n \r\n'), [])
})

import { filterRules, selectedRules, tagChoices } from './src/forms'

test('filtering by tag preserves rule order and distinguishes untagged rules', () => {
  const prefs = {
    rules: ['先计划', '核对引用', '跑测试', '记录下一步', 'constructor'],
    ruleTags: { 先计划: ['vibecoding', '写作'], 核对引用: ['写作'], 跑测试: ['vibecoding'], 过时: ['旧标签'] },
  }
  assert.deepEqual(tagChoices(prefs), ['vibecoding', '写作'])
  assert.deepEqual(filterRules(prefs, 'vibecoding'), ['先计划', '跑测试'])
  assert.deepEqual(filterRules(prefs, '写作'), ['先计划', '核对引用'])
  assert.deepEqual(filterRules(prefs, ''), ['记录下一步', 'constructor'])
  assert.deepEqual(filterRules(prefs, null), prefs.rules)
  assert.deepEqual(filterRules({ rules: ['旧原则'] }, ''), ['旧原则'])
  assert.deepEqual(selectedRules(prefs, []), [])
  assert.deepEqual(selectedRules(prefs, ['跑测试', '过时', '先计划', '先计划']), ['先计划', '跑测试'])
})


import { compare, difference, perfectPeriods } from './src/statistics'
const entry = (y: number, m: number, d: number, spent = 60) =>
  ({ start: +new Date(y, m - 1, d, 9, 45), spent, completed: true })

test('a partial week starts on Monday and compares only through the same weekday', () => {
  const w = compare([entry(2026, 1, 1, 120), entry(2025, 12, 25), entry(2025, 12, 26)],
    '周', 0, new Date(2026, 0, 1))
  assert.equal(w.range, '2025-12-29 至 2026-01-01')
  assert.equal(w.priorRange, '2025-12-22 至 2025-12-25')
  assert.equal(w.previous, 60)
  assert.equal(w.average, 30)
  assert.equal(w.bins[3].time, 120)
  assert.equal(w.bins.length, 7)
  assert.equal(w.prior, '上周同期')
  assert.equal(difference(w.seconds, w.previous), '增加 100%')
})

test('period summaries describe the direction and avoid undefined or rounded-to-zero changes', () => {
  assert.equal(difference(4, 0), '')
  assert.equal(difference(4, 4), '持平')
  assert.equal(difference(1, 3), '减少 66.7%')
  assert.equal(difference(0, 60), '减少 100%')
  assert.equal(difference(3601, 3600), '增加不足 0.1%')
  assert.equal(difference(3599, 3600), '减少不足 0.1%')
})

test('prior records only affect the summary and never add bars to the selected period', () => {
  const today = new Date(2026, 2, 1)
  const feb = compare([entry(2026, 1, 31, 90)], '月', -1, today)
  assert.equal(feb.previous, 90)
  assert.equal(feb.bins.length, 28)
  assert.equal(feb.bins.at(-1)?.label, '28日')
  assert.ok(feb.bins.every(b => b.time === 0 && b.count === 0 && !('previous' in b)))
  assert.equal(feb.values.length, 0)
  assert.equal(feb.active, 0)
})

test('unequal months include all prior days for a full period, and clamp partial periods', () => {
  const rows = [entry(2024, 2, 29), entry(2024, 1, 31, 90), entry(2024, 1, 30, 30)]
  const feb = compare(rows, '月', -1, new Date(2024, 2, 30))
  assert.equal(feb.days, 29)
  assert.equal(feb.bins.length, 29)
  assert.equal(feb.bins[28].time, 60)
  assert.equal(difference(feb.seconds, feb.previous), '减少 50%')
  assert.equal(feb.previous, 120)
  const mar = compare(rows, '月', 0, new Date(2024, 2, 30))
  assert.equal(mar.previous, 60)
  assert.equal(mar.prior, '上月同期')
  assert.equal(mar.priorRange, '2024-02-01 至 2024-02-29')
})

test('year comparisons respect leap days and total view groups by year', () => {
  const rows = [entry(2024, 2, 29), entry(2024, 2, 29), entry(2023, 2, 28), entry(2023, 3, 1)]
  const today = new Date(2024, 1, 29)
  const year = compare(rows, '年', 0, today)
  assert.equal(year.priorRange, '2023-01-01 至 2023-02-28')
  assert.equal(year.active, 1)
  assert.equal(year.bins.length, 12)
  assert.equal(year.prior, '去年同期')
  assert.equal(year.previous, 60)
  assert.equal(year.bins[1].time, 120)
  assert.equal(year.days, 60)
  const overall = compare(rows, '总览', 0, today)
  assert.deepEqual(overall.bins.map(b => b.time), [120, 120])
  assert.equal(compare([], '总览', 0, today).average, 0)
})

test('perfect weeks and months require distinct completed calendar days', () => {
  const dates = Array.from({ length: 29 }, (_, i) => +new Date(2024, 1, i + 1, 10))
  assert.deepEqual(perfectPeriods([...dates, dates[0]]), {
    weeks: ['2024-02-19', '2024-02-12', '2024-02-05'], months: ['2024-02']
  })
  assert.deepEqual(perfectPeriods([...dates.slice(0, -1), dates[0]]).months, [])
  assert.deepEqual(perfectPeriods(Array(7).fill(dates[0])).weeks, [])
})
