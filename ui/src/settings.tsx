import { useState, useEffect, useRef } from 'react'
import { Button, Checkbox, Modal, SegmentedControl, Switch, Textarea, TextInput } from '@mantine/core'
import { Box, CircleCheck, Folder, Monitor, Plus, Search, Server, ShieldCheck, Wallet } from 'lucide-react'
import { call, Preferences, Service, Snapshot, Usage } from './host'
import { Price, priceDraft, rates, matches, endpoint } from './forms'
import { Charges } from './history'

const setting = (key: string, value: string | boolean) => call('setting', { key, value })
export function Settings({ s }: { s: Snapshot }) {
  const a = s.settings,
    services = a.customServices || []
  const [edit, editor] = useState<Service>(),
    [usage, fees] = useState<Usage>(),
    [exclude, toggle] = useState(false)
  return (
    <>
      <header>
        <h1>设置</h1>
        <button className="link" onClick={() => call('folder')}>
          <Folder size={16} />
          本地数据目录
        </button>
      </header>
      <section className="block">
        <div className="bar">
          <h2>AI 复盘与对话</h2>
          <Switch
            aria-label="AI 复盘与对话"
            checked={a.online}
            onChange={(e) => setting('online', e.currentTarget.checked)}
          />
          <div className="spacer" />
          <Button
            variant="subtle"
            leftSection={<Wallet size={16} />}
            onClick={async () => fees(await call<Usage>('usage'))}
          >
            查看 AI 费用
          </Button>
          <Button
            leftSection={<Plus size={15} />}
            onClick={async () => editor(await call<Service>('newService'))}
          >
            添加服务
          </Button>
        </div>
        {services.map((v) => (
          <div className="bar service" key={v.id}>
            <div className="tile">
              <Server size={18} />
            </div>
            <div className="spacer">
              <b>{v.name}</b>
              {v.id === a.defaultServiceID && <em>默认</em>}
              <small>
                {v.model} · {v.effort === 'auto' ? '服务默认' : v.effort} ·{' '}
                {v.rates ? '已设单价' : '未设单价'}
              </small>
            </div>
            {v.id !== a.defaultServiceID && (
              <button className="link" onClick={() => call('defaultService', { id: v.id })}>
                设为默认
              </button>
            )}
            <Button variant="default" size="xs" onClick={() => editor(v)}>
              配置
            </Button>
          </div>
        ))}
        {s.service ? (
          <>
            <Switch
              className="smallSwitch"
              label="参考同日与以往的复盘摘要"
              disabled={!a.online}
              checked={a.useHistory}
              onChange={(e) => setting('useHistory', e.currentTarget.checked)}
            />
            <p className="hint">
              复盘与追问会将目标、原则、工作片段和对话发往 {s.service}
              。长记录会分段阅读，多次调用分别计费。仅在当次勾选画面辅助时，首次复盘会附上最多 4
              张未遮盖的截图。
            </p>
          </>
        ) : (
          <p className="hint">添加或选择默认服务后即可复盘。当前只保存本地记录。</p>
        )}
      </section>
      <section className="block">
        <div className="bar">
          <h2>屏幕与隐私</h2>
          <Switch
            label="记录前台窗口"
            checked={a.record}
            onChange={(e) => setting('record', e.currentTarget.checked)}
          />
        </div>
        <div className="bar perm">
          <span><Monitor size={16} />多显示器感知</span>
          <Switch
            aria-label="多显示器感知"
            disabled={!a.record}
            checked={a.multiDisplay ?? false}
            onChange={(e) => setting('multiDisplay', e.currentTarget.checked)}
          />
        </div>
        <p className="hint">
          额外识别其他屏幕最前方窗口的文字，沿用排除项。旁屏文字会参与 AI 复盘，旁屏截图不会发送。
        </p>
        <div className="bar priv">
          <div className="tile">
            <ShieldCheck size={19} />
          </div>
          <div className="spacer">
            <b>排除的应用</b>
            <small>
              {s.exclusionCount} 条匹配规则 · {a.excludedFolders?.length || 0} 个文件夹
            </small>
          </div>
          <Button variant="light" onClick={() => toggle(true)}>
            管理排除项
          </Button>
        </div>
        {s.platform === 'windows' ? (
          <p className="hint">
            开启后，专注期间会在本机读取前台窗口标题，并用 Windows OCR 识别文字。无法识别时仅记录标题。
            暂停后停止采集，截图不会保存到磁盘。处理敏感内容前请排除对应应用。
          </p>
        ) : <>
        {[
          ['screen', '屏幕录制', s.screen],
          ['ax', '辅助功能（可选）', s.ax],
        ].map(([type, label, ok]) => (
          <div className="bar perm" key={String(type)}>
            <span>
              {ok ? <CircleCheck size={16} /> : <Monitor size={16} />}
              {label}
            </span>
            <button className="link" disabled={!!ok} onClick={() => call('permission', { type })}>
              {ok ? '已允许' : '前往授权'}
            </button>
          </div>
        ))}
        <p className="hint">
          专注期间在本机识别可见文字，图片不落盘。暂停时停止采集。授权后仍无法读取时，请完全退出并重开
          FocusEcho。
        </p>
        </>}
      </section>
      <section className="block">
        <h2>专注结束时</h2>
        <SegmentedControl
          fullWidth
          data={['锁定屏幕', '仅结束计时', '图标变色']}
          value={a.finish}
          onChange={(v) => setting('finish', v)}
        />
        <p className="hint">仅在计时结束时触发，提前结束不会锁屏。</p>
      </section>
      {edit && <ServiceEditor key={edit.id} initial={edit} settings={a} close={() => editor(undefined)} />}
      <Modal title="AI 费用" opened={!!usage} onClose={() => fees(undefined)} size={620}>
        {usage && <Charges usage={usage} close={() => fees(undefined)} />}
      </Modal>
      {exclude && <Exclusions settings={a} windows={s.platform === 'windows'} close={() => toggle(false)} />}
    </>
  )
}

