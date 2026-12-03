import type { NextConfig } from "next"

const nextConfig: NextConfig = {
  // The five product pages became one app page and a curator page.
  redirects() {
    return [
      { source: "/trade", destination: "/app", permanent: false },
      { source: "/earn", destination: "/app?tab=pool", permanent: false },
      { source: "/activity", destination: "/app", permanent: false },
      { source: "/performance", destination: "/#results", permanent: false },
    ]
  },
}

export default nextConfig
