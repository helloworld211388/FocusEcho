import { useState } from 'react'
import { Button, Checkbox, Modal, TagsInput, TextInput } from '@mantine/core'
import { BookOpenCheck, CheckCheck, ChevronRight, Plus, Tags, Trash2 } from 'lucide-react'
import { call, navigate, Preferences } from './host'
import { filterRules, selectedRules, tagChoices, tagsFor } from './forms'

function Filters({ prefs, tag, change }: {
  prefs: Preferences
  tag: string | null
  change: (tag: string | null) => void
}) {
  const labels = tagChoices(prefs)
  if (!labels.length) return null
  const choices: (string | null)[] = [null, ...labels]
  if (filterRules(prefs, '').length) choices.push('')
  return (
    <div className="tagFilters" role="group" aria-label="按标签筛选">
      {choices.map((option) => (
        <button key={JSON.stringify(option)} aria-pressed={tag === option} onClick={() => change(option)}>
          {option === null ? '全部' : option === '' ? '未添加标签' : option}
        </button>
      ))}
    </div>
  )
}

function RuleText({ rule, prefs }: { rule: string; prefs: Preferences }) {
  const tags = tagsFor(prefs, rule)
  return (
    <div className="spacer">
      <div className="ruleName">{rule}</div>
      {tags.length > 0 && <div className="ruleTags">{tags.map((tag) => <span key={tag}>{tag}</span>)}</div>}
    </div>
  )
}

export function RulePicker({ prefs, value, change }: {
  prefs: Preferences
  value: string[]
  change: (rules: string[]) => void
}) {
  // The modal edits a temporary copy. Only the confirmation button updates the draft.
  const [pending, edit] = useState<string[] | null>(null)
  const [tag, filter] = useState<string | null>(null)
  const visible = filterRules(prefs, tag)
  const checked = selectedRules(prefs, pending ?? [])
  const hidden = checked.filter((rule) => !visible.includes(rule)).length
  function open() {
    if (!prefs.rules.length) return navigate('我的原则')
    filter(null)
    edit(value)
  }
  return (
    <>
      <button className="rule ruleLink" onClick={open}>
        <BookOpenCheck size={17} />
        <b>{value.length ? '本次原则 · ' + value.length + ' 条' : '选择本次原则'}</b>
        <span>{value.join('、') || (prefs.rules.length ? '可按标签筛选，不选则不评估原则' : '先去添加原则和标签')}</span>
        <ChevronRight size={16} />
      </button>
      <Modal opened={pending !== null} onClose={() => edit(null)} title="选择本次原则" size="lg">
        <div className="stack">
          <Filters prefs={prefs} tag={tag} change={filter} />
          <div className="bar">
            <span className="hint">已选 {checked.length} 条{hidden ? '，其中其他分组 ' + hidden + ' 条' : ''}</span>
            <div className="row">
              <button className="link" onClick={() => edit(visible)}>{tag === null ? '全选' : '只选这组'}</button>
              <button className="link" disabled={!checked.length} onClick={() => edit([])}>清空</button>
            </div>
          </div>
          <div className="ruleOptions" key={tag === null ? 'all' : 'tag-' + tag}>
            {visible.map((rule) => (
              <label className="ruleOption" key={rule}>
                <Checkbox
                  aria-label={rule}
                  checked={checked.includes(rule)}
                  onChange={(e) => edit(e.currentTarget.checked ? [...checked, rule] : checked.filter((r) => r !== rule))}
                />
                <RuleText rule={rule} prefs={prefs} />
              </label>
            ))}
          </div>
          <div className="bar">
            <button className="link" onClick={() => navigate('我的原则')}>管理原则与标签</button>
            <div className="row">
              <Button variant="default" onClick={() => edit(null)}>取消</Button>
              <Button onClick={() => { change(checked); edit(null) }}>
                {checked.length ? '确认选择 · ' + checked.length + ' 条' : '本次不选原则'}
              </Button>
            </div>
          </div>
        </div>
      </Modal>
    </>
  )
}

