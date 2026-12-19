import { GoalList } from './goals'
import { useEffect, useRef, useState } from 'react'
import { Button, Modal, TextInput } from '@mantine/core'
import { ArrowLeft, ArrowUp, ChevronLeft, ChevronRight, Sparkles, Trash2 } from 'lucide-react'
import { call, chartLabel, clock, duration, navigate, Snapshot, stamp, Usage, Work } from './host'

export function Charges({ usage, close }: { usage: Usage; close?: () => void }) {
  const [period, set] = useState('本月')
  const group = usage.periods.find((x) => x.name === (close ? period : '累计'))!
  const allowed = new Set(group.ids)
  const rows = usage.items.filter((x) => allowed.has(x.id))
  if (!usage.readable) return <p className="error">费用文件无法读取，记账已暂停。</p>
  return (
    <div className="stack fees">
      {close && (
        <div className="periods">
          {usage.periods.map((p) => (
            <button key={p.name} className={period === p.name ? 'on' : ''} onClick={() => set(p.name)}>
              <div className="bar">
                {p.name}
                <small>{p.ids.length} 次</small>
              </div>
              <strong>{p.total || (p.ids.length ? '未计价' : '暂无调用')}</strong>
            </button>
          ))}
        </div>
      )}
      <div className="bar">
        <b>{close ? '调用明细' : 'AI 用量 · ' + rows.length + ' 次'}</b>
        <span className="hint">
          {group.unpriced > 0 && group.unpriced + ' 次未计价  '}
          {!close && group.total && '预估 ' + group.total}
        </span>
      </div>
      {!rows.length && <div className="empty">完成复盘、追问或服务测试后，可在这里查看用量。</div>}
      {rows.map((c) => (
        <details key={c.id} className="charge">
          <summary>
            <span>
              {c.kindLabel} · {stamp(c.date)}
              <b>{c.amount || '未计价'}</b>
            </span>
            <small>
              {c.serviceName} · {c.model}
            </small>
            <small>{c.cacheSummary}</small>
          </summary>
          {c.tokens && (
            <p>
              输入 {c.tokens.input} · 扣除已报告缓存后 {c.ordinary} · 输出 {c.tokens.output} tokens
            </p>
          )}
          {c.tokens && c.tokens.shortWrites + c.tokens.longWrites > 0 && (
            <p>
              写入 30 分钟 {c.tokens.shortWrites} · 12 小时 {c.tokens.longWrites}
            </p>
          )}
          {!!c.tokens?.untimedWrites && <p>未注明时长的写入 {c.tokens.untimedWrites} tokens</p>}
          {c.priceNote && <p>{c.priceNote}</p>}
          {close && c.sessionID && usage.reviews?.includes(c.sessionID) && (
            <button
              className="link"
              onClick={() => {
                close()
                navigate('工作记录', c.sessionID)
              }}
            >
              打开对应复盘
            </button>
          )}
        </details>
      ))}
      {close && (
        <p className="hint">
          仅合计有价格的调用，按美元估算。接口没有报告缓存用量时，未拆分的输入按普通输入价估算。
        </p>
      )}
    </div>
  )
}