const effortLabels = {
  auto: '服务默认（不传参数）',
  none: '关闭 · none',
  minimal: '极低 · minimal',
  low: '低 · low',
  medium: '中 · medium',
  high: '高 · high',
  xhigh: '极高 · xhigh',
  max: '最大 · max',
}
function Prices({ value, onChange }: { value: Price; onChange: (p: Price) => void }) {
  function field(key: Exclude<keyof Price, 'split'>, label: string) {
    return (
      <TextInput
        label={label}
        inputMode="decimal"
        value={value[key]}
        placeholder="单价"
        onChange={(e) => onChange({ ...value, [key]: e.currentTarget.value })}
      />
    )
  }
  return (
    <div className="prices">
      <div className="row">
        {field('input', '输入')}
        {field('output', '输出')}
        {field('cached', '缓存读取')}
      </div>
      <div className="row">
        <div>
          <label>缓存写入</label>
          <SegmentedControl
            size="xs"
            data={['统一单价', '按时长']}
            value={value.split ? '按时长' : '统一单价'}
            onChange={(v) => onChange({ ...value, split: v === '按时长' })}
          />
        </div>
        {value.split ? (
          <>
            {field('shortWrite', '30 分钟写入')}
            {field('longWrite', '12 小时写入')}
          </>
        ) : (
          field('write', '写入单价')
        )}
      </div>
    </div>
  )
}

