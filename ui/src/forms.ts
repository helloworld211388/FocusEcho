import type { Preferences, Rates, Service } from './host'

export function priceDraft(r?: Rates) {
  return {
    input: String(r?.input ?? ''),
    output: String(r?.output ?? ''),
    cached: String(r?.cached ?? ''),
    write: String(r?.write ?? ''),
    shortWrite: String(r?.shortWrite ?? ''),
    longWrite: String(r?.longWrite ?? ''),
    split: r?.shortWrite != null || r?.longWrite != null,
  }
}
export type Price = ReturnType<typeof priceDraft>
export function rates(v: Price): Rates {
  function amount(value: string) {
    if (!/^\d{1,10}(\.\d{1,12})?$/.test(value.trim()))
      throw Error('请填写非负的美元单价，输入和输出价格必填。')
    return Number(value)
  }
  const opt = (x: string) => (x.trim() ? amount(x) : undefined)
  return {
    input: amount(v.input),
    output: amount(v.output),
    cached: opt(v.cached),
    ...(v.split ? { shortWrite: opt(v.shortWrite), longWrite: opt(v.longWrite) } : { write: opt(v.write) }),
  }
}
export function endpoint(s: Pick<Service, 'api' | 'address'>) {
  try {
    const u = new URL(s.address.trim())
    if (
      (u.protocol !== 'https:' &&
        !(u.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(u.hostname))) ||
      u.username ||
      u.password ||
      u.search ||
      u.hash
    )
      return ''
    const base = u.pathname.replace(/\/+$/, '') || '/v1',
      suffix = s.api === 'Responses' ? '/responses' : '/chat/completions'
    if (/\/(responses|chat\/completions)$/.test(base) && !base.endsWith(suffix)) return ''
    return u.origin + base + (base.endsWith(suffix) ? '' : suffix)
  } catch {
    return ''
  }
}

export function matches(app: { name: string; bundle: string; filename: string }, query: string) {
  const q = query.toLowerCase().trim()
  return [app.bundle, app.filename, app.name].some((v) => v.toLowerCase().includes(q))
}

export function goalLines(text: string) {
  return text.split(/\r\n?|\n/).map((line) => line.trim()).filter(Boolean)
}

type RuleLibrary = Pick<Preferences, 'rules' | 'ruleTags'>

export function tagsFor(prefs: RuleLibrary, rule: string): string[] {
  const tags = prefs.ruleTags?.[rule]
  return Array.isArray(tags) ? tags : []
}

export function tagChoices(prefs: RuleLibrary) {
  return [...new Set(prefs.rules.flatMap((rule) => tagsFor(prefs, rule)))]
}

// null shows all rules, the empty string shows just untagged rules.
export function filterRules(prefs: RuleLibrary, tag: string | null) {
  if (tag === null) return prefs.rules
  return prefs.rules.filter((rule) => {
    const tags = tagsFor(prefs, rule)
    return tag === '' ? !tags.length : tags.includes(tag)
  })
}

export function selectedRules(prefs: RuleLibrary, selection: string[]) {
  const chosen = new Set(selection)
  return prefs.rules.filter((name) => chosen.has(name))
}
