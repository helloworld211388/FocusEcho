import { useId, useMemo, useState } from 'react'
import { Modal } from '@mantine/core'
import {
  Bird, BookOpenCheck, CalendarCheck2, Check, Compass, Crown, Diamond, Feather, Flame, Gem,
  HeartHandshake, Hourglass, LockKeyhole, Medal, MoonStar, MountainSnow, Orbit, Sailboat,
  ShieldCheck, Sprout, Sunrise, Telescope, Waves, type LucideIcon,
} from 'lucide-react'
import { duration, Snapshot } from './host'
import { perfectPeriods } from './statistics'
import './awards.css'

const palettes = {
  azure: ['#9effff', '#299ff3', '#1358c8', '#0e317b'],
  coral: ['#ffe8a0', '#ff9065', '#e74557', '#862456'],
  emerald: ['#cbffcc', '#37d4ac', '#008c89', '#005669'],
  purple: ['#ffe1fc', '#be89ff', '#8652e5', '#492899'],
  gold: ['#fffbc1', '#ffcb50', '#ef7917', '#a53b19'],
  indigo: ['#cbe6ff', '#809dff', '#4c5bdf', '#292779'],
  rose: ['#ffe4ed', '#fb88c6', '#d23781', '#801952'],
  jade: ['#eeffad', '#98d954', '#3d9a61', '#15585d'],
}

const shapes = {
  round: 'M60 5a55 55 0 1 1 0 110a55 55 0 1 1 0-110Z',
  hex: 'M52 6Q60 2 68 6L101 25Q109 30 109 39V81Q109 90 101 95L68 114Q60 118 52 114L19 95Q11 90 11 81V39Q11 30 19 25Z',
  shield: 'M60 4Q82 14 107 19V55Q107 94 60 116Q13 94 13 55V19Q38 14 60 4Z',
  gem: 'M43 7H77Q83 7 88 12L108 32Q113 37 113 43V77Q113 83 108 88L88 108Q83 113 77 113H43Q37 113 32 108L12 88Q7 83 7 77V43Q7 37 12 32L32 12Q37 7 43 7Z',
  seal: Array.from({ length: 32 }, (_, i) => {
    const a = i * Math.PI / 16, r = i % 2 ? 52 : 57
    return (i ? 'L' : 'M') + (60 + r * Math.cos(a)).toFixed(1) + ' ' + (60 + r * Math.sin(a)).toFixed(1)
  }).join(' ') + 'Z',
}

type Color = keyof typeof palettes
type Shape = keyof typeof shapes
type Badge = {
  name: string; group: string; icon: LucideIcon; color: Color; shape: Shape; stamp: string
  value: number; goal: number; unit: string; condition: string; date?: string
}

const groups = ['专注时光', '时间积累', '连续专注', '信守原则']
const sets: [string, number, LucideIcon, Color, Shape][][] = [
  [
    ['初见晨光', 1, Sunrise, 'gold', 'round'], ['扬帆起航', 7, Sailboat, 'azure', 'hex'],
    ['林间新绿', 30, Sprout, 'emerald', 'gem'], ['百日远航', 100, Compass, 'purple', 'seal'],
    ['四季同行', 365, Orbit, 'indigo', 'round'],
  ], [
    ['一刻千金', 1, Hourglass, 'purple', 'gem'], ['细水长流', 10, Waves, 'azure', 'round'],
    ['星辰大海', 50, Telescope, 'indigo', 'hex'], ['百炼成金', 100, Gem, 'coral', 'shield'],
    ['时光典藏', 500, Crown, 'gold', 'seal'],
  ], [
    ['春风三日', 3, Bird, 'jade', 'hex'], ['七日如一', 7, Flame, 'coral', 'seal'],
    ['日月相伴', 14, MoonStar, 'purple', 'round'], ['持之以恒', 30, MountainSnow, 'azure', 'shield'],
    ['百日不辍', 100, Medal, 'gold', 'gem'],
  ], [
    ['一诺', 1, Feather, 'rose', 'round'], ['守约人', 5, ShieldCheck, 'emerald', 'shield'],
    ['知行合一', 20, BookOpenCheck, 'gold', 'hex'], ['言出必行', 50, HeartHandshake, 'indigo', 'gem'],
    ['金石之约', 100, Diamond, 'purple', 'seal'],
  ],
]

