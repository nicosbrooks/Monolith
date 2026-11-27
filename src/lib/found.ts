import type { Found, Segment } from '../types'
import { findDatedCommitments, parseQuickEvent } from './dates.ts'

// Tasks and dates said out loud in a recording. Two readers fill the same list:
//  - rules (`ruleFind`): instant, private, and work before any model is loaded. They look for dated commitments
//    ("the essay is due Friday") and plain asks ("remember to read chapter 4").
//  - the assistant (`aiFind`): its lines are only kept when they can be traced to words in the transcript
//    (`ground`), so it can't add something nobody said.
// Every item quotes the transcript line and its time. Relative dates are read from when the recording was made,
// not from today, so "due Friday" in last Tuesday's class means that Friday.

const STOP = new Set('the a an and or but to of in on at by for with from this that these those it its is are was were be been i you we they he she my your our their me us them do does did have has had will would can could should just so then there here about into over up out not no yes ok okay all any some what when where which who how also very really get got go going'.split(' '))
const words = (s: string) => s.toLowerCase().replace(/[^a-z0-9' ]+/g, ' ').split(/\s+/).filter((w) => w.length > 2 && !STOP.has(w))
export const keyOf = (title: string) => words(title).join(' ')

const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1)
const tidy = (s: string) => cap(s.replace(/\s+/g, ' ').replace(/^[\s,.;:–—-]+|[\s,.;:–—-]+$/g, '').trim())
const fid = (kind: string, title: string, at: number) => `${kind}:${Math.round(at)}:${keyOf(title).slice(0, 40)}`

/** Phrases that ask someone to do something. What follows is the task. */
const ASK = /\b(?:remember to|don['’]?t forget to|make sure (?:to|you)|you(?:['’]ll)? (?:need|have) to|we need to|action item:?|follow up (?:with|on)|for homework,?|as homework,?|your homework is to|i(?:['’]ll| will) send(?: you)?)\s+(.{6,140})/i

/** Read a transcript with rules. `recordedAt` is when the recording was made. */
export function ruleFind(transcript: Segment[], recordedAt: Date): Found[] {
  const out: Found[] = []
  const seen = new Set<string>()
  const push = (f: Found) => {
    const k = `${f.kind}:${keyOf(f.title)}`
    if (!keyOf(f.title) || seen.has(k)) return
    seen.add(k)
    out.push(f)
  }
  for (let i = 0; i < transcript.length; i++) {
    const seg = transcript[i]
    // Speech is cut into short lines that can split a sentence, so read each line with the next one.
    const text = [seg.text, transcript[i + 1]?.text].filter(Boolean).join(' ')
    for (const p of findDatedCommitments(text, recordedAt)) {
      // Only take it from this line if the line holds the start of the sentence; the next line gets its own turn.
      if (!seg.text.includes((p.line ?? '').slice(0, 12))) continue
      const kind = p.due ? 'task' : 'event'
      push({ id: fid(kind, p.title, seg.start), kind, title: tidy(p.title), start: p.start.getTime(), end: kind === 'event' ? p.end.getTime() : undefined, allDay: p.allDay, at: seg.start, quote: quoteOf(transcript, i, p.line), state: 'new', by: 'rule' })
    }
    const m = seg.text.match(ASK) ?? (transcript[i + 1] && !ASK.test(transcript[i + 1].text) ? text.match(ASK) : null)
    if (m && seg.text.includes(m[0].slice(0, Math.min(12, m[0].length)))) {
      const clause = m[1].split(/(?<=[.!?])\s|\b(?:and then|but|because|so that|okay|alright)\b/i)[0]
      const when = parseQuickEvent(clause, recordedAt)
      const title = tidy(when && !when.repeat ? when.title || clause : clause)
      if (words(title).length < 2 || title.length > 90) continue
      push({ id: fid('task', title, seg.start), kind: 'task', title, start: when && !when.repeat ? when.start.getTime() : undefined, allDay: when && !when.repeat ? when.allDay : undefined, at: seg.start, quote: quoteOf(transcript, i, m[0]), state: 'new', by: 'rule' })
    }
  }
  return out
}

/** The words to quote: the sentence it was found in, or the line and the next one, kept short. */
function quoteOf(transcript: Segment[], i: number, line?: string) {
  const q = (line || [transcript[i].text, transcript[i + 1]?.text].filter(Boolean).join(' ')).replace(/\s+/g, ' ').trim()
  return q.length > 160 ? `${q.slice(0, 157).replace(/\s+\S*$/, '')}…` : q
}

/** What the assistant is asked for, one per line, so a small model can't wander. */
export const AI_FIND_PROMPT = `List every task someone was asked to do and every dated event (deadline, exam, meeting) actually said in this transcript. One per line, exactly:
TASK | what to do | when it's due, or none | [mm:ss]
EVENT | what it is | when | [mm:ss]
Use the time in brackets from the transcript line where it was said. Write NONE if there are none. Don't invent anything.`

/** Read the assistant's lines, keeping only those that can be found in the transcript. */
export function aiFind(answer: string, transcript: Segment[], recordedAt: Date): Found[] {
  const out: Found[] = []
  for (const raw of answer.split('\n')) {
    const cols = raw.replace(/^[\s*•-]+/, '').split('|').map((c) => c.trim())
    const kind = /^task$/i.test(cols[0]) ? 'task' : /^event$/i.test(cols[0]) ? 'event' : null
    if (!kind || cols.length < 3 || !cols[1]) continue
    const ts = cols.slice(2).join(' ').match(/\[?(\d{1,2}):(\d{2})(?::(\d{2}))?\]?\s*$/)
    const at = ts ? (ts[3] ? Number(ts[1]) * 3600 + Number(ts[2]) * 60 + Number(ts[3]) : Number(ts[1]) * 60 + Number(ts[2])) : undefined
    const whenText = (ts ? cols[2].replace(ts[0], '') : cols[2]).trim()
    const hit = ground(transcript, `${cols[1]} ${/^none$/i.test(whenText) ? '' : whenText}`, at)
    if (!hit) continue
    const when = whenText && !/^(none|n\/a|-)$/i.test(whenText) ? parseQuickEvent(`${cols[1]} ${whenText}`, recordedAt) : null
    if (kind === 'event' && !when) continue // an event needs a date
    const title = tidy(when?.title || cols[1])
    if (!keyOf(title)) continue
    out.push({ id: fid(kind, title, hit.at), kind, title, start: when?.start.getTime(), end: kind === 'event' ? when?.end.getTime() : undefined, allDay: when?.allDay, at: hit.at, quote: hit.quote, state: 'new', by: 'ai' })
  }
  return out
}

/**
 * Where in the transcript something was said: the line (with its neighbours) sharing the most words with it, near
 * the time given if there is one. Null when too few of its words were said anywhere close, so a guess is dropped.
 */
export function ground(transcript: Segment[], phrase: string, at?: number): { at: number; quote: string } | null {
  const want = new Set(words(phrase))
  if (!want.size) return null
  let best: { i: number; score: number } | null = null
  for (let i = 0; i < transcript.length; i++) {
    if (at !== undefined && Math.abs(transcript[i].start - at) > 90) continue
    const near = new Set(words([transcript[i - 1]?.text, transcript[i].text, transcript[i + 1]?.text].filter(Boolean).join(' ')))
    const own = new Set(words(transcript[i].text))
    let score = 0
    for (const w of want) score += own.has(w) ? 1 : near.has(w) ? 0.5 : 0
    if (score > 0 && (!best || score > best.score)) best = { i, score }
  }
  if (!best || best.score / want.size < 0.4 || best.score < 1) return null
  return { at: transcript[best.i].start, quote: quoteOf(transcript, best.i) }
}

/**
 * Add newly found items to what's already there. Items already answered (added or dismissed) stay as they are, and
 * the same thing found twice (by rules and by the assistant, or on a second read) is kept once.
 */
export function mergeFound(have: Found[] = [], fresh: Found[]): Found[] {
  const out = [...have]
  for (const f of fresh) {
    const k = keyOf(f.title)
    const twin = out.find((o) => o.kind === f.kind && (keyOf(o.title) === k || overlap(o.title, f.title) >= 0.6) && Math.abs(o.at - f.at) < 120)
    if (!twin) out.push(f)
  }
  return out.sort((a, b) => a.at - b.at)
}

function overlap(a: string, b: string) {
  const x = new Set(words(a))
  const y = words(b)
  if (!x.size || !y.length) return 0
  return y.filter((w) => x.has(w)).length / Math.max(x.size, y.length)
}

/** Which transcript a list was read from. */
export const transcriptSig = (t: Segment[]) => `${t.length}:${t[t.length - 1]?.start ?? 0}:${t.reduce((n, s) => n + s.text.length, 0)}`