export function History({ s }: { s: Snapshot }) {
  const [week, shift] = useState(0),
    [day, pick] = useState<number | null>(null)
  const start = new Date()
  start.setHours(0, 0, 0, 0)
  start.setDate(start.getDate() - ((start.getDay() + 6) % 7) + 7 * week)
  const dates = Array.from({ length: 7 }, (_, i) => {
    const d = new Date(start)
    d.setDate(d.getDate() + i)
    return d
  })
  const items = s.sessions || []
  const index = (ms: number) => dates.findIndex((d) => d.toDateString() === new Date(ms).toDateString())
  const totals = dates.map((_, i) => items.reduce((sum, w) => sum + (index(w.start) === i ? w.spent : 0), 0))
  const shown = items.filter((w) => (day === null ? index(w.start) >= 0 : index(w.start) === day))
  const selectWeek = (n: number) => {
    shift(n)
    pick(null)
  }
  if (s.work) return <Review key={s.work.id} s={s} />
  return (
    <>
      <header>
        <h1>工作记录</h1>
        <div className="row">
          <button className="icon" aria-label="上周" onClick={() => selectWeek(week - 1)}>
            <ChevronLeft />
          </button>
          <button onClick={() => selectWeek(0)}>{week === 0 ? '本周' : '回到本周'}</button>
          <button
            disabled={week === 0}
            className="icon"
            aria-label="下周"
            onClick={() => selectWeek(week + 1)}
          >
            <ChevronRight />
          </button>
        </div>
      </header>
      <div className="block">
        <div className="bar">
          <h2>专注时间</h2>
          <span className="hint">
            {start.toLocaleDateString('zh-CN')} – {dates[6].toLocaleDateString('zh-CN')}
          </span>
        </div>
        <div className="chart">
          {dates.map((d, i) => (
            <button
              key={i}
              className={
                day === i || (day === null && d.toDateString() === new Date().toDateString())
                  ? 'selected'
                  : ''
              }
              onClick={() => pick(day === i ? null : i)}
            >
              <small>{chartLabel(totals[i])}</small>
              <i style={{ height: Math.max(3, (72 * totals[i]) / Math.max(...totals, 1)) }} />
              <span>{'一二三四五六日'[i]}</span>
              <b>{d.getDate()}</b>
            </button>
          ))}
        </div>
      </div>
      <div className="bar historyTitle">
        <h2>{day === null ? '时间线' : dates[day].toLocaleDateString('zh-CN')}</h2>
        {day !== null && (
          <button className="link" onClick={() => pick(null)}>
            全周
          </button>
        )}
        <span className="meta">
          {shown.length} 次 · {duration(shown.reduce((t, w) => t + w.spent, 0))}
        </span>
      </div>
      {!shown.length ? (
        <div className="empty">这段时间还没有工作记录</div>
      ) : (
        shown.map((w) => (
          <button key={w.id} className="session" onClick={() => navigate('工作记录', w.id)}>
            <span>
              {stamp(w.start, false)}
              <small>
                {new Date(w.start).toLocaleDateString('zh-CN', { month: 'short', day: 'numeric' })}
              </small>
            </span>
            <i className={w.completed ? 'done' : ''} />
            <div>
              <b>{w.goal}</b>
              <small>{w.waiting ? '正在复盘…' : w.review || '查看工作片段'}</small>
            </div>
            <span>
              {duration(w.spent)}
              <small>{w.fee}</small>
            </span>
            <ChevronRight size={16} />
          </button>
        ))
      )}
    </>
  )
}

