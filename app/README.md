# Charter web app

Next.js (App Router), React 19, Tailwind v4, shadcn/ui, wagmi and viem. Self-contained: Vercel builds
from this directory and never needs Foundry.

```sh
pnpm install
pnpm dev      # http://localhost:3000
pnpm gen      # needs Foundry: rebuilds src/generated/ from ../out, ../deployments and ../replay/out
pnpm check    # gen, generated files unchanged, typecheck, lint, vitest, next build
```

`src/generated/` is committed. Run `pnpm gen` after any contract, deployment or backtest change.
