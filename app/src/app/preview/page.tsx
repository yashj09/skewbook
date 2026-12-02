import Link from "next/link"
import { ArrowRightIcon } from "lucide-react"

import { Button } from "@/components/ui/button"
import {
  Card,
  CardContent,
  CardDescription,
  CardFooter,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"

const DIRECTIONS = [
  {
    href: "/preview/hybrid",
    name: "Hybrid",
    description:
      "Top navigation with focused views, and the interactive price-lean demo as the first screen.",
    tradeOff:
      "Explains the idea and still feels like a product, but the home page carries the most content.",
  },
  {
    href: "/preview/trade",
    name: "Trade-first",
    description: "A centred swap card as the home screen, like Uniswap or Jupiter.",
    tradeOff:
      "Familiar and quick to build, but the idea is easy to miss if the strip above the card is skipped.",
  },
  {
    href: "/preview/story",
    name: "Story-first",
    description:
      "One scrolling page with no tabs: the idea, a trade, earning, proof, then safety.",
    tradeOff:
      "Clearest for a first-time visitor, but long, and it reads less like a working product.",
  },
  {
    href: "/preview/earn",
    name: "Earn-first",
    description: "Three vaults as the home screen, like Aave. Each opens a vault page.",
    tradeOff:
      "Fits liquidity providers best, but the price-lean idea sits one click away from the first screen.",
  },
] as const

export default function PreviewIndex() {
  return (
    <main className="mx-auto flex max-w-4xl flex-col gap-10 px-4 py-12 sm:px-6 sm:py-16">
      <div className="flex max-w-2xl flex-col gap-3">
        <h1 className="text-4xl font-semibold tracking-tight text-balance">
          Four directions for SkewBook
        </h1>
        <p className="text-base text-pretty text-muted-foreground">
          Each link opens the real first screen of one direction, running on the demo pricing
          engine. Views a direction does not build yet are marked as such.
        </p>
      </div>

      <div className="grid gap-4 sm:grid-cols-2">
        {DIRECTIONS.map((d) => (
          <Card key={d.href}>
            <CardHeader>
              <CardTitle>{d.name}</CardTitle>
              <CardDescription>{d.description}</CardDescription>
            </CardHeader>
            <CardContent>
              <p className="text-sm text-pretty">
                <span className="font-medium">Trade-off: </span>
                {d.tradeOff}
              </p>
            </CardContent>
            <CardFooter className="mt-auto">
              <Button asChild variant="outline">
                <Link href={d.href}>
                  Open {d.name}
                  <ArrowRightIcon data-icon="inline-end" />
                </Link>
              </Button>
            </CardFooter>
          </Card>
        ))}
      </div>
    </main>
  )
}
