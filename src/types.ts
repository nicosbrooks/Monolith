/** `note` is legacy: notes were merged into docs. Older data and older devices may still send it; it's turned into `doc` on the way in. */
export type ItemKind = 'note' | 'doc' | 'lecture'

export interface Segment {
  start: number // seconds
  end: number
  text: string
}

export interface LectureData {
  duration: number
  transcript: Segment[]
  hasAudio: boolean
  status: 'idle' | 'recording' | 'transcribing' | 'done'
  course?: string
  /** Tasks and dates found in the transcript, waiting for a yes or no (lib/found.ts). */
  found?: Found[]
  /** Which transcript `found` was last read from, so a new transcript is read again. */
  foundSig?: string
}

/**
 * Something said in a recording that looks like a task or a date. It always quotes the line it came from and when
 * it was said, and it is only offered: nothing is added until someone says yes.
 */
export interface Found {
  id: string
  kind: 'task' | 'event'
  title: string
  /** When it's due (task) or starts (event). */
  start?: number
  end?: number
  allDay?: boolean
  /** Seconds into the recording, and the words said there. */
  at: number
  quote: string
  state: 'new' | 'added' | 'dismissed'
  /** The task or event made from it, so Undo can take it back. */
  madeId?: string
  by: 'rule' | 'ai'
}

export interface Item {
  id: string
  kind: ItemKind
  title: string
  content: string // HTML
  folderId: string | null
  parentId: string | null // nested docs
  emoji?: string
  pinned: boolean
  tags: string[]
  createdAt: number
  updatedAt: number
  deletedAt?: number
  eventId?: string
  lecture?: LectureData
  /** Set when this doc is backed by a file in a connected source */
  sourceId?: string
  file?: FileMeta
}

export type SourceKind = 'folder' | 'gdrive' | 'github'

export interface Source {
  id: string
  kind: SourceKind
  name: string
  lastSync?: number
  config: {
    owner?: string
    repo?: string
    branch?: string
    base?: string // sub-folder inside the repo
    rootId?: string // Drive folder id
    readOnly?: boolean
  }
}

export interface FileMeta {
  path?: string // relative to the source root; unset until first written
  lastPath?: string // where it lived before it was deleted, so a restore puts it back
  rev?: string // provider revision (mtime, Drive version, git blob sha)
  id?: string // Drive file id
  dir?: boolean
  baseHtml: string // content as last synced, to detect local edits
  baseTitle: string
  front?: string // YAML front matter, preserved verbatim
  h1?: boolean // title lives in a leading "# " line (else it is the file name)
  conflict?: boolean
  error?: string
  pulls?: number // bumps when remote content replaces the local copy
}

export interface Folder {
  id: string
  name: string
  icon?: string
}

export interface CalEvent {
  id: string
  title: string
  start: number
  end: number
  color: string
  allDay?: boolean
  location?: string
  notes?: string
  linkedItemId?: string
  /** Set on events from a subscribed calendar (read-only). */
  calId?: string
  /** A series: this event happens again and again (lib/repeat.ts). `start` and `end` are its first time. */
  repeat?: Repeat
  /** Starts of the dates a series doesn't happen on (deleted or moved one at a time). */
  skip?: number[]
  /** On an occurrence handed out by `expandEvents`: the stored series it came from. Never stored. */
  seriesId?: string
}

export interface Repeat {
  every: 'day' | 'weekday' | 'week' | '2weeks' | 'month' | 'year'
  /** The last time it can start; unset repeats forever. */
  until?: number
}

/**
 * A to-do. Tasks are their own records, not lines pulled out of docs: a checklist in a doc stays part of that doc.
 * A task can name a doc it belongs with (`docId`); the doc opens from it, and it doesn't change the doc.
 */
export interface Task {
  id: string
  title: string
  done: boolean
  /** Start of the day (all-day) or the exact time it's due. */
  due?: number
  allDay?: boolean
  /** A few lines of detail, plain text. */
  notes?: string
  docId?: string
  /** Made from a recording (`docId`): how many seconds in it was said, and the words. */
  at?: number
  quote?: string
  createdAt: number
  updatedAt: number
  /** When it was checked off. */
  doneAt?: number
}

export type Section = 'home' | 'tasks' | 'docs' | 'lectures' | 'calendar' | 'vault' | 'trash'

export interface Suggestion {
  id: string
  icon: 'calendar' | 'check' | 'sparkles' | 'clock' | 'book' | 'list'
  title: string
  detail?: string
  action?: { label: string; run: () => void }
  source: 'rule' | 'ai'
  /** Calendar suggestions: what, when and exactly where it was found, so Home can show its source. */
  found?: { what: string; when: string; itemId: string; docTitle: string; line: string; add: () => string }
}