function collection(counts: number[], stamps: number[]) {
  const badges: Badge[] = sets.flatMap((set, g) => set.map(([name, target, icon, color, shape]) => ({
    name, group: groups[g], icon, color, shape, value: counts[g], goal: g === 1 ? target * 60 : target,
    unit: ['天', '分钟', '天', '次'][g], stamp: target + ['D', 'H', 'D', '×'][g],
    condition: ['累计完成专注 ' + target + ' 天', '累计完成 ' + target + ' 小时专注',
      '连续 ' + target + ' 天完成专注', '累计 ' + target + ' 次在完成专注时遵守全部所选原则'][g],
  })))
  const { weeks, months } = perfectPeriods(stamps)
  function special(dates: string[], month: boolean): Badge[] {
    const colors: Color[] = month ? ['gold', 'rose', 'purple'] : ['emerald', 'azure', 'indigo']
    return (dates.length ? dates : ['']).map(date => {
      const parts = date.split('-').map(Number)
      return {
        group: '完美日历', name: month ? '完美专注月' : '完美专注周', icon: month ? Crown : CalendarCheck2,
        color: colors[(parts[1] || 0) % colors.length], shape: month ? 'seal' : 'hex',
        stamp: month ? 'M' : '7D', date, value: date ? 1 : 0, goal: 1, unit: '次',
        condition: (month ? '一个自然月里' : '周一到周日') + '每天至少完成一次专注',
      }
    })
  }
  return [...special(months, true), ...special(weeks, false), ...badges]
}

// Each medal uses its own gradient ids so the enlarged detail view can coexist
// with the gallery. The rims, rays, wreaths and enamel are drawn at any DPI.
function Medallion({ badge }: { badge: Badge }) {
  const id = 'm' + useId().replace(/:/g, '')
  const [ice, light, middle, shade] = palettes[badge.color]
  const Icon = badge.icon, path = shapes[badge.shape]
  const fill = (key: string) => 'url(#' + id + key + ')'
  const silver = ['azure', 'indigo', 'jade', 'rose'].includes(badge.color)
  const shine = silver ? '#fbffff' : '#fff8cf'
  const metal = silver ? '#bfdbef' : '#ffd77f'
  const shadow = silver ? '#577297' : '#a95d25'
  return (
    <svg viewBox="0 0 120 124" className="enamel" aria-hidden="true">
      <defs>
        <linearGradient id={id + 'rim'} x2=".32" y2="1">
          {['#fff', metal, shine, shadow, metal, shine, shadow].map((col,i) =>
            <stop key={i} offset={[0,.16,.35,.51,.65,.82,1][i]} stopColor={col}/>)}
        </linearGradient>
        <linearGradient id={id + 'bevel'} x2=".9" y2=".88">
          {[ice, light, shade, middle, ice].map((col,i) => <stop key={i} offset={i/4} stopColor={col}/>)}
        </linearGradient>
        <radialGradient id={id + 'face'} cx=".37" cy=".16" r=".9">
          <stop stopColor={ice}/><stop offset=".36" stopColor={light}/>
          <stop offset=".8" stopColor={middle}/><stop offset="1" stopColor={shade}/>
        </radialGradient>
        <linearGradient id={id + 'glint'} x2=".55" y2="1">
          <stop stopColor="white" stopOpacity=".75"/><stop offset=".55" stopColor="white" stopOpacity=".02"/>
        </linearGradient>
        <clipPath id={id + 'cut'}><path d={path} transform="translate(6 6) scale(.9)"/></clipPath>
      </defs>
      <path d={path} transform="translate(0 3)" fill={shadow} stroke="#160e30" strokeWidth="2"/>
      <path d={path} fill={fill('rim')} stroke={shine} strokeWidth="1.1" strokeLinejoin="round"/>
      <path d={path} transform="translate(3 3) scale(.95)" fill={fill('bevel')} stroke={shadow} strokeWidth=".9"/>
      <path d={path} transform="translate(7 7) scale(.8833)" fill={fill('face')} stroke={shine} strokeWidth="1.5"/>
      <g clipPath={fill('cut')}>
        {Array.from({ length: 18 }, (_, i) => <path key={i} d="M60 56L55 -5H66Z" transform={'rotate(' + (20*i) + ' 60 56)'} fill={ice} opacity=".13"/>)}
        <path d="M0 0H120L118 43Q64 37 3 80Z" fill={fill('glint')}/>
      </g>
      <circle cx="60" cy="57" r="36" fill={shade} fillOpacity=".13" stroke={shine} strokeOpacity=".7" strokeDasharray="1 3"/>
      {[-1, 1].map(n => <g key={n} transform={'translate(60 57) scale(' + n + ' 1)'} fill={shine}>
        {[0,1,2,3,4,5].map(i => <path key={i} transform={'rotate(' + (16*i - 14) + ')'}
          d="M35 8Q31 3 37 -2Q40 3 35 8Z" fill={i % 2 ? shine : metal} stroke={shadow} strokeWidth=".3"/>)}
      </g>)}
      <Icon x="37" y="33.5" size={46} stroke={shade} strokeWidth={2.8} opacity=".72"/>
      <Icon x="37" y="31" size={46} stroke={shine} fill={metal} fillOpacity=".38" strokeWidth={1.75}/>
      <path d="M33 78Q60 83 87 78L84 94Q60 100 36 94Z" fill={shade} stroke={fill('rim')} strokeWidth="1.3"/>
      <text x="60" y="92" fill={shine} textAnchor="middle" fontFamily="Segoe UI, sans-serif" fontSize="13.5" fontWeight="800" letterSpacing=".4">{badge.stamp}</text>
      <path d="M60 14L62 19L67 21L62 23L60 28L58 23L53 21L58 19Z" fill={shine}/>
    </svg>
  )
}

