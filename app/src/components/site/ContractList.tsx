import { ExternalLinkIcon } from "lucide-react"

import { buildContracts, shortAddress, type ContractRow } from "@/components/landing/facts"
import { cn } from "@/lib/utils"

function ContractLink({ row, full }: { row: ContractRow; full: boolean }) {
  return (
    <a
      href={row.href}
      target="_blank"
      rel="noreferrer"
      aria-label={`${row.name} on Uniscan: ${row.address}`}
      className="group/contract flex items-baseline justify-between gap-4 rounded-sm py-2 text-sm outline-none focus-visible:ring-3 focus-visible:ring-ring/50"
    >
      <span className="flex min-w-0 flex-col">
        <span className="text-foreground">{row.name}</span>
        <span className="text-xs text-muted-foreground">{row.role}</span>
      </span>
      <span
        className={cn(
          "inline-flex shrink-0 items-center gap-2 text-muted-foreground tabular-nums transition-colors group-hover/contract:text-primary",
          full && "break-all"
        )}
      >
        {full ? row.address : shortAddress(row.address)}
        <ExternalLinkIcon aria-hidden className="size-3.5 shrink-0" />
      </span>
    </a>
  )
}

/** Every deployed Unichain Sepolia contract, the three pools first, each linked to Uniscan. */
export function ContractList({ full = false, className }: { full?: boolean; className?: string }) {
  const { pools, others } = buildContracts()
  return (
    <ul className={cn("flex flex-col divide-y divide-border", className)}>
      {[...pools, ...others].map((row) => (
        <li key={row.address}>
          <ContractLink row={row} full={full} />
        </li>
      ))}
    </ul>
  )
}
