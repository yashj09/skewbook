import type { Metadata } from "next"
import Link from "next/link"

import { Button } from "@/components/ui/button"
import {
  Card,
  CardDescription,
  CardFooter,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import { THEMES, THEME_META, themePath } from "@/lib/themes"

export const metadata: Metadata = {
  title: "Compare the three looks",
  robots: { index: false },
}

export default function ThemeIndex() {
  return (
    <main className="mx-auto flex w-full max-w-5xl flex-col gap-10 px-4 py-12 sm:px-6 sm:py-16">
      <div className="flex max-w-2xl flex-col gap-3">
        <h1 className="text-4xl font-semibold tracking-tight text-balance">
          Three looks, one product
        </h1>
        <p className="text-base text-pretty text-muted-foreground">
          The same pool, trade and earn views in each look. Behaviour is identical; only the
          skin differs. Everything runs in Demo mode with simulated funds.
        </p>
      </div>
      <div className="grid gap-4 md:grid-cols-3">
        {THEMES.map((theme) => (
          <Card key={theme}>
            <CardHeader>
              <CardTitle>{THEME_META[theme].name}</CardTitle>
              <CardDescription>{THEME_META[theme].description}</CardDescription>
            </CardHeader>
            <CardFooter className="gap-2">
              <Button asChild>
                <Link href={themePath(theme)}>Open {THEME_META[theme].name}</Link>
              </Button>
              <Button asChild variant="outline">
                <Link href={themePath(theme, "trade")}>Trade</Link>
              </Button>
            </CardFooter>
          </Card>
        ))}
      </div>
    </main>
  )
}
