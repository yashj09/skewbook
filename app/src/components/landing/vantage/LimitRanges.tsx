import type { LimitRange } from "./story"

/** The mandate as ranges on a scale from zero, with a dot where the pool is set now. */
export function LimitRanges({ ranges, poolName }: { ranges: LimitRange[]; poolName: string }) {
  return (
    <ul className="vl-ranges">
      {ranges.map((row) => (
        <li key={row.label} className="vl-range">
          <span className="vl-range__label" aria-hidden>
            {row.short}
          </span>
          <span className="vl-range__value num" aria-hidden>
            {row.range}
          </span>
          <span
            className="vl-range__track"
            role="img"
            aria-label={`${row.label}: ${row.range}.${
              row.currentText ? ` ${poolName} is set to ${row.currentText}.` : ""
            }`}
            style={
              {
                "--from": row.from,
                "--span": row.to - row.from,
                "--at": row.current ?? 0,
              } as React.CSSProperties
            }
          >
            <span className="vl-range__bar" />
            {row.current !== null && (
              <span className="vl-range__dot">
                <span />
              </span>
            )}
          </span>
        </li>
      ))}
    </ul>
  )
}