function Wreath() {
  return <svg className="wreath" width="36" height="68" viewBox="0 0 36 68" aria-hidden="true">
    <path d="M34 65C2 48 5 18 25 3" stroke="currentColor" fill="none" strokeWidth="1.2"/>
    {[0,1,2,3,4,5].map(i => <g key={i} transform={'rotate(' + (i*18-46) + ' 46 34)'}>
      <path d="M11 38Q3 35 3 26Q11 29 11 38 M12 36Q20 33 20 25Q13 28 12 36" fill="currentColor"/>
    </g>)}
  </svg>
}
function subtitle(b: Badge) {
  return b.date ? b.date.replaceAll('-', '.') + (b.date.length > 7 ? ' 起' : '') : b.date === '' ? '每天完成一次专注' :
    b.unit === '分钟' ? '累计 ' + b.goal / 60 + ' 小时' :
    (b.group === '连续专注' ? '连续 ' : b.group === '信守原则' ? '守约 ' : '完成 ') + b.goal + ' ' + b.unit
}
function progress(b: Badge) {
  const value = Math.min(b.value, b.goal)
  return b.unit === '分钟' ? duration(value) + ' / ' + duration(b.goal) : value + ' / ' + b.goal + ' ' + b.unit
}
export function Awards({ s }: { s: Snapshot }) {
  const [filter, select] = useState('全部')
  const [detail, show] = useState<Badge>()
  const badges = useMemo(() => collection(s.awards!, s.completedDays || []), [s.awards, s.completedDays])
  const earned = badges.filter(b => b.value >= b.goal).length
  return <>
    <header className="trophyHeader">
      <Wreath/>
      <div><h1>我的勋章</h1><span>累计完成专注 {s.awards![0]} 天</span></div>
      <strong>{earned}</strong><Wreath/>
    </header>
    <div className="awardTabs" role="group" aria-label="勋章状态">
      {['全部', '已获得', '待解锁'].map(label =>
        <button key={label} aria-pressed={filter === label} onClick={() => select(label)}>{label}</button>)}
    </div>
    {['专注时光', '连续专注', '时间积累', '信守原则', '完美日历'].map(group => {
      const all = badges.filter(b => b.group === group)
      const list = all.filter(b => filter === '全部' || (filter === '已获得') === (b.value >= b.goal))
      if (!list.length) return null
      return <section className="medalGroup" key={group}>
        <h2>{group}<span>{all.filter(b => b.value >= b.goal).length} / {all.length}</span></h2>
        <div className="medalGrid">
          {list.map(b => {
            const unlocked = b.value >= b.goal
            return <button key={b.name + b.date} className={unlocked ? 'lit' : 'unlit'} onClick={() => show(b)}
              aria-label={b.name + '，' + (unlocked ? '已获得' : '待解锁') + '，' + subtitle(b)}>
              <div className="medalArt">
                <Medallion badge={b}/>
                <i>{unlocked ? <Check size={12} strokeWidth={3}/> : <LockKeyhole size={11}/>}</i>
              </div>
              <b>{b.name}</b><small>{subtitle(b)}</small>
              {!unlocked && b.value > 0 && <div className="medalProgress"><i style={{width: 100*b.value/b.goal+'%'}}/></div>}
            </button>
          })}
        </div>
      </section>
    })}
    {filter === '已获得' && !earned && <div className="empty">完成第一次专注，就能点亮「初见晨光」。</div>}
    {filter === '待解锁' && earned === badges.length && <div className="empty">已点亮所有勋章</div>}
    <p className="galleryNote">只有计时走完的专注才计入勋章。选了原则并且全部做到，记为一次守约。</p>
    <Modal title="勋章详情" opened={!!detail} onClose={() => show(undefined)} size={370} classNames={{ content:'medalModal', header:'medalModal' }}>
      {detail && <div className="medalDetail">
        <Medallion badge={detail}/>
        <h2>{detail.name}</h2>
        <p>{detail.condition}</p>
        {detail.date && <div>{subtitle(detail)}</div>}
        <div className="medalProgress"><i style={{width: Math.min(100,100*detail.value/detail.goal)+'%'}}/></div>
        <strong>{detail.value >= detail.goal ? '已获得' : detail.date === '' ? '待解锁' : progress(detail)}</strong>
      </div>}
    </Modal>
  </>
}
