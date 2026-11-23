import { useLink, type Held } from '../link/link'
import { UsageRing, percent } from './UsageRing'

/** How full a pairing's cloud cache is (0 to 1), or 0 when nothing's known yet. */
export const fullness = (h?: Held) => (h && h.max ? (h.full === 'full' ? 1 : h.bytes / h.max) : 0)

/**
 * The rail's cloud-cache meter: only while edits wait in the cloud for a phone, a ring for how full the fullest
 * cache is, like a chat's context meter. Opens Your phone, where it can be emptied.
 */
export function CacheRow({ wide, done }: { wide: boolean; done: () => void }) {
  const pairings = useLink((s) => s.pairings)
  const held = useLink((s) => s.held)
  const waiting = pairings.map((p) => held[p.room]).filter((h): h is Held => !!h && (h.n > 0 || !!h.full))
  if (!waiting.length) return null
  const top = waiting.reduce((m, h) => Math.max(m, fullness(h)), 0)
  const n = waiting.reduce((m, h) => m + h.n, 0)
  const what = `${n} ${n === 1 ? 'edit waits' : 'edits wait'} for your phone · cloud cache ${percent(top)} full`
  return (
    <button className="rl-row rl-cache" onClick={() => (useLink.setState({ open: true }), done())} aria-label={what}>
      <span className="rl-ico"><UsageRing value={top} size={17} label={`Cloud cache ${percent(top)} full`} /></span>
      {wide && <span className="rl-name">Cloud cache</span>}
      {wide && <span className="rl-kbd rl-pct">{percent(top)}</span>}
    </button>
  )
}
