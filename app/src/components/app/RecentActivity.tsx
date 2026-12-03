"use client"

import { ExternalLinkIcon } from "lucide-react"

import { buildActivityRows } from "@/lib/activity"
import { useDesk } from "@/lib/desk-state"

const SHOWN = 5

/** The last few things that happened on the pools: Demo actions, or on-chain events with links. */
export function RecentActivity({ className }: { className?: string }) {
  const { mode, sim, live } = useDesk()
  const rows =
    mode === "demo"
      ? buildActivityRows({ mode: "demo", tape: sim.tape })
      : buildActivityRows({ mode: "testnet", tape: live.tape })
  if (rows.length === 0) return null

  return (
    <section aria-labelledby="recent-title" className={className}>
      <h2 id="recent-title" className="px-1 pb-2 text-sm font-medium text-muted-foreground">
        Recent activity
      </h2>
      <ul className="flex flex-col divide-y divide-border">
        {rows.slice(0, SHOWN).map((row) => (
          <li key={row.id} className="flex items-start justify-between gap-4 px-1 py-3 text-sm">
            <span className="flex min-w-0 flex-col gap-0.5">
              <span className="text-pretty">{row.summary}</span>
              <span className="text-xs text-muted-foreground">
                {row.kind} · {row.pool}
              </span>
            </span>
            {row.href && (
              <a
                href={row.href}
                target="_blank"
                rel="noreferrer"
                aria-label="View on Uniscan"
                className="mt-0.5 shrink-0 rounded-sm text-muted-foreground outline-none hover:text-foreground focus-visible:ring-3 focus-visible:ring-ring/50"
              >
                <ExternalLinkIcon aria-hidden className="size-4" />
              </a>
            )}
          </li>
        ))}
      </ul>
    </section>
  )
}
