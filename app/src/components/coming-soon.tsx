import Link from "next/link"
import { ArrowLeftIcon, HammerIcon } from "lucide-react"

import { Button } from "@/components/ui/button"
import {
  Empty,
  EmptyContent,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
} from "@/components/ui/empty"

function ComingSoon({
  title,
  description,
  children,
}: {
  title: string
  description: string
  children?: React.ReactNode
}) {
  return (
    <main className="mx-auto flex min-h-[70svh] max-w-6xl px-4 py-16 sm:px-6">
      <Empty>
        <EmptyHeader>
          <EmptyMedia variant="icon">
            <HammerIcon />
          </EmptyMedia>
          <EmptyTitle>
            <h1>{title}</h1>
          </EmptyTitle>
          <EmptyDescription>{description}</EmptyDescription>
        </EmptyHeader>
        <EmptyContent>
          {children}
          <Button asChild variant="outline">
            <Link href="/">
              <ArrowLeftIcon data-icon="inline-start" />
              Back to the overview
            </Link>
          </Button>
        </EmptyContent>
      </Empty>
    </main>
  )
}

export { ComingSoon }
