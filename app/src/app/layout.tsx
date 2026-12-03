import type { Metadata, Viewport } from "next"
import { Geist, Geist_Mono } from "next/font/google"

import "./globals.css"
import { SiteFooter } from "@/components/site/SiteFooter"
import { TopNav } from "@/components/site/TopNav"
import { ThemeProvider } from "@/components/theme-provider"
import { Toaster } from "@/components/ui/sonner"
import { TooltipProvider } from "@/components/ui/tooltip"
import { Web3Provider } from "@/components/web3-provider"
import { DeskProvider } from "@/lib/desk-state"
import { cn } from "@/lib/utils"

const geistSans = Geist({
  subsets: ["latin"],
  variable: "--font-geist-sans",
  display: "swap",
})
const geistMono = Geist_Mono({
  subsets: ["latin"],
  variable: "--font-geist-mono",
  display: "swap",
})

const TITLE = "SkewBook: a Uniswap v4 pool that rebalances itself"
const DESCRIPTION =
  "Its price leans away from whichever token the vault holds too much of, so traders rebalance it. Live on Unichain Sepolia, with a Demo mode that needs no wallet."

export const metadata: Metadata = {
  title: { default: TITLE, template: "%s · SkewBook" },
  description: DESCRIPTION,
  applicationName: "SkewBook",
  openGraph: {
    type: "website",
    siteName: "SkewBook",
    title: TITLE,
    description: DESCRIPTION,
    locale: "en_US",
  },
  twitter: { card: "summary", title: TITLE, description: DESCRIPTION },
}

export const viewport: Viewport = {
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#fbfbfd" },
    { media: "(prefers-color-scheme: dark)", color: "#121317" },
  ],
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
        geistSans.variable,
        geistMono.variable
      )}
    >
      <body>
        <ThemeProvider>
          <Web3Provider>
            <TooltipProvider>
              <DeskProvider>
                <div className="flex min-h-svh flex-col">
                  <TopNav />
                  {children}
                  <SiteFooter />
                </div>
                <Toaster position="bottom-center" />
              </DeskProvider>
            </TooltipProvider>
          </Web3Provider>
        </ThemeProvider>
      </body>
    </html>
  )
}
