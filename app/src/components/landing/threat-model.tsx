import { Section } from "@/components/landing/primitives"
import {
  Table,
  TableBody,
  TableCaption,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"

const RISKS = [
  {
    risk: "Rebalance backrun",
    bound:
      "At most 1.7 bps per rebalance on the narrowest range when the block opened at a fair price, 41.6 bps otherwise, and 166 bps per epoch. With nothing in range at spot, only the feed gate applies, so a griefer or a colluding curator reaches the 41.6 bps row at no cost.",
  },
  {
    risk: "Swap-leg bleed",
    bound:
      "Each leg may lose up to maxLossBps of what it trades, valued at the oracle. Per epoch that is at most rebalanceBudget × maxLossBps of NAV, about 2%. With the backrun, a colluding curator's worst epoch is about 3.7%. The pay rule never pays the curator for the loss, but the LPs bear it.",
  },
  {
    risk: "First-deposit sandwich",
    bound:
      "Every deposit reverts unless spot is within maxDeviation of the feed. Inside that gate, a sandwich of a balanced 200-token first deposit costs it 0.19 bps, or 0.47 bps before the pool fee the back-runner pays.",
  },
  {
    risk: "Settlement timing",
    bound:
      "The settler picks the closing price within the 1-hour grace. A later settlement pays no fee, so delay only costs the curator.",
  },
  {
    risk: "Bought capacity",
    bound:
      "A curator can buy an AUM-cap step by donating PoolManager claims worth more than the epoch's shortfall. The donation goes to the LPs.",
  },
  {
    risk: "Curator rotation",
    bound:
      "One timelocked mandate change to a fresh curator address resets the carried loss against HODL. The owner must propose it, the fresh address starts with the base cap, and LPs have the timelock to leave.",
  },
  {
    risk: "Library code",
    bound:
      "Charter's bytecode fixes only the addresses of MandateLib and PositionLib. Check the code at them against the hashes in DESIGN.md before trusting a deployment.",
  },
  {
    risk: "Tokens",
    bound:
      "Plain ERC-20s only. A fee-on-transfer or short-delivering token makes the deposit revert NotPlainErc20.",
  },
  {
    risk: "Demo oracle",
    bound:
      "The demo binds a MockOracle whose price its deployer sets. The deploy scripts refuse one off a local anvil unless CHARTER_ALLOW_MOCK_ORACLE=1 is set.",
  },
] as const

function ThreatModel() {
  return (
    <Section
      id="threat-model"
      eyebrow="Threat model"
      title="The residual risks to an LP, with their bounds"
      lead="The bounds are for the default mandate: maxDeviation 100 ticks, intraBlockDelta 20, minWidth 120, rebalanceBudget 4, maxLossBps 50 and a settlementGrace of 1 hour."
    >
      <Table>
        <TableCaption>
          What an LP is still exposed to, and how far. DESIGN.md has the
          derivations.
        </TableCaption>
        <TableHeader>
          <TableRow>
            <TableHead scope="col">Risk</TableHead>
            <TableHead scope="col">Bound</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {RISKS.map((row) => (
            <TableRow key={row.risk}>
              <TableHead
                scope="row"
                className="align-top whitespace-normal sm:whitespace-nowrap"
              >
                <span className="block py-2">{row.risk}</span>
              </TableHead>
              <TableCell className="min-w-64 leading-relaxed whitespace-normal text-muted-foreground">
                {row.bound}
              </TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
    </Section>
  )
}

export { ThreatModel }