function TagField({ prefs, tags, change }: {
  prefs: Preferences
  tags: string[]
  change: (tags: string[]) => void
}) {
  return (
    <TagsInput
      aria-label="原则标签"
      leftSection={<Tags size={16} />}
      placeholder={tags.length ? '' : '添加标签（可选），如 vibecoding、写作'}
      data={tagChoices(prefs)}
      value={tags}
      onChange={change}
      splitChars={[',', '，', '、']}
      comboboxProps={{ withinPortal: false }}
      clearable
    />
  )
}

export function Rules({ prefs, onRemove }: { prefs: Preferences; onRemove: (name: string) => void }) {
  const [draft, set] = useState('')
  const [tags, setTags] = useState<string[]>([])
  const [editing, edit] = useState<{ rule: string; tags: string[] } | null>(null)
  const [tag, filter] = useState<string | null>(null)
  const valid = !!draft.trim() && !prefs.rules.includes(draft.trim())
  const current = tag !== null && !filterRules(prefs, tag).length ? null : tag
  async function add() {
    if (!valid) return
    await call('saveRule', { rule: draft.trim(), tags })
    set('')
    setTags([])
    filter(null)
  }
  return (
    <>
      <header>
        <h1>我的原则</h1>
        <span className="meta">{prefs.rules.length} 条</span>
      </header>
      <div className="block">
        <h2>给下一次专注定个约定</h2>
        <div className="row add">
          <TextInput
            aria-label="新原则"
            placeholder="例如，开始工作前先列出计划"
            value={draft}
            onChange={(e) => set(e.currentTarget.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.nativeEvent.isComposing && e.keyCode !== 229) add()
            }}
          />
          <Button leftSection={<Plus size={15} />} onClick={add} disabled={!valid}>添加</Button>
        </div>
        <TagField prefs={prefs} tags={tags} change={setTags} />
        <div className="hint">用回车或逗号分隔标签。开始专注前，选择这次要遵守的原则。</div>
      </div>
      <div className="stack library">
        <Filters prefs={prefs} tag={current} change={filter} />
        {filterRules(prefs, current).map((rule) => (
          <div className="block bar ruleCard" key={rule}>
            <CheckCheck size={19} />
            <RuleText prefs={prefs} rule={rule} />
            <button className="link" aria-label={'编辑标签 ' + rule}
              onClick={() => edit({ rule, tags: tagsFor(prefs, rule) })}>
              <Tags size={15} />{tagsFor(prefs, rule).length ? '编辑标签' : '添加标签'}
            </button>
            <button
              aria-label={'删除原则 ' + rule}
              className="icon"
              onClick={async () => { await call('removeRule', { rule }); onRemove(rule) }}
            >
              <Trash2 size={17} />
            </button>
          </div>
        ))}
      </div>
      {!prefs.rules.length && (
        <div className="block">
          <h2>试试这些原则</h2>
          {['开始工作前先写计划', '修改代码后运行测试', '结束前记下下一步'].map((t) => (
            <button className="link" key={t} onClick={() => set(t)}><Plus size={16} />{t}</button>
          ))}
        </div>
      )}
      <Modal title="编辑标签" opened={!!editing} onClose={() => edit(null)}>
        {editing && (
          <div className="stack">
            <p>{editing.rule}</p>
            <TagField prefs={prefs} tags={editing.tags} change={(tags) => edit({ ...editing, tags })} />
            <div className="hint">可以选用已有标签，也可以输入后按回车创建。移除全部标签会保留原则。</div>
            <div className="actions">
              <Button variant="default" onClick={() => edit(null)}>取消</Button>
              <Button onClick={async () => { await call('saveRule', editing); edit(null); filter(null) }}>保存标签</Button>
            </div>
          </div>
        )}
      </Modal>
    </>
  )
}
