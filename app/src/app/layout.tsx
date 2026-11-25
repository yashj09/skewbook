import type { Metadata } from "next"
import { Geist, Geist_Mono } from "next/font/google"

import "./globals.css"
import { SiteFooter } from "@/components/site-footer"
import { SiteHeader } from "@/components/site-header"
import { ThemeProvider } from "@/components/theme-provider"
import { Web3Provider } from "@/components/web3-provider"
import { cn } from "@/lib/utils"

const fontSans = Geist({ subsets: ["latin"], variable: "--font-sans" })

const fontMono = Geist_Mono({
  subsets: ["latin"],
  variable: "--font-mono",
})

export const metadata: Metadata = {
  title: {
    default: "Charter: curated liquidity that pays only for beating HODL",
    template: "%s | Charter",
  },
  description:
    "Charter is a Uniswap v4 hook for curated liquidity that pays the curator only for beating HODL.",
}

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode
}>) {
  return (
    <html
      lang="en"
      suppressHydrationWarning
      className={cn(
        "font-sans antialiased",
        fontSans.variable,
        fontMono.variable
      )}
    >
      <body>
        <ThemeProvider>
          <Web3Provider>
            <a
              href="#content"
              className="sr-only rounded-md bg-background px-3 py-2 text-sm focus-visible:not-sr-only focus-visible:fixed focus-visible:top-3 focus-visible:left-3 focus-visible:z-50 focus-visible:ring-3 focus-visible:ring-ring/50"
            >
              Skip to content
            </a>
            <SiteHeader />
            <div id="content">{children}</div>
            <SiteFooter />
          </Web3Provider>
        </ThemeProvider>
      </body>
    </html>
  )
}
