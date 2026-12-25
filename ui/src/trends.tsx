import { useMemo, useState } from 'react'
import { CalendarDays, ChevronLeft, ChevronRight, CircleCheck, Clock3, Sparkles, Timer } from 'lucide-react'
import { duration, stamp, navigate, Snapshot } from './host'
import { compare, difference, Period, scales } from './statistics'
import { localDay } from './range'
import './trends.css'

type Sessions = NonNullable<Snapshot['sessions']>
function Amount({ seconds }: { seconds: number }) {
  const hours = Math.floor(seconds / 3600), minutes = Math.floor(seconds / 60) % 60
  return (
    <div className="bigTime">
      {!!hours && <><b>{hours}</b>小时</>}
      {seconds > 0 && seconds < 60 ? <><b>{seconds}</b>秒</> :
        (minutes > 0 || !hours) && <><b>{minutes}</b>分钟</>}
    </div>
  )
}

function axis(max: number) {
  const unit = max < 60 ? 1 : max < 3600 ? 60 : 3600
  const need = max / unit / 3
  const step = [1, 2, 3, 5, 10, 15, 20, 30, 50, 100, 200, 500, 1000].find(n => n >= need) ?? Math.ceil(need / 500) * 500
  return { step: step * unit || 1, label: (i: number) => i ? (step * i) + (unit === 1 ? '秒' : unit === 60 ? '分' : 'h') : '0' }
}

