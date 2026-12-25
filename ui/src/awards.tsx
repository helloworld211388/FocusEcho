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

type Shape = keyof typeof shapes
type Badge = {
  name: string; group: string; icon: LucideIcon; shape: Shape; stamp: string
  value: number; goal: number; unit: string; condition: string; date?: string
}

const groups = ['专注时光', '时间积累', '连续专注', '信守原则']
const sets: [string, number, LucideIcon, Shape][][] = [
  [
    ['初见晨光', 1, Sunrise, 'round'], ['扬帆起航', 7, Sailboat, 'hex'],
    ['林间新绿', 30, Sprout, 'gem'], ['百日远航', 100, Compass, 'seal'],
    ['四季同行', 365, Orbit, 'round'],
  ], [
    ['一刻千金', 1, Hourglass, 'gem'], ['细水长流', 10, Waves, 'round'],
    ['星辰大海', 50, Telescope, 'hex'], ['百炼成金', 100, Gem, 'shield'],
    ['时光典藏', 500, Crown, 'seal'],
  ], [
    ['春风三日', 3, Bird, 'hex'], ['七日如一', 7, Flame, 'seal'],
    ['日月相伴', 14, MoonStar, 'round'], ['持之以恒', 30, MountainSnow, 'shield'],
    ['百日不辍', 100, Medal, 'gem'],
  ], [
    ['一诺', 1, Feather, 'round'], ['守约人', 5, ShieldCheck, 'shield'],
    ['知行合一', 20, BookOpenCheck, 'hex'], ['言出必行', 50, HeartHandshake, 'gem'],
    ['金石之约', 100, Diamond, 'seal'],
  ],
]

function collection(counts: number[], stamps: number[]) {
  const badges: Badge[] = sets.flatMap((set, g) => set.map(([name, target, icon, shape]) => ({
    name, group: groups[g], icon, shape, value: counts[g], goal: g === 1 ? target * 60 : target,
    unit: ['天', '分钟', '天', '次'][g], stamp: target + ['D', 'H', 'D', '×'][g],
    condition: ['累计完成专注 ' + target + ' 天', '累计完成 ' + target + ' 小时专注',
      '连续 ' + target + ' 天完成专注', '累计 ' + target + ' 次在完成专注时遵守全部所选原则'][g],
  })))
  const { weeks, months } = perfectPeriods(stamps)
  function special(dates: string[], month: boolean): Badge[] {
    return (dates.length ? dates : ['']).map(date => {
      return {
        group: '完美日历', name: month ? '完美专注月' : '完美专注周', icon: month ? Crown : CalendarCheck2,
        shape: month ? 'seal' : 'hex',
        stamp: month ? 'M' : '7D', date, value: date ? 1 : 0, goal: 1, unit: '次',
        condition: (month ? '一个自然月里' : '周一到周日') + '每天至少完成一次专注',
      }
    })
  }
  return [...special(months, true), ...special(weeks, false), ...badges]
}

function Medallion({ badge }: { badge: Badge }) {
  const id = 'm' + useId().replace(/:/g, '')
  const earned = badge.value >= badge.goal
  const Icon = badge.icon, path = shapes[badge.shape]
  return (
    <svg viewBox="0 0 120 124" className={earned ? 'enamel earned' : 'enamel'} aria-hidden="true">
      <defs>
        <linearGradient id={id} x1=".3" x2=".7" y2="1">
          <stop stopColor="white"/>
          <stop offset=".48" stopColor="var(--face)"/>
          <stop offset="1" stopColor="var(--rim)"/>
        </linearGradient>
      </defs>
      <path d={path} transform="translate(0 3)" fill="var(--rim)"/>
      <path d={path} fill={'url(#' + id + ')'} stroke="var(--rim)" strokeWidth="1.5"/>
      <path d={path} transform="translate(4 4) scale(.9333)" fill="var(--face)" stroke="white" strokeWidth="2"/>
      <path d={path} transform="translate(8 8) scale(.8667)" fill="none" stroke="currentColor"
        strokeOpacity=".52" strokeDasharray="3 4" strokeWidth="1.5"/>
      <path d="M60 15L62 20L67 22L62 24L60 29L58 24L53 22L58 20Z" fill="currentColor" opacity=".75"/>
      {[-1, 1].map(n => <g key={n} transform={'translate(60 54) scale(' + n + ' 1)'} fill="currentColor" opacity=".45">
        {[0,1,2,3].map(i => <path key={i} transform={'rotate(' + (16*i - 13) + ')'}
          d="M34 8Q30 3 36 -2Q39 3 34 8Z"/>)}
      </g>)}
      <Icon x="38" y="32" size={44} strokeWidth={1.9}/>
      <path d="M34 78Q60 82 86 78L83 94Q60 100 37 94Z" fill={earned ? 'currentColor' : 'var(--rim)'}/>
      <text x="60" y="93" fill="var(--stamp)" textAnchor="middle" fontFamily="Segoe UI, sans-serif"
        fontSize="13.5" fontWeight="700" letterSpacing=".4">{badge.stamp}</text>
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
    <Modal title="勋章详情" opened={!!detail} onClose={() => show(undefined)} size={370}>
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
