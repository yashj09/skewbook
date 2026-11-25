import { liveDeployment } from "@/generated/deployments"
import { addressUrl } from "@/lib/chain"

export default function Page() {
  return (
    <main className="mx-auto flex min-h-svh max-w-2xl flex-col justify-center gap-4 p-6">
      <h1 className="text-2xl font-semibold tracking-tight">Charter</h1>
      <p className="text-muted-foreground">
        A Uniswap v4 hook for curated liquidity that pays the curator only for
        beating HODL. The landing page is on its way.
      </p>
      <p className="text-sm">
        Live on {liveDeployment.network} at{" "}
        <a
          className="font-mono underline underline-offset-4"
          href={addressUrl(liveDeployment.charter)}
        >
          {liveDeployment.charter}
        </a>
      </p>
    </main>
  )
}
