import { useState } from 'react'
import { Button, Modal, TextInput } from '@mantine/core'
import { ArrowUp, ChevronRight, Sparkles } from 'lucide-react'
import { call, duration, navigate, Snapshot } from './host'
import { dateRange, adherence, localDay } from './range'

const periods = [
  ['近一周', 0],
  ['近一月', 1],
  ['近三月', 3],
  ['近半年', 6],
  ['近一年', 12],
] as const

export function Growth({ s }: { s: Snapshot }) {
  const g = s.growth!
  const [range, setRange] = useState<{ from: string; through: string }>()
  const [question, setQuestion] = useState('')
  const [month, selectMonth] = useState('')
  const [limit, show] = useState(12)
  const pending = s.growthWaiting
  const selected = periods.find(([, n]) => dateRange(n).from === g.from && dateRange(n).through === g.through)
  const items = g.entries.filter((e) => e.date.startsWith(month)).reverse()
  const peak = Math.max(1, ...g.months.map((m) => m.total))

  function change(dates: { from: string; through: string }) {
    call('growthRange', dates)
    selectMonth('')
    show(12)
    setRange(undefined)
    setQuestion('')
  }
  function ask() {
    if (pending) return
    call('askGrowth', { question })
    setQuestion('')
  }
  return (
    <div className="growth">
      <header>
        <h1>成长报告</h1>
        <button className="link" style={{ marginLeft: 'auto' }} onClick={() => navigate('工作记录')}>
          周、月、年对比 <ChevronRight size={14} />
        </button>
        <select
          disabled={pending}
          aria-label="报告时段"
          value={selected?.[1] ?? 'range'}
          onChange={(e) =>
            e.target.value === 'range'
              ? setRange({ from: g.from, through: g.through })
              : change(dateRange(Number(e.target.value)))
          }
        >
          {periods.map(([label, n]) => (
            <option value={n} key={n}>
              {label}
            </option>
          ))}
          <option value="range">自定义日期</option>
        </select>
      </header>
      <button
        className="link rangeDates"
        disabled={pending}
        onClick={() => setRange({ from: g.from, through: g.through })}
      >
        {g.from}　–　{g.through} <ChevronRight size={14} />
      </button>
      {!g.entries.length ? (
        <div className="empty">这段时间还没有工作记录，试试其他日期。</div>
      ) : (
        <>
          <div className="periods growthStats">
            <div>
              <small>累计计时</small>
              <strong>{duration(g.total)}</strong>
            </div>
            <div>
              <small>有记录的天数</small>
              <strong>{g.days} 天</strong>
            </div>
            <div>
              <small>到时 / 提前结束</small>
              <strong>
                {g.completed} 次 / {g.entries.length - g.completed} 次
              </strong>
            </div>
          </div>
          <section className="block">
            <h2>每月变化</h2>
            <div className="monthRow hint">
              <span>月份</span>
              <span>专注计时</span>
              <span>提前结束 / 总数</span>
              <span>应用切换</span>
            </div>
            {g.months.map((m) => (
              <button
                key={m.name}
                className={'monthRow ' + (month === m.name ? 'selected' : '')}
                disabled={!m.count}
                onClick={() => {
                  selectMonth(month === m.name ? '' : m.name)
                  show(12)
                }}
              >
                <b>{m.name}</b>
                <span className="monthBar">
                  <i style={{ width: (100 * m.total) / peak + '%' }} />
                  {duration(m.total)}
                </span>
                <span>
                  {m.count - m.completed} / {m.count}
                </span>
                <span>
                  {m.observed ? m.switches + ' 次' : '—'}
                  {m.observed > 0 && m.observed < m.count && <small>覆盖 {m.observed} 次专注</small>}
                </span>
              </button>
            ))}
            <small>只统计所选日期内开始的专注。切换应用可能是正常协作，旧记录缺少切换数据时显示「—」。</small>
          </section>
          <section className="block">
            <div className="bar">
              <h2>习惯坚持</h2>
              <small>待确认不计入遵守率</small>
            </div>
            {!g.rules.length && (
              <button className="link" onClick={() => navigate('我的原则')}>
                写下想坚持的原则
              </button>
            )}
            {g.rules.map((rule) => (
              <details key={rule.name} className="habit">
                <summary>
                  <strong>{adherence(rule)}</strong>
                  {rule.name}
                </summary>
                <small>
                  做到 {rule.kept} 次 · 没做到 {rule.missed} 次 · 待确认 {rule.unknown} 次
                </small>
                {g.months.map((m) => {
                  const r = m.rules[rule.name]
                  return (
                    r && (
                      <div className="bar hint" key={m.name}>
                        <span>{m.name}</span>
                        <span>
                          做到 {r.kept} · 没做到 {r.missed} · 待确认 {r.unknown}
                        </span>
                        <b>{adherence(r)}</b>
                      </div>
                    )
                  )
                })}
              </details>
            ))}
          </section>
          <section className="reflection">
            <div className="bar">
              <strong>
                <Sparkles size={16} />
                AI 阶段复盘
              </strong>
              {pending && (
                <button className="link" onClick={() => call('cancelGrowth')}>
                  停止
                </button>
              )}
            </div>
            {s.canReview && s.settings.useHistory ? (
              <>
                <p className="hint">
                  发送本期 {g.entries.length} 次专注的目标、摘要、原则结果、统计及本页近期对话至 {s.service}
                  。不附屏幕片段或图片。长记录会分次计费。
                </p>
                {s.growthChat?.map((c) => (
                  <div key={c.id} className={'bubble ' + (c.user ? 'mine' : '')}>
                    {c.text}
                  </div>
                ))}
                {s.growthError && <p className="error">{s.growthError}</p>}
                {pending && <small>正在阅读本期记录 · 已收到 {s.growthCalls} 次响应</small>}
                <div className="row composer">
                  <TextInput
                    placeholder="例如，哪些问题反复耽误了我的时间？"
                    value={question}
                    maxLength={2000}
                    onChange={(e) => setQuestion(e.currentTarget.value)}
                    onKeyDown={(e) => {
                      if (e.key === 'Enter' && !e.nativeEvent.isComposing) ask()
                    }}
                  />
                  <Button loading={pending} onClick={ask} aria-label={question.trim() ? '提问' : '生成复盘'}>
                    {question.trim() ? <ArrowUp size={18} /> : '生成复盘'}
                  </Button>
                </div>
                <small>本页对话仅临时保留。更改时段、更新工作记录或退出应用后会清空。</small>
              </>
            ) : (
              <button className="link" onClick={() => navigate('设置')}>
                在设置中启用 AI 复盘和历史参考
              </button>
            )}
          </section>
          <div className="bar historyTitle">
            <h2>
              {month || '本期'} · {items.length} 次专注
            </h2>
            {month && (
              <button className="link" onClick={() => selectMonth('')}>
                查看全部月份
              </button>
            )}
          </div>
          {items.slice(0, limit).map((e) => (
            <button className="reportSession bar" key={e.id} onClick={() => navigate('工作记录', e.id)}>
              <span>
                {e.goal}
                <small>
                  {e.date} · {duration(e.spent)} · {e.completed ? '到时' : '提前结束'}
                </small>
              </span>
              <ChevronRight size={16} />
            </button>
          ))}
          {items.length > limit && (
            <button className="link" onClick={() => show(limit + 24)}>
              显示更多
            </button>
          )}
        </>
      )}
      <Modal opened={!!range} onClose={() => setRange(undefined)} title="选择报告日期">
        {range && (
          <>
            <div className="row pair">
              <TextInput
                type="date"
                label="开始日期"
                max={range.through}
                value={range.from}
                onChange={(e) => setRange({ ...range, from: e.currentTarget.value })}
              />
              <TextInput
                type="date"
                label="结束日期"
                min={range.from}
                max={localDay(new Date())}
                value={range.through}
                onChange={(e) => setRange({ ...range, through: e.currentTarget.value })}
              />
            </div>
            <div className="actions">
              <Button
                disabled={
                  !range.from ||
                  !range.through ||
                  range.from > range.through ||
                  range.through > localDay(new Date())
                }
                onClick={() => change(range)}
              >
                查看报告
              </Button>
            </div>
          </>
        )}
      </Modal>
    </div>
  )
}
