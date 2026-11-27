import { TextLink } from "@/components/landing/primitives"
import { GITHUB_URL } from "@/lib/site"

const CREDITS = [
  {
    name: "uniswapfoundation/v4-template",
    href: "https://github.com/uniswapfoundation/v4-template",
    note: "the starting point: Foundry layout, CI workflow and test utilities",
  },
  {
    name: "OpenZeppelin uniswap-hooks",
    href: "https://github.com/OpenZeppelin/uniswap-hooks",
    note: "v1.2.1 as a submodule. Charter uses its Math library and does not inherit BaseHook",
  },
  {
    name: "Uniswap v4-core",
    href: "https://github.com/Uniswap/v4-core",
    note: "and v4-periphery: ERC-6909, HookMiner, LiquidityAmounts and the pool libraries",
  },
  {
    name: "hookmate",
    href: "https://github.com/akshatmittal/hookmate",
    note: "the router interface and address constants",
  },
  {
    name: "forge-std",
    href: "https://github.com/foundry-rs/forge-std",
    note: "the test and script base. The demo tokens are solmate's MockERC20",
  },
] as const

const PRIOR_ART = [
  "Morpho vault roles: owner, curator and guardian, with a timelock on changes that add risk.",
  "Charm and Arrakis rebalance guards: spot checked against a TWAP or an oracle, and bounded swap slippage.",
  "High-water-mark performance fees on share price, as Enzyme and dHEDGE charge them. Charter does not claim performance fees as new.",
] as const

function SiteFooter() {
  return (
    <footer className="border-t bg-muted/30">
      <div className="mx-auto flex max-w-6xl flex-col gap-8 px-4 py-12 text-sm sm:px-6">
        <details>
          <summary className="w-fit cursor-pointer rounded-sm font-medium focus-visible:outline-2 focus-visible:outline-ring">
            Credits and prior art
          </summary>
          <div className="mt-4 grid gap-6 text-muted-foreground md:grid-cols-2">
            <ul className="space-y-2">
              {CREDITS.map((credit) => (
                <li key={credit.name}>
                  <TextLink href={credit.href}>{credit.name}</TextLink>,{" "}
                  {credit.note}.
                </li>
              ))}
            </ul>
            <ul className="space-y-2">
              {PRIOR_ART.map((item) => (
                <li key={item}>{item}</li>
              ))}
            </ul>
          </div>
        </details>
        <div className="flex flex-col gap-2 text-muted-foreground sm:flex-row sm:items-center sm:justify-between">
          <p>
            Charter, a Uniswap v4 hook. MIT licensed. The demo runs on a testnet
            with test tokens.
          </p>
          <TextLink href={GITHUB_URL}>Source on GitHub</TextLink>
        </div>
      </div>
    </footer>
  )
}

export { SiteFooter }