export function Trends({ items, period, change }: {
  items: Sessions
  period: Period
  change: (value: Period) => void
}) {
  const { scale, offset, bucket } = period
  const [hover, highlight] = useState<number | null>(null)
  const [overlay, toggle] = useState(true)
  const [limit, more] = useState(20)
  const today = localDay(new Date())
  const data = useMemo(() => compare(items, scale, offset), [items, scale, offset, today])
  const { seconds, previous, prior, bins, total, priorCount } = data
  const showPrevious = overlay && !total && priorCount > 0
  const peak = Math.max(...bins.map(b => Math.max(b.time, showPrevious ? b.previous : 0)))
  const ticks = axis(peak || 3600)
  const focus = hover ?? bucket ?? data.peak
  const detail = bins[focus]
  const filtered = bucket === null ? data.values : data.values.filter(v => v.bucket === bucket)
  const header = bucket === null ? '时间线' : bins[bucket].full
  const step = (i: number) => select({ scale, offset: i, bucket: null })
  function select(next: Period) {
    change(next)
    highlight(null)
    more(20)
  }
  function height(n: number) {
    return n ? 'max(4px, ' + (n * 100 / (ticks.step * 3)) + '%)' : '0'
  }

  return (
    <div className="trends">
      <header>
        <h1>工作记录</h1>
        <div className="timeTabs" role="group" aria-label="统计周期">
          {scales.map(label => (
            <button key={label} aria-pressed={label === scale}
              onClick={() => select({ scale: label, offset: 0, bucket: null })}>{label}</button>
          ))}
        </div>
      </header>
      <section className="overview">
        <div className="interval">
          <b>{data.label}</b>
          {!total && <>
            <button aria-label={'上' + scale} onClick={() => step(offset - 1)}><ChevronLeft size={15} /></button>
            <button disabled={!offset} aria-label={'下' + scale} onClick={() => step(offset + 1)}><ChevronRight size={15} /></button>
            {!!offset && <button className="backNow" onClick={() => step(0)}>回到本{scale}</button>}
          </>}
        </div>
        <div className="timeSummary">
          <div>
            <Amount seconds={seconds} />
            <div className="delta" title={total ? data.range : data.range + ' 对比 ' + data.priorRange}>
              日均 {duration(data.average)}
              {!total && <>
                <span className="dot" />
                {previous ? <span>比{prior} <b className={seconds > previous ? 'higher' : seconds < previous ? 'lower' : ''}>
                  {difference(seconds, previous)}
                </b></span> : <span>{prior}{priorCount ? '为 0 分钟' : '暂无记录'}</span>}
              </>}
            </div>
          </div>
          <div className="summaryNumbers">
            {([
              [Timer, '专注次数', data.values.length, '次'],
              [CircleCheck, '到时完成', data.completed, '次'],
              [CalendarDays, '专注天数', data.active, '天'],
            ] as const).map(([Icon, label, n, unit]) => (
              <div key={label}><small><Icon size={14}/>{label}</small><b>{n}</b>{unit}</div>
            ))}
          </div>
        </div>
      </section>
      <section className="distribution">
        <div className="bar">
          <h2>专注时长分布</h2>
          <div className="keyRow">
            <span><i/>{total ? '累计' : offset ? '所选' + scale : '本' + scale}</span>
            {!total && <button aria-pressed={showPrevious} disabled={!priorCount} onClick={() => toggle(!overlay)}
              title={data.priorRange + (priorCount ? '，点击切换对比柱' : '，暂无记录')}>
              <i/>{prior}{priorCount > 0 && ' · ' + duration(previous)}
            </button>}
          </div>
        </div>
        <div className="plot">
          {[0, 1, 2, 3].map(i => <div key={i} className="gridLine" style={{ bottom: (100 * i / 3) + '%' }}>
            <span>{ticks.label(i)}</span>
          </div>)}
          <div className={'columns ' + (scale === '月' ? 'dense' : '')} onMouseLeave={() => highlight(null)}>
            {bins.map((bin, i) => (
              <button key={i} type="button" className={bucket === i ? 'picked' : ''}
                disabled={bin.future && !bin.previous}
                onMouseEnter={() => highlight(i)} onFocus={() => highlight(i)} onBlur={() => highlight(null)}
                aria-label={bin.full + ' ' + duration(bin.time) + (showPrevious ? '，' + prior + ' ' + duration(bin.previous) : '')}
                aria-pressed={bucket === i}
                onClick={() => !bin.future && select({ ...period, bucket: bucket === i ? null : i })}>
                <span className="poles">
                  {showPrevious && <i style={{ height: height(bin.previous) }} />}
                  <i className="periodBar" style={{ height: height(bin.time) }} />
                </span>
                <span className="xLabel">
                  {scale !== '月' ? bin.label : !i || !((i + 1) % 5) ? i + 1 : ''}
                  {scale === '周' && <b>{bin.date}</b>}
                </span>
              </button>
            ))}
          </div>
          {!peak && <span className="noBars">这段时间还没有专注记录</span>}
        </div>
        <div className="peak">
          <Sparkles size={15}/>
          {hover === null && bucket === null ?
            seconds ? <span>{detail.label}专注最久 · <b>{duration(detail.time)}</b></span> :
              <span>{priorCount ? '这段时间暂无专注，可查看上期的记录' : '结束一次专注后，这里会显示时长分布'}</span>
            : <span>{detail.full} · {detail.future ? '—' : duration(detail.time)}{!detail.future && ' · ' + detail.count + ' 次'}
              {showPrevious && '　' + prior + ' ' + duration(detail.previous)}</span>}
          {bucket !== null && <button onClick={() => select({ ...period, bucket: null })}>查看全部</button>}
        </div>
      </section>
      <div className="bar historyTitle">
        <h2>{header}</h2>
        <span className="meta">{filtered.length} 次 · {duration(bucket === null ? seconds : bins[bucket].time)}</span>
      </div>
      {!filtered.length ? (
        <div className="empty emptyHistory"><Clock3 size={19}/>{bucket === null ? '暂无工作记录' : '这段时间没有记录'}
          {!offset && <button className="link" onClick={() => navigate('专注')}>去专注 <ChevronRight size={15}/></button>}
        </div>
      ) : filtered.slice(0, limit).map(({ item: w }) => (
        <button key={w.id} className="session" onClick={() => navigate('工作记录', w.id)}>
          <span>
            {stamp(w.start, false)}
            <small>{new Date(w.start).toLocaleDateString('zh-CN', { year: total ? 'numeric' : undefined, month: 'short', day: 'numeric' })}</small>
          </span>
          <i className={w.completed ? 'done' : ''} />
          <div>
            <b>{w.goal}</b>
            <small>{w.waiting ? '正在复盘…' : w.review || '查看工作片段'}</small>
          </div>
          <span>{duration(w.spent)}<small>{w.fee}</small></span>
          <ChevronRight size={16} />
        </button>
      ))}
      {filtered.length > limit && <button className="link" onClick={() => more(limit + 30)}>显示更多</button>}
    </div>
  )
}
