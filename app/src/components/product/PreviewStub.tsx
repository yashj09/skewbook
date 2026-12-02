import type { LucideIcon } from "lucide-react"

import { Badge } from "@/components/ui/badge"
import {
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
} from "@/components/ui/empty"

/** A clearly labelled placeholder for a view that is built once, for the look that is chosen. */
export function PreviewStub({
  icon: Icon,
  title,
  children,
  id,
  badge = "Built for the theme you choose",
}: {
  icon: LucideIcon
  title: string
  children: React.ReactNode
  id?: string
  badge?: string
}) {
  return (
    <Empty id={id} className="scroll-mt-28 border">
      <EmptyHeader>
        <EmptyMedia variant="icon">
          <Icon />
        </EmptyMedia>
        <Badge variant="outline">{badge}</Badge>
        <EmptyTitle>{title}</EmptyTitle>
        <EmptyDescription>{children}</EmptyDescription>
      </EmptyHeader>
    </Empty>
  )
}
