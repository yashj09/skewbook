"use client"

import * as React from "react"

import { cn } from "@/lib/utils"
import type { ThemeKey } from "@/lib/themes"

/**
 * Wrapper that carries `data-theme` and the theme's font variables.
 *
 * Tooltips render in a portal under <body>, outside this wrapper, so the same attribute
 * and font classes are mirrored onto <html> while the theme is mounted.
 */
export function ThemeRoot({
  theme,
  fontClassName,
  children,
}: {
  theme: ThemeKey
  fontClassName: string
  children: React.ReactNode
}) {
  React.useLayoutEffect(() => {
    const root = document.documentElement
    const previous = root.dataset.theme
    const fontClasses = fontClassName.split(" ").filter(Boolean)
    root.dataset.theme = theme
    root.classList.add(...fontClasses)
    return () => {
      if (previous === undefined) delete root.dataset.theme
      else root.dataset.theme = previous
      root.classList.remove(...fontClasses)
    }
  }, [theme, fontClassName])

  return (
    <div
      data-theme={theme}
      className={cn("min-h-svh bg-background font-sans text-foreground", fontClassName)}
    >
      {children}
    </div>
  )
}
