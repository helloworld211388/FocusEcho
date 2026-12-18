import { useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import {
  Button,
  Checkbox,
  MantineProvider,
  Modal,
  Progress,
  Textarea,
  TextInput,
  createTheme,
} from '@mantine/core'
import {
  AlarmClock,
  BookOpenCheck,
  ChartNoAxesColumn,
  ChartSpline,
  Check,
  CheckCheck,
  ChevronRight,
  CirclePause,
  Feather,
  Flame,
  LockKeyhole,
  Medal,
  Mountain,
  PencilLine,
  Play,
  Plus,
  Settings2,
  ShieldCheck,
  Square,
  Sunrise,
  Trash2,
  Waves,
} from 'lucide-react'
import '@mantine/core/styles.css'
import './style.css'
import { call, clock, duration, navigate, Snapshot } from './host'
import { Settings } from './settings'
import { Growth } from './growth'
import { History } from './history'

const theme = createTheme({
  fontFamily: '-apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", sans-serif',
  primaryColor: 'blue',
  primaryShade: 6,
  defaultRadius: 10,
  colors: {
    blue: [
      '#ecf5ff',
      '#dcecff',
      '#b8d9ff',
      '#8cc4ff',
      '#5eabff',
      '#3796ff',
      '#167fff',
      '#086ce8',
      '#0d58bd',
      '#15498c',
    ],
  },
  components: {
    Button: Button.extend({ defaultProps: { radius: 10 } }),
    Modal: Modal.extend({
      defaultProps: {
        centered: true,
        padding: 24,
        radius: 18,
        overlayProps: { backgroundOpacity: 0.23, blur: 3 },
      },
    }),
    TextInput: TextInput.extend({ defaultProps: { autoComplete: 'off' } }),
  },
})

const tabs = [
  ['专注', AlarmClock],
  ['工作记录', ChartNoAxesColumn],
  ['成长报告', ChartSpline],
  ['我的原则', BookOpenCheck],
  ['勋章', Medal],
  ['设置', Settings2],
] as const
function App() {
  const [state, set] = useState<Snapshot>()
  const [error, fail] = useState('')
  useEffect(() => {
    window.focusEchoUpdate = set
    const handler = (e: PromiseRejectionEvent) => {
      fail(String(e.reason?.message || e.reason))
      e.preventDefault()
    }
    window.addEventListener('unhandledrejection', handler)
    call<Snapshot>('ready').then(set)
    return () => window.removeEventListener('unhandledrejection', handler)
  }, [])
  if (!state) return <div className="empty">{error || 'FocusEcho'}</div>
  return (
    <div className="layout">
      <aside>
        <div className="brand">
          <span className="mark">
            <BookOpenCheck size={22} />
          </span>
          FocusEcho
        </div>
        {tabs.map(([name, Icon]) => (
          <button
            className={'nav ' + (state.page === name ? 'chosen' : '')}
            key={name}
            onClick={() => navigate(name)}
          >
            <Icon size={19} strokeWidth={1.85} />
            {name}
            {state.active && name === '专注' && <small>{clock(state.remaining)}</small>}
          </button>
        ))}
      </aside>
      <main key={state.page}>
        <div className="content">
          {state.page === '专注' && <Focus s={state} />}
          {state.page === '工作记录' && <History s={state} />}
          {state.page === '成长报告' && <Growth s={state} />}
          {state.page === '我的原则' && <Rules s={state} />}
          {state.page === '勋章' && <Awards s={state} />}
          {state.page === '设置' && <Settings s={state} />}
        </div>
      </main>
      <Modal
        opened={!!(state.notice || error)}
        onClose={() => {
          fail('')
          call('notice')
        }}
        title="FocusEcho"
      >
        <p>{state.notice || error}</p>
      </Modal>
    </div>
  )
}

// The draft stays local while moving between pages.
let draft = { goal: '', plan: '', minutes: '60' }
function Focus({ s }: { s: Snapshot }) {
  const [form, setForm] = useState(draft)
  const [custom, setCustom] = useState(![30, 45, 60].includes(Number(form.minutes)))
  const update = (v: Partial<typeof draft>) => {
    draft = { ...draft, ...v }
    setForm(draft)
  }
  const [plan, showPlan] = useState(!!form.plan)
  const [confirm, end] = useState(false)
  const active = s.active,
    prefs = s.settings,
    minutes = Number(form.minutes)
  const valid = !!form.goal.trim() && /^\d+$/.test(form.minutes) && minutes >= 1 && minutes <= 480
  async function start() {
    if (!valid) return
    await call('start', form)
    update({ goal: '', plan: '', minutes: '60' })
    showPlan(false)
    setCustom(false)
  }
  return (
    <>
      <header>
        <h1>专注</h1>
        <div className="meta">
          今日 {s.todayCount} 次<span className="dot" /> {duration(s.todaySpent)}
        </div>
      </header>
      <section className="landscape">
        <Seascape />
        <div className="time">
          <div>{active ? (active.paused ? '计时已暂停' : '剩余时间') : '专注时长'}</div>
          <strong>
            {clock(active ? s.remaining : Math.round((minutes <= 480 && minutes > 0 ? minutes : 0) * 60))}
          </strong>
          <span>
            {prefs.finish === '锁定屏幕' ? <LockKeyhole size={14} /> : <AlarmClock size={14} />}
            {prefs.finish === '锁定屏幕' ? '到时锁定屏幕' : prefs.finish}
          </span>
        </div>
      </section>
      {active ? (
        <div className="focusBody">
          <h2>{active.goal}</h2>
          {active.plan && <p className="prose">{active.plan}</p>}
          {active.rules.map((t) => (
            <div key={t} className="rule">
              <Check size={16} />
              {t}
            </div>
          ))}
          <Progress value={100 * (1 - s.remaining / active.seconds)} size={7} />
          <div className="row">
            <Button
              fullWidth
              size="md"
              leftSection={active.paused ? <Play size={17} /> : <CirclePause size={17} />}
              onClick={() => call('pause')}
            >
              {active.paused ? '继续专注' : '暂停'}
            </Button>
            <Button
              fullWidth
              variant="light"
              size="md"
              leftSection={<Square size={15} />}
              onClick={() => end(true)}
            >
              提前结束
            </Button>
          </div>
          {s.visuals && (
            <Checkbox
              checked
              label="本次允许发送最多 4 张截图"
              onChange={() => call('visuals', { value: false })}
            />
          )}
          <div className="hint">
            {active.paused ? '读屏已暂停' : s.status} · 已记录 {active.entries} 个片段
          </div>
          <Modal opened={confirm} onClose={() => end(false)} title="提前结束这次专注？">
            <p>保存已经完成的时间与工作记录，提前结束不会锁屏。</p>
            <div className="actions">
              <Button variant="default" onClick={() => end(false)}>
                继续专注
              </Button>
              <Button
                onClick={() => {
                  end(false)
                  call('finish')
                }}
              >
                {s.canReview ? '结束并复盘' : '结束并保存'}
              </Button>
            </div>
          </Modal>
        </div>
      ) : (
        <div className="focusBody">
          <div className="goal">
            <div className="bar">
              <h2>这次想完成什么？</h2>
              <button className="link" onClick={() => showPlan(!plan)}>
                <PencilLine size={15} />
                {plan ? '收起计划' : form.plan ? '查看计划' : '写个计划'}
              </button>
            </div>
            <TextInput
              size="md"
              placeholder="例如，写完论文的实验分析"
              aria-label="专注目标"
              value={form.goal}
              onChange={(e) => update({ goal: e.currentTarget.value })}
              onKeyDown={(e) => {
                if (e.key === 'Enter' && !e.nativeEvent.isComposing) start()
              }}
            />
            {plan && (
              <Textarea
                autosize
                minRows={2}
                maxRows={6}
                placeholder="写下准备怎么做…"
                value={form.plan}
                onChange={(e) => update({ plan: e.currentTarget.value })}
              />
            )}
          </div>
          <div className="duration">
            <b>时长</b>
            {[30, 45, 60].map((n) => (
              <button
                key={n}
                className={!custom && n === minutes ? 'on' : ''}
                onClick={() => {
                  setCustom(false)
                  update({ minutes: String(n) })
                }}
              >
                {n} 分钟
              </button>
            ))}
            <label className={custom && form.minutes ? 'on' : ''}>
              <input
                aria-label="自定义分钟"
                placeholder="自定"
                inputMode="numeric"
                value={custom ? form.minutes : ''}
                onFocus={(e) => e.target.select()}
                onChange={(e) => {
                  setCustom(true)
                  update({ minutes: e.currentTarget.value.replace(/\D/g, '').slice(0, 3) })
                }}
              />
              分钟
            </label>
          </div>
          {(minutes < 1 || minutes > 480) && <span className="error">请输入 1 至 480 分钟</span>}
          <button className="rule ruleLink" onClick={() => navigate('我的原则')}>
            <BookOpenCheck size={17} />
            <b>{prefs.rules.length ? prefs.rules.length + ' 条原则' : '添加原则'}</b>
            <span>{prefs.rules[0] || '例如，开始前先拟定计划'}</span>
            <ChevronRight size={16} />
          </button>
          {prefs.record && s.screen && s.canReview && (
            <Checkbox
              size="xs"
              checked={s.visuals}
              onChange={(e) => call('visuals', { value: e.currentTarget.checked })}
              label={'本次额外发送最多 4 张未遮盖的窗口截图给 ' + s.service}
            />
          )}
          <div className="launch">
            <Button
              fullWidth
              size="lg"
              radius={14}
              onClick={start}
              disabled={!valid}
              leftSection={<Play size={16} fill="currentColor" />}
            >
              开始专注
            </Button>
            <button className="hint center" onClick={() => navigate('设置')}>
              <ShieldCheck size={14} />
              {prefs.record ? (s.screen ? '本机读屏' : '读屏未授权，点此设置') : '不读屏'} ·{' '}
              {s.canReview
                ? '结束后发送' + (s.visuals ? '图文' : '文字') + '到 ' + s.service + '，长记录分次计费'
                : '仅保存在本机'}
              <ChevronRight size={13} />
            </button>
          </div>
        </div>
      )}
    </>
  )
}

function Seascape() {
  return (
    <svg viewBox="0 0 730 190" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
      <defs>
        <linearGradient id="sky" x2="1" y2=".3">
          <stop stopColor="#f1f7ff" />
          <stop offset="1" stopColor="#beddff" />
        </linearGradient>
        <linearGradient id="water" x2=".1" y2="1">
          <stop stopColor="#c8e7ff" />
          <stop offset="1" stopColor="#70b3fc" />
        </linearGradient>
        <linearGradient id="mist">
          <stop stopColor="#eef6ff" />
          <stop offset=".28" stopColor="#eef6ff" stopOpacity=".97" />
          <stop offset=".7" stopColor="#ecf6ff" stopOpacity="0" />
        </linearGradient>
      </defs>
      <path fill="url(#sky)" d="M0 0H730V190H0z" />
      <circle cx="562" cy="78" r="60" fill="#fff" opacity=".2" />
      <circle cx="562" cy="78" r="39" fill="#fff" opacity=".9" />
      <path fill="#abcffa" d="M0 140L318 119Q368 116 415 91T524 91T635 74T730 55V178H0Z" />
      <path fill="#84bafd" d="M110 144Q284 65 386 106T555 118Q590 114 653 83T730 81V164H110Z" />
      <path fill="#619bea" d="M380 133Q434 126 472 131Q540 146 600 118T730 102V180H380Z" />
      <path fill="url(#water)" d="M0 128Q251 123 453 132T730 121V190H0Z" />
      <path
        d="M440 152h46m59 19h91m-64-31h30m-173 33h58m138-36h52m-282 7h55m121 16h29"
        stroke="#fff"
        strokeWidth="1.5"
        opacity=".65"
        strokeLinecap="round"
      />
      <g transform="translate(530 146)">
        <path d="M-33 0L30 -2L17 6L-22 6Z" fill="#2065bb" />
        <path d="M-2 -53V-5H-28Q-7 -31 -2 -53" fill="#fff" />
        <path d="M2 -40L24 -6L2 -5Z" fill="#f4fbff" />
        <path d="M-19 10h36m-25 4h18" stroke="#4584d3" strokeWidth="2" opacity=".5" />
      </g>
      <path
        stroke="#4985c6"
        d="M423 58q6-2 10 3q3-7 10-7M461 41q5 0 7 4q3-5 7-4M392 74q5 0 7 3q4-5 7-4"
        fill="none"
        strokeWidth="2"
        strokeLinecap="round"
      />
      <path d="M0 0H730V190H0Z" fill="url(#mist)" />
    </svg>
  )
}

function Rules({ s }: { s: Snapshot }) {
  const [draft, set] = useState(''),
    list = s.settings.rules
  const add = () => {
    if (draft.trim() && !list.includes(draft.trim())) {
      call('rules', { rules: [...list, draft.trim()] })
      set('')
    }
  }
  return (
    <>
      <header>
        <h1>我的原则</h1>
        <span className="meta">{list.length} 条</span>
      </header>
      <div className="block">
        <h2>给下一次专注定个约定</h2>
        <div className="row add">
          <TextInput
            placeholder="例如，开始工作前先列出计划"
            value={draft}
            onChange={(e) => set(e.currentTarget.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.nativeEvent.isComposing) add()
            }}
          />
          <Button
            leftSection={<Plus size={15} />}
            onClick={add}
            disabled={!draft.trim() || list.includes(draft.trim())}
          >
            添加
          </Button>
        </div>
        <div className="hint">新原则从下一次专注开始生效。复盘时可以逐条核对。</div>
      </div>
      <div className="stack">
        {list.map((t, i) => (
          <div className="block bar" key={t}>
            <div className="rule">
              <CheckCheck size={20} />
              {t}
            </div>
            <button
              aria-label={'删除原则 ' + t}
              className="icon"
              onClick={() => call('rules', { rules: list.filter((_, j) => j !== i) })}
            >
              <Trash2 size={17} />
            </button>
          </div>
        ))}
      </div>
      {!list.length && (
        <div className="block">
          <h2>试试这些原则</h2>
          {['开始工作前先写计划', '修改代码后运行测试', '结束前记下下一步'].map((t) => (
            <button className="link" key={t} onClick={() => set(t)}>
              <Plus size={16} />
              {t}
            </button>
          ))}
        </div>
      )}
    </>
  )
}
const badges = [
  ['初见晨光', '完成 1 天', Sunrise, 1, 0],
  ['细水长流', '累计 10 小时', Waves, 600, 1],
  ['七日如一', '连续 7 天', Flame, 7, 2],
  ['一诺', '遵守 1 次', Feather, 1, 3],
  ['守约人', '遵守 5 次', ShieldCheck, 5, 3],
  ['知行合一', '遵守 20 次', Mountain, 20, 3],
] as const
function Awards({ s }: { s: Snapshot }) {
  const a = s.awards!
  return (
    <>
      <header>
        <h1>勋章</h1>
        <span className="meta">累计完成 {a[0]} 天</span>
      </header>
      {['专注时光', '信守原则'].map((title, i) => (
        <section className="shelf" key={title}>
          <h2>{title}</h2>
          <div className="badges">
            {badges.slice(i * 3, i * 3 + 3).map(([name, desc, Icon, max, pos]) => {
              const value = a[pos]
              return (
                <div key={name} className={'badge ' + (value >= max ? 'earned' : '')}>
                  <div className="medallion">
                    <Icon size={28} strokeWidth={1.7} />
                  </div>
                  <b>{name}</b>
                  <span>{desc}</span>
                  <Progress value={Math.min((value / max) * 100, 100)} size={5} />
                  <small>
                    {value >= max ? '已获得' : value + ' / ' + max + (max === 600 ? ' 分钟' : '')}
                  </small>
                </div>
              )
            })}
          </div>
        </section>
      ))}
      <p className="hint">计时走完才计入勋章。至少设置一条原则且当次全部做到，才计入守约次数。</p>
    </>
  )
}

createRoot(document.getElementById('root')!).render(
  <MantineProvider theme={theme} forceColorScheme="light">
    <App />
  </MantineProvider>,
)
