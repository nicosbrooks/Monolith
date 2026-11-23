/** How full something is, as a thin ring that fills clockwise: like a chat's context meter. Monochrome until it's
 *  nearly full (then it warns). `value` is 0 to 1. */
export function UsageRing({ value, size = 16, label }: { value: number; size?: number; label?: string }) {
  const v = Math.max(0, Math.min(1, value || 0))
  const stroke = size <= 18 ? 2 : 3
  const r = (size - stroke) / 2
  const c = 2 * Math.PI * r
  // Anything at all shows a sliver, so "something is waiting" never reads as empty.
  const shown = v > 0 ? Math.max(v, 0.04) : 0
  return (
    <svg className={`usage-ring${v >= 0.9 ? ' warn' : ''}`} width={size} height={size} viewBox={`0 0 ${size} ${size}`} role="img" aria-label={label ?? `${percent(v)} full`}>
      <circle cx={size / 2} cy={size / 2} r={r} fill="none" strokeWidth={stroke} className="usage-ring-track" />
      <circle
        cx={size / 2}
        cy={size / 2}
        r={r}
        fill="none"
        strokeWidth={stroke}
        strokeLinecap="round"
        strokeDasharray={`${shown * c} ${c}`}
        transform={`rotate(-90 ${size / 2} ${size / 2})`}
        className="usage-ring-fill"
      />
    </svg>
  )
}

export const percent = (v: number) => (v > 0 && v < 0.01 ? '<1%' : `${Math.round(v * 100)}%`)
