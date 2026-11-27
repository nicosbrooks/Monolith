import { format, isSameYear } from 'date-fns'
import { CalendarDays, ListChecks } from 'lucide-react'
import { useStore } from '../store'
import type { Found, Item } from '../types'
import { formatDuration } from '../lib/util'
import { eventColor } from '../lib/dates'
import { putNewTask, removeTask } from '../lib/tasks'
import { openMenu } from './Overlays'
import { toast } from './Toast'

/** Change one found item on a recording, reading the latest copy so two quick answers don't undo each other. */
function setFound(itemId: string, id: string, patch: Partial<Found>) {
  const st = useStore.getState()
  const lec = st.items.find((i) => i.id === itemId)?.lecture
  if (!lec?.found) return
  st.updateItem(itemId, { lecture: { ...lec, found: lec.found.map((f) => (f.id === id ? { ...f, ...patch } : f)) } })
}

const whenOf = (f: Found) => {
  if (f.start === undefined) return ''
  const d = new Date(f.start)
  const day = format(d, isSameYear(d, new Date()) ? 'EEE, MMM d' : 'EEE, MMM d, yyyy')
  return `${f.kind === 'task' ? 'Due ' : ''}${day}${f.allDay === false ? ` · ${format(d, 'h:mm a')}` : ''}`
}

/** Yes: make the task or event, linked back to this recording and the moment it was said. Undo takes it back. */
function acceptFound(item: Item, f: Found) {
  const st = useStore.getState()
  let madeId: string
  if (f.kind === 'task') {
    madeId = putNewTask({ title: f.title, due: f.start, allDay: f.start === undefined ? undefined : f.allDay, docId: item.id, at: f.at, quote: f.quote }).id
  } else {
    const start = f.start ?? Date.now()
    madeId = st.addEvent({ title: f.title, start, end: f.end ?? start + 3600e3, allDay: f.allDay, color: eventColor({ title: f.title }), linkedItemId: item.id, notes: `“${f.quote}” (${item.title || 'Recording'}, ${formatDuration(f.at)})` }).id
  }
  setFound(item.id, f.id, { state: 'added', madeId })
  toast(f.kind === 'task' ? 'Added to Tasks' : 'Added to Calendar', {
    action: {
      label: 'Undo',
      run: () => {
        if (f.kind === 'task') removeTask(madeId)
        else useStore.getState().deleteEvent(madeId)
        setFound(item.id, f.id, { state: 'new', madeId: undefined })
      },
    },
  })
}

/** No: hide it. Undo brings it back. */
function dismissFound(item: Item, f: Found) {
  setFound(item.id, f.id, { state: 'dismissed' })
  toast('Dismissed', { action: { label: 'Undo', run: () => setFound(item.id, f.id, { state: 'new' }) } })
}

/**
 * Tasks and dates found in a recording, each with the words that were said and when. Two choices per row: add it, or
 * dismiss it. The list only shows what's still waiting for an answer, so it disappears once everything is answered.
 */
export function FoundList({ item, onSeek }: { item: Item; onSeek: (seconds: number) => void }) {
  const waiting = (item.lecture?.found ?? []).filter((f) => f.state === 'new')
  if (!waiting.length) return null
  return (
    <section className="fd" aria-label="Found in this recording">
      <h2 className="fd-head">
        Found in this recording <small>{waiting.length}</small>
      </h2>
      {waiting.map((f) => {
        const Icon = f.kind === 'task' ? ListChecks : CalendarDays
        const yes = f.kind === 'task' ? 'Add task' : 'Add to calendar'
        const when = whenOf(f)
        return (
          <div
            key={f.id}
            className="fd-row"
            onContextMenu={(e) =>
              openMenu(e, [
                { label: yes, icon: Icon, run: () => acceptFound(item, f) },
                { label: `Go to ${formatDuration(f.at)}`, run: () => onSeek(f.at) },
                'sep' as const,
                { label: 'Dismiss', run: () => dismissFound(item, f) },
              ])
            }
          >
            <Icon className="fd-icon" size={15} strokeWidth={1.8} aria-hidden="true" />
            <div className="fd-main">
              <div className="fd-title">
                <span>{f.title}</span>
                {when && <time className="hm-due">{when}</time>}
              </div>
              <button className="fd-quote" onClick={() => onSeek(f.at)} title={`Go to ${formatDuration(f.at)} in the recording`}>
                <span className="rc-ts">{formatDuration(f.at)}</span>
                <q>{f.quote}</q>
              </button>
            </div>
            <div className="fd-acts">
              <button className="btn sm" onClick={() => dismissFound(item, f)}>Dismiss</button>
              <button className="btn sm primary" onClick={() => acceptFound(item, f)}>{yes}</button>
            </div>
          </div>
        )
      })}
    </section>
  )
}
