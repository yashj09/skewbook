/** The three looks compared under /t/<theme>. Behaviour is identical; only the skin differs. */
export const THEMES = ["hybrid", "dusk", "vantage"] as const

export type ThemeKey = (typeof THEMES)[number]

export const THEME_META: Record<
  ThemeKey,
  { name: string; description: string; darkOnly: boolean }
> = {
  hybrid: {
    name: "Hybrid",
    description: "The current look: Geist, a blue signal, light and dark.",
    darkOnly: false,
  },
  dusk: {
    name: "Dusk",
    description: "Dark slate, smoked-glass panels with a lit top edge, a periwinkle signal and an apricot one.",
    darkOnly: true,
  },
  vantage: {
    name: "Vantage",
    description: "Blue-black ground, light sharp-cornered type, hairline frames with corner ticks and one lime signal.",
    darkOnly: true,
  },
}

export function isThemeKey(value: string): value is ThemeKey {
  return (THEMES as readonly string[]).includes(value)
}

/** `/t/<theme>` plus an optional sub-path such as `trade`. */
export function themePath(theme: ThemeKey, sub?: string): string {
  return sub ? `/t/${theme}/${sub}` : `/t/${theme}`
}
