// Tasks and dates found in recordings. Run: npm run test:found
import { aiFind, ground, mergeFound, ruleFind } from '../src/lib/found.ts'

let failed = 0
const check = (name: string, ok: boolean, got?: unknown) => {
  if (!ok) (failed++, console.log(`✗ ${name}${got === undefined ? '' : `\n    got ${JSON.stringify(got)}`}`))
}
const day = (ms?: number) => (ms === undefined ? undefined : new Date(ms).toDateString())

// Recorded Tuesday, Nov 17 2026, 10:00 AM
const at = new Date(2026, 10, 17, 10, 0)
const seg = (start: number, text: string) => ({ start, end: start + 5, text })
const lecture = [
  seg(0, 'Okay everyone, let’s get started with photosynthesis.'),
  seg(12, 'The light reactions happen in the thylakoid membrane.'),
  seg(30, 'Remember to read chapter 4 before Thursday.'),
  seg(44, 'And the problem set is due Friday at 5pm,'),
  seg(50, 'so start early.'),
  seg(70, 'The midterm exam is on December 3rd.'),
  seg(95, 'I’ll show you a diagram of the Calvin cycle now.'),
  seg(120, 'Don’t forget to email your lab partner about the report.'),
]
const found = ruleFind(lecture, at)
const titles = found.map((f) => `${f.kind}:${f.title}`)

const read = found.find((f) => /chapter 4/i.test(f.title))
check('ask with a date: read chapter 4, due Thursday', !!read && read.kind === 'task' && day(read.start) === new Date(2026, 10, 19).toDateString() && read.at === 30, read)
const ps = found.find((f) => /problem set/i.test(f.title))
check('deadline becomes a task due Friday 5pm', !!ps && ps.kind === 'task' && ps.start === new Date(2026, 10, 20, 17).getTime() && ps.at === 44, ps)
const mid = found.find((f) => /midterm/i.test(f.title))
check('exam becomes an event on Dec 3', !!mid && mid.kind === 'event' && day(mid.start) === new Date(2026, 11, 3).toDateString(), mid)
const email = found.find((f) => /lab partner/i.test(f.title))
check('ask without a date', !!email && email.kind === 'task' && email.start === undefined && email.at === 120, email)
check('“I’ll show you” is not a task', !titles.some((t) => /diagram|calvin/i.test(t)), titles)
check('classroom asides are not tasks', ruleFind([seg(0, 'Please turn to page 5.'), seg(9, 'You should all see the slide now.')], at).length === 0, ruleFind([seg(0, 'Please turn to page 5.'), seg(9, 'You should all see the slide now.')], at))
check('plain teaching is not a task', !titles.some((t) => /thylakoid|photosynthesis/i.test(t)), titles)
check('every item quotes what was said', found.every((f) => f.quote.length > 5 && lecture.some((s) => f.quote.includes(s.text.slice(0, 10)))), found.map((f) => f.quote))
check('nothing found twice', new Set(titles).size === titles.length, titles)

// The assistant's lines are kept only when the transcript backs them.
const ai = aiFind(
  [
    'TASK | Read chapter four | Thursday | [00:30]',
    'TASK | Email lab partner about the report | none | [02:00]',
    'EVENT | Field trip to the aquarium | next Monday | [01:10]', // never said
    'TASK | Buy a new laptop | none | [00:12]', // never said
    'NONE',
  ].join('\n'),
  lecture,
  at,
)
check('assistant: grounded task kept, quoted at the right time', ai.some((f) => /email lab partner/i.test(f.title) && f.at === 120 && f.by === 'ai'), ai)
check('assistant: invented event dropped', !ai.some((f) => /aquarium/i.test(f.title)), ai)
check('assistant: invented task dropped', !ai.some((f) => /laptop/i.test(f.title)), ai)
check('ground: nothing for words never said', ground(lecture, 'quarterly budget review') === null)

// Merging keeps answers and doesn't double up.
const answered = found.map((f) => (/problem set/i.test(f.title) ? { ...f, state: 'dismissed' as const } : f))
const merged = mergeFound(answered, ai)
check('merge: a dismissed item stays dismissed', merged.find((f) => /problem set/i.test(f.title))?.state === 'dismissed')
check('merge: the same task from rules and the assistant is kept once', merged.filter((f) => /lab partner/i.test(f.title)).length === 1, merged.map((f) => f.title))
check('merge: sorted by when it was said', merged.every((f, i) => i === 0 || merged[i - 1].at <= f.at))

if (failed) (console.log(`\n${failed} failed`), process.exit(1))
console.log(`✓ found: all passed (${found.length} by rules, ${ai.length} by the assistant)`)
