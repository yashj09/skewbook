export default function Page() {
  return (
    <main className="mx-auto flex min-h-dvh max-w-6xl items-center justify-center px-4 py-12">
      <div className="space-y-2 text-center">
        <p className="font-mono text-xs tracking-wider text-muted-foreground uppercase">
          Uniswap v4 · Unichain Sepolia
        </p>
        <h1 className="text-3xl font-semibold tracking-tight">SkewBook</h1>
        <p className="max-w-md text-sm text-muted-foreground">
          Self-rebalancing curated market making powered by Avellaneda–Stoikov
          skewed quotes. Desk UI wiring in progress.
        </p>
      </div>
    </main>
  )
}
