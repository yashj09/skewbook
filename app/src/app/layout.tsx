import type { Metadata } from "next"
import { Geist, Geist_Mono } from "next/font/google"

import "./globals.css"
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
    default: "SkewBook | Self-Rebalancing Curated Market Making on Uniswap v4",
    template: "%s | SkewBook",
  },
  description:
    "Avellaneda–Stoikov curated market-making hook on Uniswap v4 with Pyth pricing and Unichain Flashblock volatility.",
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
            <div id="content">{children}</div>
          </Web3Provider>
        </ThemeProvider>
      </body>
    </html>
  )
}
