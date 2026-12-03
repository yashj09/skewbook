"use client"

import { ThemeProvider as NextThemesProvider } from "next-themes"

/** Light, dark, or the visitor's system setting, stored per browser. */
export function ThemeProvider({ children }: { children: React.ReactNode }) {
  return (
    <NextThemesProvider attribute="class" defaultTheme="system" enableSystem disableTransitionOnChange>
      {children}
    </NextThemesProvider>
  )
}
