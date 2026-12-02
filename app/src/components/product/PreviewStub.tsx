import type { LucideIcon } from "lucide-react"

import { Badge } from "@/components/ui/badge"
import {
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
} from "@/components/ui/empty"

/** A clearly labelled placeholder for a view that the preview does not build. */
export function PreviewStub({
  icon: Icon,
  title,
  children,
  id,
}: {
  icon: LucideIcon
  title: string
  children: React.ReactNode
  id?: string
}) {
  return (
    <Empty id={id} className="scroll-mt-28 border">
      <EmptyHeader>
        <EmptyMedia variant="icon">
          <Icon />
        </EmptyMedia>
        <Badge variant="outline">Not built in this preview</Badge>
        <EmptyTitle>{title}</EmptyTitle>
        <EmptyDescription>{children}</EmptyDescription>
      </EmptyHeader>
    </Empty>
  )
}