function Review({ s }: { s: Snapshot }) {
  const work = s.work!,
    id = work.id,
    item = s.sessions!.find((w) => w.id === id)!
  const [question, set] = useState(''),
    [deleting, confirm] = useState(false)
  const bottom = useRef<HTMLDivElement>(null)
  useEffect(() => {
    if (work.chat.length) bottom.current?.scrollIntoView({ block: 'nearest' })
  }, [work.chat.length])
  function send() {
    if (!item.waiting && question.trim()) {
      call('ask', { id, question })
      set('')
    }
  }
  const labels: Record<string, string> = { kept: '做到了', missed: '没做到', unknown: '待确认' }
  return (
    <div className="review">
      <header>
        <button className="link" onClick={() => navigate('工作记录')}>
          <ArrowLeft size={16} /> 工作记录
        </button>
        <span className="meta">
          {stamp(work.start)} · {duration(item.spent)} · {item.completed ? '已完成' : '提前结束'}
        </span>
        <button className="icon" aria-label="删除记录" onClick={() => confirm(true)}>
          <Trash2 size={17} />
        </button>
      </header>
      <GoalList goal={work.goal} history />
      <div className="reflection">
        <div className="bar">
          <strong>
            <Sparkles size={16} />
            FocusEcho 复盘
          </strong>
          {item.waiting ? (
            <button className="link" onClick={() => call('stop', { id })}>
              整理中 · 已收到 {s.calls} 次响应　停止
            </button>
          ) : (
            s.canReview && (
              <button className="link" onClick={() => call('ask', { id })}>
                {work.review ? '重新生成' : '生成复盘'}
              </button>
            )
          )}
        </div>
        <div className="prose">{work.review || (item.waiting ? '正在整理本次专注…' : '已保存在本机。')}</div>
      </div>
      {work.plan && <p className="prose">事前计划　{work.plan}</p>}
      {!!work.rules.length && (
        <div className="block">
          <h2>原则回顾</h2>
          {work.rules.map((rule, i) => {
            const v = work.judgments[i]
            return (
              <div key={i} className="ruleCheck">
                <span>
                  {rule}
                  <small>{v.manual ? '由你确认' : v.reason}</small>
                </span>
                <select
                  aria-label={rule}
                  value={v.manual || ''}
                  onChange={(e) => call('verdict', { id, index: i, value: e.target.value })}
                >
                  <option value="">自动 · {labels[v.result]}</option>
                  {Object.entries(labels).map(([k, v]) => (
                    <option key={k} value={k}>
                      {v}
                    </option>
                  ))}
                </select>
              </div>
            )
          })}
        </div>
      )}
      {!!s.usage?.items.length && (
        <details className="block">
          <summary>
            AI 用量 · {s.usage.items.length} 次　{s.usage.periods[2].total}
          </summary>
          <Charges usage={s.usage} />
        </details>
      )}
      <Moments work={work} pageSize={s.pageSize!} />
      {work.chat.map((c) => (
        <div key={c.id} className={'bubble ' + (c.user ? 'mine' : '')}>
          {c.text}
        </div>
      ))}
      {s.failure && (
        <p className="error">
          {s.failure}{' '}
          <button
            className="link"
            disabled={!s.canReview || item.waiting}
            onClick={() => call('ask', { id, retry: work.chat.at(-1)?.user || false })}
          >
            重试
          </button>
        </p>
      )}
      <div ref={bottom} />
      {s.canReview ? (
        <div className="row composer">
          <TextInput
            placeholder="继续问 FocusEcho，比如「和上次相比有什么变化？」"
            value={question}
            onChange={(e) => set(e.currentTarget.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.nativeEvent.isComposing) send()
            }}
          />
          <Button loading={item.waiting} aria-label="发送" onClick={send} disabled={!question.trim()}>
            <ArrowUp size={18} />
          </Button>
        </div>
      ) : (
        <button className="link" onClick={() => navigate('设置')}>
          在设置中配置 AI 复盘与对话
        </button>
      )}
      <Modal opened={deleting} onClose={() => confirm(false)} title="删除这次专注？">
        工作片段、对话和复盘会一起删除。费用明细会保留。
        <div className="actions">
          <Button variant="default" onClick={() => confirm(false)}>
            取消
          </Button>
          <Button color="red" onClick={() => call('delete', { id })}>
            删除
          </Button>
        </div>
      </Modal>
    </div>
  )
}

function Moments({ work, pageSize }: { work: Work; pageSize: number }) {
  const archived = work.timeline.archivedCount || 0
  const [offset, select] = useState(archived)
  const [earlier, set] = useState<Work['timeline']['entries']>([])
  const [loading, load] = useState(false)
  const entries = offset === archived ? work.timeline.entries : earlier
  const count = archived + work.timeline.entries.length
  async function show(next: number) {
    load(true)
    try {
      if (next !== archived) set(await call('moments', { id: work.id, offset: next }))
      select(next)
    } finally {
      load(false)
    }
  }
  return (
    <details className="block">
      <summary>
        工作片段 · {count} 条　读到新文字 {work.timeline.textReadings} 次
      </summary>
      {!count && <p className="hint">没有读到工作窗口，请检查权限和排除列表。</p>}
      {!!archived && (
        <div className="bar">
          <button className="link" disabled={loading || !offset} onClick={() => show(offset - pageSize)}>
            上一页
          </button>
          <select
            aria-label="工作片段页码"
            value={offset}
            disabled={loading}
            onChange={(e) => show(Number(e.target.value))}
          >
            {Array.from({ length: archived / pageSize + 1 }, (_, i) => (
              <option key={i} value={i * pageSize}>
                第 {i * pageSize + 1} – {Math.min(count, (i + 1) * pageSize)} 条
              </option>
            ))}
          </select>
          <button
            className="link"
            disabled={loading || offset === archived}
            onClick={() => show(offset + pageSize)}
          >
            下一页
          </button>
        </div>
      )}
      {entries.map((e, i) => (
        <div key={e.id} className="entry">
          <b>
            #{offset + i + 1}　+{clock(e.second)}　{e.display && (e.display + (e.ambient ? ' · 旁屏　' : ' · 前台　'))}{e.app}
          </b>
          　{e.window}　{e.source}
          <p>{e.excerpt}</p>
        </div>
      ))}
    </details>
  )
}
