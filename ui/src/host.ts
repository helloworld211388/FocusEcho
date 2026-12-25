export type Page = '专注' | '工作记录' | '成长报告' | '我的原则' | '勋章' | '设置'
export interface Rates {
  input: number
  output: number
  cached?: number
  write?: number
  shortWrite?: number
  longWrite?: number
}
export interface Service {
  id: string
  name: string
  address: string
  api: 'Responses' | 'Chat Completions'
  effort: string
  model: string
  rates?: Rates
  longContext?: { threshold: number; rates: Rates }
}
export interface Charge {
  id: string
  sessionID?: string
  date: number
  model: string
  serviceName?: string
  kindLabel: string
  amount?: string
  priceNote?: string
  cacheSummary: string
  ordinary?: number
  tokens?: { input: number; output: number; shortWrites: number; longWrites: number; untimedWrites?: number }
}
export interface Usage {
  readable: boolean
  items: Charge[]
  reviews?: string[]
  periods: { name: string; ids: string[]; unpriced: number; total: string }[]
}
export interface Preferences {
  online: boolean
  finish: string
  record: boolean
  multiDisplay?: boolean
  rules: string[]
  ruleTags?: Record<string, string[]>
  useHistory: boolean
  customServices?: Service[]
  defaultServiceID?: string
  excluded: string
  excludedFolders?: string[]
}
export interface Work {
  id: string
  goals: string[]
  start: number
  review: string
  rules: string[]
  judgments: { result: string; manual?: string; reason: string }[]
  timeline: {
    archivedCount?: number
    textReadings: number
    entries: {
      id: string
      second: number
      app: string
      window: string
      source: string
      excerpt: string
      display?: string
      ambient?: boolean
    }[]
  }
  chat: { id: string; user: boolean; text: string }[]
}
export interface RuleHistory {
  name: string
  kept: number
  missed: number
  unknown: number
}
export interface Snapshot {
  platform?: 'windows'
  draft?: { goals: string[]; minutes: string; selectedRules: string[] }
  growth?: {
    from: string
    through: string
    days: number
    total: number
    completed: number
    entries: { id: string; goal: string; spent: number; completed: boolean; date: string }[]
    rules: RuleHistory[]
    months: {
      name: string
      count: number
      completed: number
      total: number
      switches: number
      observed: number
      rules: Record<string, RuleHistory>
    }[]
  }
  growthChat?: Work['chat']
  growthWaiting?: boolean
  growthCalls?: number
  growthError?: string
  calls?: number
  pageSize?: number
  page: Page
  remaining: number
  status: string
  notice: string
  todayCount: number
  todaySpent: number
  settings: Preferences
  visuals: boolean
  service: string
  canReview: boolean
  screen: boolean
  ax: boolean
  exclusionCount: number
  awards?: number[]
  completedDays?: number[]
  active?: { goals: string[]; rules: string[]; seconds: number; paused: boolean; entries: number }
  sessions?: {
    id: string
    goal: string
    start: number
    spent: number
    completed: boolean
    review: string
    fee: string
    waiting: boolean
  }[]
  work?: Work
  usage?: Usage
  failure?: string
}

type RequestBody = Record<string, unknown>
interface Port {
  postMessage: (data: RequestBody) => Promise<unknown>
}
declare global {
  interface Window {
    webkit?: { messageHandlers?: { focusEcho?: Port } }
    focusEchoHost?: Port
    focusEchoUpdate: (value: Snapshot) => void
    focusEchoTick?: (timer: Pick<Snapshot, 'remaining' | 'active' | 'status'>) => void
  }
}
export function call<T = boolean>(action: string, args: RequestBody = {}): Promise<T> {
  const host = window.focusEchoHost || window.webkit?.messageHandlers?.focusEcho
  if (!host) return Promise.reject(new Error('无法连接桌面应用。'))
  return host.postMessage({ ...args, action }) as Promise<T>
}
export function navigate(page: Page, id?: string) {
  return call('navigate', id ? { page, id } : { page })
}
export function clock(seconds: number) {
  return String(Math.floor(seconds / 60)).padStart(2, '0') + ':' + String(seconds % 60).padStart(2, '0')
}
export function chartLabel(seconds: number) {
  if (!seconds) return ''
  return seconds < 60 ? duration(seconds) : Math.floor(seconds / 60) + ' 分'
}
export function duration(seconds: number) {
  const mins = Math.floor(seconds / 60)
  if (!mins) return seconds > 0 ? seconds + ' 秒' : '0 分钟'
  return (mins >= 60 ? Math.floor(mins / 60) + ' 小时 ' : '') + (mins % 60 ? (mins % 60) + ' 分钟' : '')
}
export function stamp(ms: number, date = true) {
  const d = new Date(ms)
  return (
    (date ? d.getMonth() + 1 + ' 月 ' + d.getDate() + ' 日  ' : '') +
    d.toLocaleTimeString('zh-CN', { hour: '2-digit', minute: '2-digit', hour12: false })
  )
}
