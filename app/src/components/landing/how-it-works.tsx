import {
  Code,
  Prose,
  Section,
  SubHeading,
} from "@/components/landing/primitives"
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import {
  Table,
  TableBody,
  TableCaption,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"

const ROLES = [
  {
    name: "Curator",
    summary: "Rebalances inside the mandate",
    body: "A person or a bot that moves the hook's liquidity. Every move must pass the mandate, and pay comes only from beating HODL.",
  },
  {
    name: "Owner",
    summary: "Changes the mandate through a timelock",
    body: "Proposes mandate changes, which wait out a timelock that gives LPs time to leave. Can lift a pause at once.",
  },
  {
    name: "Guardian",
    summary: "Can only make things stricter",
    body: "Can pause the curator, pull liquidity to idle, and change the mandate only to a stricter one.",
  },
  {
    name: "Anyone",
    summary: "Deposit, withdraw, settle",
    body: "Anyone can deposit, withdraw and settle an ended epoch. Withdrawing needs no role and no permission.",
  },
] as const

const GATES = [
  {
    gate: "maxDeviation",
    rule: "Spot is within N ticks of the oracle feed. Every deposit must pass the same gate.",
    errors: ["OracleDeviation"],
  },
  {
    gate: "Truncated tick",
    rule: "With liquidity in range, spot is within maxDeviation of the hook's own multi-block tick, which moves at most 50 ticks per observed block.",
    errors: ["OracleDeviation"],
  },
  {
    gate: "intraBlockDelta",
    rule: "With liquidity in range, spot is within N ticks of the block-open tick.",
    errors: ["IntraBlockMove"],
  },
  {
    gate: "minWidth, maxWidth",
    rule: "The new range width is inside the bounds and aligned to the tick spacing.",
    errors: ["Width", "MisalignedRange"],
  },
  {
    gate: "rebalanceBudget",
    rule: "At most N rebalances per epoch.",
    errors: ["Budget"],
  },
  {
    gate: "cooldown",
    rule: "At least N seconds between rebalances.",
    errors: ["Cooldown"],
  },
  {
    gate: "maxLossBps",
    rule: "The swap leg, on the mandate's own venue pool, returns at least 1 − maxLossBps of its input's value at the oracle.",
    errors: ["MaxLoss"],
  },
  {
    gate: "Epoch end",
    rule: "No rebalance after endsAt until someone settles the epoch.",
    errors: ["EpochOverdue"],
  },
] as const

function HowItWorks() {
  return (
    <Section
      id="how-it-works"
      eyebrow="How it works"
      title="One hook holds the liquidity, the rules and the pay"
      lead="The hook opens its own pool and is the only LP in it. LPs deposit into the hook and receive ERC-6909 shares. Four roles act on a Charter vault."
    >
      <ul className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {ROLES.map((role) => (
          <li key={role.name} className="flex">
            <Card className="w-full">
              <CardHeader>
                <CardTitle>
                  <h3>{role.name}</h3>
                </CardTitle>
                <CardDescription>{role.summary}</CardDescription>
              </CardHeader>
              <CardContent className="leading-relaxed text-muted-foreground">
                {role.body}
              </CardContent>
            </Card>
          </li>
        ))}
      </ul>

      <div className="flex flex-col gap-4">
        <SubHeading>The mandate bounds every rebalance</SubHeading>
        <Prose>
          The mandate is one <Code>Mandate</Code> value that holds every term
          LPs opted into. Each failed gate reverts with its own error. The owner
          replaces the mandate only through a timelock. The guardian&apos;s{" "}
          <Code>tighten</Code> applies at once, but only if the new mandate is
          stricter, and it cancels any pending proposal.
        </Prose>
        <Table>
          <TableCaption>
            The mandate gates enforced by MandateLib on every rebalance and swap
            leg.
          </TableCaption>
          <TableHeader>
            <TableRow>
              <TableHead scope="col">Gate</TableHead>
              <TableHead scope="col">Rule</TableHead>
              <TableHead scope="col">Error on failure</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {GATES.map((gate) => (
              <TableRow key={gate.gate}>
                <TableHead scope="row" className="font-mono text-xs">
                  {gate.gate}
                </TableHead>
                <TableCell className="min-w-64 whitespace-normal text-muted-foreground">
                  {gate.rule}
                </TableCell>
                <TableCell>
                  <span className="flex flex-wrap gap-1.5">
                    {gate.errors.map((error) => (
                      <Code key={error}>{error}</Code>
                    ))}
                  </span>
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </div>

      <div className="grid gap-4 md:grid-cols-2">
        <Card>
          <CardHeader>
            <CardTitle>
              <h3>Withdraw is never gated</h3>
            </CardTitle>
            <CardDescription>Exit rights no role can touch</CardDescription>
          </CardHeader>
          <CardContent className="flex flex-col gap-3 leading-relaxed text-muted-foreground">
            <p>
              <Code>withdraw</Code> reads no oracle, pause flag, pending mandate
              or deadline, and charges no fee. Shares are in-kind slices of the
              vault&apos;s holdings, so pool spot never prices a share.
            </p>
            <p>
              The tests withdraw while the curator is paused, with a mandate
              pending and with a stale feed. The invariant suite has every
              holder withdraw everything after each call of random sequences.
            </p>
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle>
              <h3>The pay rule is a relative high-water mark</h3>
            </CardTitle>
            <CardDescription>
              Measured against a frozen HODL basket
            </CardDescription>
          </CardHeader>
          <CardContent className="flex flex-col gap-3 leading-relaxed text-muted-foreground">
            <p>
              When a curator&apos;s tenure begins, Charter freezes the basket
              the vault holds. At each settlement it computes{" "}
              <Code>r = navEnd / hodlEnd</Code>, NAV per share over HODL per
              share, and pays only when <Code>r</Code> is above the mark:
            </p>
            <p className="overflow-x-auto rounded-lg bg-muted px-3 py-2.5 font-mono text-xs whitespace-nowrap text-foreground">
              feePaid = perfFeeBps × (r − mark) × hodlEnd
            </p>
            <p>
              The mark starts at 1. Nothing is paid at or below HODL. No
              share-price level appears in the hurdle, so a falling market does
              not block pay that beating HODL earned.
            </p>
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle>
              <h3>Escrow and clawback follow the gain</h3>
            </CardTitle>
            <CardDescription>
              Pay is kept only if the gain lasts
            </CardDescription>
          </CardHeader>
          <CardContent className="flex flex-col gap-3 leading-relaxed text-muted-foreground">
            <p>
              A paid epoch mints its fee shares to Charter&apos;s own address as
              a tranche, with the span <Code>[m0, m1]</Code> of the ratio the
              fee paid for.
            </p>
            <p>
              When <Code>r</Code> closes below the mark, each live tranche with{" "}
              <Code>m1 &gt; r</Code> burns <Code>(m1 − r) / (m1 − m0)</Code> of
              its shares, and all of them once <Code>r ≤ m0</Code>. A tranche is
              released to its curator only after <Code>vestEpochs</Code>{" "}
              settlements. A change of curator neither releases nor burns the
              escrow.
            </p>
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle>
              <h3>Settlement timing makes delay cost the curator</h3>
            </CardTitle>
            <CardDescription>
              Permissionless, and late pays nothing
            </CardDescription>
          </CardHeader>
          <CardContent className="flex flex-col gap-3 leading-relaxed text-muted-foreground">
            <p>
              <Code>settleEpoch</Code> is permissionless and reads the oracle
              when it runs. A settlement is on time within{" "}
              <Code>settlementGrace</Code> of the epoch&apos;s end.
            </p>
            <p>
              A late settlement still claws back, but it pays no fee, releases
              no tranche and earns no AUM-cap step. The cap itself grows only
              from the track record:{" "}
              <Code>aumCap = aumCapBase + aumCapStep × positiveEpochs</Code>.
            </p>
          </CardContent>
        </Card>
      </div>
    </Section>
  )
}

export { HowItWorks }
