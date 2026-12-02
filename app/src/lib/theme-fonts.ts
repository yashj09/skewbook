import { Geologica, Wix_Madefor_Display, Wix_Madefor_Text } from "next/font/google"

import type { ThemeKey } from "@/lib/themes"

/*
 * Each theme's faces. Hybrid keeps the Geist already loaded by the root layout.
 * `preload: false` keeps the @font-face rules but stops the other themes' files from
 * being fetched on a page that does not use them.
 */
const duskDisplay = Wix_Madefor_Display({
  subsets: ["latin"],
  variable: "--font-dusk-display",
  display: "swap",
  preload: false,
})

const duskText = Wix_Madefor_Text({
  subsets: ["latin"],
  variable: "--font-dusk-text",
  display: "swap",
  preload: false,
})

// SHRP is Geologica's "sharpness" axis: the theme sets it to 100 on headings and 0 on body text.
const vantage = Geologica({
  subsets: ["latin"],
  axes: ["SHRP"],
  variable: "--font-vantage",
  display: "swap",
  preload: false,
})

/** Space-separated class names that define each theme's font variables. */
export const THEME_FONT_CLASS: Record<ThemeKey, string> = {
  hybrid: "",
  dusk: `${duskDisplay.variable} ${duskText.variable}`,
  vantage: vantage.variable,
}
