import { useRef } from 'react'
import { TextInput } from '@mantine/core'
import { PencilLine, Plus, X } from 'lucide-react'
import { goalLines } from './forms'

export function GoalEditor({ items, change, start, planLabel, togglePlan }: {
  items: string[]
  change: (next: string[]) => void
  start: () => void
  planLabel: string
  togglePlan: () => void
}) {
  const inputs = useRef<(HTMLInputElement | null)[]>([])
  function edit(index: number, remove: number, values: string[], cursor: number) {
    const next = [...items]
    next.splice(index, remove, ...values)
    change(next)
    requestAnimationFrame(() => inputs.current[cursor]?.focus())
  }
  function add() {
    if (!items[items.length - 1].trim()) inputs.current[items.length - 1]?.focus()
    else edit(items.length, 0, [''], items.length)
  }
  return (
    <>
      <div className="bar">
        <h2>这次想完成什么？</h2>
        <div className="row">
          <button className="link" onClick={add}><Plus size={16} />添加目标</button>
          <button className="link" onClick={togglePlan}><PencilLine size={15} />{planLabel}</button>
        </div>
      </div>
      <div className="goalFields">
        {items.map((value, i) => (
          <div className="row" key={i}>
            {items.length > 1 && <span className="goalNumber">{i + 1}</span>}
            <TextInput
              ref={(field) => { inputs.current[i] = field }}
              className="spacer"
              size="md"
              placeholder={i ? '下一项目标' : '例如，写完论文的实验分析'}
              aria-label={'专注目标 ' + (i + 1)}
              value={value}
              onChange={(e) => change(items.map((text, j) => i === j ? e.currentTarget.value : text))}
              onPaste={(e) => {
                const text = e.clipboardData.getData('text')
                if (!/[\r\n]/.test(text)) return
                e.preventDefault()
                const field = e.currentTarget
                const lines = goalLines(value.slice(0, field.selectionStart ?? 0) + text + value.slice(field.selectionEnd ?? value.length))
                if (lines.length) edit(i, 1, lines, i + lines.length - 1)
              }}
              onKeyDown={(e) => {
                if (e.key !== 'Enter' || e.nativeEvent.isComposing || e.keyCode === 229) return
                e.preventDefault()
                if (e.metaKey || e.ctrlKey) start()
                else if (i < items.length - 1) inputs.current[i + 1]?.focus()
                else add()
              }}
            />
            {items.length > 1 && (
              <button className="icon" aria-label={'移除目标 ' + (i + 1)}
                onClick={() => edit(i, 1, [], Math.min(i, items.length - 2))}>
                <X size={16} />
              </button>
            )}
          </div>
        ))}
      </div>
    </>
  )
}

export function GoalList({ goal, history = false }: { goal: string; history?: boolean }) {
  const items = goalLines(goal)
  const Title = history ? 'h1' : 'h2'
  if (items.length <= 1) return <Title>{goal}</Title>
  return (
    <section className="goalList">
      <Title>本次目标 · {items.length} 项</Title>
      <ol>{items.map((text, i) => <li key={i}><span className="goalNumber">{i + 1}</span>{text}</li>)}</ol>
    </section>
  )
}
