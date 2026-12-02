import type { Metadata, Viewport } from "next"
import { Geologica } from "next/font/google"

import "./globals.css"
import { SiteFooter } from "@/components/site/SiteFooter"
import { TopNav } from "@/components/site/TopNav"
import { Toaster } from "@/components/ui/sonner"
import { TooltipProvider } from "@/components/ui/tooltip"
import { Web3Provider } from "@/components/web3-provider"
import { DemoStateProvider } from "@/lib/desk-state"
import { cn } from "@/lib/utils"

// SHRP is Geologica's sharpness axis: 100 on headings, 0 on body text.
const geologica = Geologica({
  subsets: ["latin"],
  axes: ["SHRP"],
  variable: "--font-vantage",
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
  themeColor: "#0b1014",
  colorScheme: "dark",
}

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode
}>) {
  return (
    <html lang="en" className={cn("dark font-sans antialiased", geologica.variable)}>
      <body>
        <Web3Provider>
          <TooltipProvider>
            <DemoStateProvider>
              <div className="flex min-h-svh flex-col">
                <TopNav />
                {children}
                <SiteFooter />
              </div>
              <Toaster position="bottom-center" />
            </DemoStateProvider>
          </TooltipProvider>
        </Web3Provider>
      </body>
    </html>
  )
}