function ServiceEditor({
  initial,
  settings,
  close,
}: {
  initial: Service
  settings: Preferences
  close: () => void
}) {
  const list = settings.customServices || [],
    existing = list.some((x) => x.id === initial.id),
    current = initial.id === settings.defaultServiceID
  const [form, set] = useState(initial),
    [key, secret] = useState(''),
    [def, asDefault] = useState(!list.length)
  const [price, pricing] = useState(!!initial.rates),
    [normal, base] = useState(priceDraft(initial.rates)),
    [tier, extended] = useState(priceDraft(initial.longContext?.rates))
  const [cutoff, threshold] = useState(String(initial.longContext?.threshold ?? '')),
    [dual, tiered] = useState(!!initial.longContext)
  const [busy, testing] = useState(false),
    [message, show] = useState(''),
    [error, fail] = useState(''),
    [remove, confirm] = useState(false)
  const url = endpoint(form),
    same = existing && url === endpoint(initial)
  useEffect(() => {
    show('')
    fail('')
  }, [form, key, normal, tier, dual, price, cutoff])
  function change(v: Partial<Service>) {
    const next = { ...form, ...v }
    if (v.address !== undefined) {
      if (/\/responses\/?$/.test(v.address)) next.api = 'Responses'
      if (/\/chat\/completions\/?$/.test(v.address)) next.api = 'Chat Completions'
    }
    if (url && url !== endpoint(next)) secret('')
    if (existing && (next.model !== form.model || endpoint(next) !== url)) pricing(false)
    set(next)
  }
  async function run(test: boolean) {
    fail('')
    show('')
    testing(true)
    try {
      if (!url) throw Error('请检查地址与接口类型。远程服务需使用 HTTPS。')
      if (price && dual && (!/^\d+$/.test(cutoff) || Number(cutoff) < 1))
        throw Error('请输入长上下文的 token 阈值。')
      const service = {
        ...form,
        rates: price ? rates(normal) : undefined,
        longContext: price && dual ? { threshold: Number(cutoff), rates: rates(tier) } : undefined,
      }
      const msg = await call<string>(test ? 'testService' : 'saveService', {
        service: JSON.parse(JSON.stringify(service)),
        key,
        makeDefault: def,
      })
      if (test) show(msg)
      else close()
    } catch (e) {
      fail(String((e as Error).message || e))
    } finally {
      testing(false)
    }
  }
  return (
    <Modal size={590} title={existing ? '配置 AI 服务' : '添加 AI 服务'} opened onClose={close}>
      <fieldset className="stack" disabled={busy}>
        <TextInput
          label="服务名称"
          placeholder="例如，工作网关"
          value={form.name}
          onChange={(e) => change({ name: e.currentTarget.value })}
        />
        <SegmentedControl
          data={['Chat Completions', 'Responses']}
          value={form.api}
          onChange={(v) => change({ api: v as Service['api'] })}
          fullWidth
        />
        <TextInput
          label="API 地址"
          placeholder="https://api.example.com/v1"
          value={form.address}
          onChange={(e) => change({ address: e.currentTarget.value })}
        />
        <small className="url">{url || '可填 Base URL 或完整接口地址，本机服务支持 HTTP。'}</small>
        <TextInput
          label="API Key"
          type="password"
          autoComplete="new-password"
          placeholder={same ? '已保存，留空不变' : '填写密钥，免鉴权的本地服务可留空'}
          value={key}
          onChange={(e) => secret(e.currentTarget.value)}
        />
        <div className="row pair">
          <TextInput
            label="模型 ID"
            placeholder="服务商提供的模型名称"
            value={form.model}
            onChange={(e) => change({ model: e.currentTarget.value })}
          />
          <label>
            思考档次
            <select value={form.effort} onChange={(e) => change({ effort: e.target.value })}>
              {Object.entries(effortLabels).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
          </label>
        </div>
        <div className="bar">
          <b>模型单价</b>
          <small className="spacer">{price ? '美元 / 百万 tokens' : '未设置时仅记录用量'}</small>
          <Button size="xs" variant="light" onClick={() => pricing(!price)}>
            {price ? '取消计价' : '填写单价'}
          </Button>
        </div>
        {price && (
          <>
            <Prices value={normal} onChange={base} />
            <Checkbox
              label="长上下文使用另一组单价"
              checked={dual}
              onChange={(e) => tiered(e.currentTarget.checked)}
            />
            {dual && (
              <>
                <TextInput
                  label="输入超过以下 token 数时，整次请求使用下方单价"
                  value={cutoff}
                  onChange={(e) => threshold(e.currentTarget.value)}
                />
                <Prices value={tier} onChange={extended} />
              </>
            )}
            <small>有缓存读写却缺少对应价格时仅记录用量。免费请填 0。更换模型或地址后请重新确认价格。</small>
          </>
        )}
        {!current && list.length > 0 && (
          <Checkbox checked={def} onChange={(e) => asDefault(e.currentTarget.checked)} label="设为默认服务" />
        )}
        <small>测试仅发送一条简短消息，可能产生费用。本次未触发缓存不代表之后不会触发。</small>
      </fieldset>
      <div className="sticky">
        {(message || error) && <p className={error ? 'error' : 'success'}>{message || error}</p>}
        {remove ? (
          <div className="bar">
            <b>删除该服务及密钥？</b>
            <Button variant="default" onClick={() => confirm(false)}>
              取消
            </Button>
            <Button
              color="red"
              onClick={async () => {
                await call('removeService', { id: form.id })
                close()
              }}
            >
              确认删除
            </Button>
          </div>
        ) : (
          <div className="row">
            <Button loading={busy} variant="light" onClick={() => run(true)}>
              测试服务
            </Button>
            {existing && (
              <Button
                variant="subtle"
                color="red"
                disabled={busy || (current && list.length > 1)}
                title="删除默认服务前请先切换"
                onClick={() => confirm(true)}
              >
                删除
              </Button>
            )}
            <div className="spacer" />
            <Button variant="default" onClick={close}>
              取消
            </Button>
            <Button disabled={busy} onClick={() => run(false)}>
              保存
            </Button>
          </div>
        )}
      </div>
    </Modal>
  )
}

interface AppRow {
  id: string
  name: string
  bundle: string
  filename: string
  selected: boolean
  running: boolean
  inFolder: boolean
}
interface ExclusionSet {
  text: string
  folders: string[]
  rows: AppRow[]
}
function AppIcon({ id }: { id: string }) {
  const ref = useRef<HTMLSpanElement>(null)
  const [icon, setIcon] = useState('')
  useEffect(() => {
    const observer = new IntersectionObserver((entries) => {
      if (!entries.some((e) => e.isIntersecting)) return
      observer.disconnect()
      call<string>('appIcon', { id }).then(setIcon)
    })
    observer.observe(ref.current!)
    return () => observer.disconnect()
  }, [id])
  return (
    <span ref={ref} className="appIcon">
      {icon ? <img src={icon} alt="" width="30" height="30" /> : <Box size={26} />}
    </span>
  )
}
function Exclusions({ settings, windows, close }: { settings: Preferences; windows: boolean; close: () => void }) {
  const [draft, set] = useState<ExclusionSet>({
    text: settings.excluded,
    folders: settings.excludedFolders || [],
    rows: [],
  })
  const [query, search] = useState(''),
    [tab, select] = useState('全部应用'),
    [busy, loading] = useState(false)
  const fields = { text: draft.text, folders: draft.folders }
  async function load(action = 'apps', extra = {}) {
    loading(true)
    try {
      const result = await call<ExclusionSet | null>(action, { ...fields, ...extra })
      if (result) {
        set(result)
        if (action === 'pickApps') {
          select('已排除')
          search('')
        }
      }
    } finally {
      loading(false)
    }
  }
  useEffect(() => {
    load('apps', { scan: true })
  }, [])
  const q = query.toLowerCase().trim()
  const rows = draft.rows.filter(
    (a) =>
      matches(a, q) && (tab === '全部应用' || (tab === '正在运行' ? a.running : a.selected || a.inFolder)),
  )
  const folders = tab === '已排除' ? draft.folders.filter((f) => f.toLowerCase().includes(q)) : []
  return (
    <Modal opened title="排除的应用" onClose={close} size={650}>
      <div className="stack">
        <div className="row">
          <Button
            size="xs"
            variant="light"
            leftSection={<Plus size={14} />}
            disabled={busy}
            onClick={() => load('pickApps')}
          >
            添加应用…
          </Button>
          <Button
            size="xs"
            variant="default"
            leftSection={<Folder size={14} />}
            disabled={busy}
            onClick={() => load('pickApps', { folder: true })}
          >
            添加文件夹…
          </Button>
          <small>保存后停止采集，已有文字片段会保留。</small>
        </div>
        <SegmentedControl
          data={['全部应用', '正在运行', '已排除', '手动编辑']}
          value={tab}
          disabled={busy}
          onChange={(t) => {
            if (tab === '手动编辑' || t === '正在运行') load('apps', { refresh: t === '正在运行' })
            select(t)
            search('')
          }}
        />
        {tab === '手动编辑' ? (
          <Textarea
            label={windows ? '进程名称、exe 文件名或完整路径' : '应用名称或 bundle ID'}
            description="用逗号或换行分隔。文件夹请在「已排除」里移除。"
            rows={12}
            value={draft.text}
            onChange={(e) => set({ ...draft, text: e.currentTarget.value })}
          />
        ) : (
          <>
            <TextInput
              aria-label="搜索应用"
              placeholder="搜索应用名称或标识符"
              leftSection={<Search size={16} />}
              value={query}
              onChange={(e) => search(e.currentTarget.value)}
            />
            <div className="appList" key={tab} aria-busy={busy}>
              {folders.map((f) => (
                <div className="bar app" key={f}>
                  <Folder size={20} />
                  <small className="spacer">{f}</small>
                  <button
                    disabled={busy}
                    className="link"
                    onClick={() => load('apps', { folders: draft.folders.filter((x) => x !== f) })}
                  >
                    移除
                  </button>
                </div>
              ))}
              {rows.map((a) => (
                <label key={a.id} className={'app ' + (a.selected || a.inFolder ? 'excluded' : '')}>
                  <input
                    type="checkbox"
                    checked={a.selected || a.inFolder}
                    disabled={busy || a.inFolder}
                    onChange={(e) => load('toggleApp', { id: a.id, value: e.currentTarget.checked })}
                  />
                  <AppIcon id={a.id} />
                  <span className="spacer">
                    <b>{a.name}</b>
                    <small>{a.bundle || '按名称或标识匹配'}</small>
                  </span>
                  <small>{a.inFolder ? '文件夹已排除' : a.running ? '正在运行' : ''}</small>
                </label>
              ))}
              {!rows.length && !folders.length && (
                <div className="empty">
                  {busy ? '正在读取应用列表…' : '没有匹配的应用，可以从其他位置添加。'}
                </div>
              )}
            </div>
          </>
        )}
        <div className="row">
          <small className="spacer">
            {
              new Set(
                draft.text
                  .toLowerCase()
                  .split(/[，,\n]/)
                  .map((x) => x.trim())
                  .filter(Boolean),
              ).size
            }{' '}
            条匹配规则 · {draft.folders.length} 个文件夹
          </small>
          <Button variant="default" onClick={close}>
            取消
          </Button>
          <Button
            disabled={busy}
            onClick={async () => {
              await call('saveExclusions', fields)
              close()
            }}
          >
            保存
          </Button>
        </div>
      </div>
    </Modal>
  )
}
