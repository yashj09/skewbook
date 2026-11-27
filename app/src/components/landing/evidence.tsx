import { BacktestChart } from "@/components/landing/backtest-chart"
import {
  Code,
  Prose,
  Section,
  SubHeading,
} from "@/components/landing/primitives"
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import {
  Table,
  TableBody,
  TableCaption,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"
import { backtest } from "@/generated/backtest"
import { formatUsdc, headlines, strategyMeta } from "@/lib/backtest"
import { cn } from "@/lib/utils"

const capital = backtest.capitalUsdc.toLocaleString("en-US")
const [wide, narrow, moderate] = headlines
const vestTerms = {
  wide: backtest.wide.charterNetByVestEpochs,
  moderate: backtest.moderate.charterNetByVestEpochs,
}

function kept(micro: number): string {
  return formatUsdc(micro / 1_000_000)
}

const NUMERIC = "text-right font-mono tabular-nums"
const NUMERIC_HEAD =
  "h-auto min-w-20 py-2 text-right align-bottom whitespace-normal"

function Evidence() {
  return (
    <Section
      id="evidence"
      eyebrow="Backtest"
      title="What happened over seven days"
      lead="We replayed a week of ETH/USDC trades through three strategies. Simply holding the tokens beat all three. Charter’s manager kept no fee in any of them."
    >
      <BacktestChart />

      <details className="rounded-2xl border bg-card px-4 sm:px-6">
        <summary className="cursor-pointer rounded-md py-4 font-medium focus-visible:outline-2 focus-visible:outline-ring">
          Backtest data and methodology
        </summary>
        <div className="flex flex-col gap-6 pb-6">
          <Prose>
            The backtest replays 76,802 Unichain ETH/USDC trades from November
            10–17, 2026. It compares a 5% cut of gross trading fees, a{" "}
            {backtest.perfFeeBps / 100}% share-price high-water-mark fee and
            Charter’s {backtest.perfFeeBps / 100}% fee with a{" "}
            {backtest.vestEpochs}-epoch escrow.
          </Prose>
          <Table>
            <TableCaption>
              Headline numbers for the week, in USDC per {capital} USDC
              deposited.
            </TableCaption>
            <TableHeader>
              <TableRow>
                <TableHead scope="col">Strategy</TableHead>
                <TableHead scope="col" className={NUMERIC_HEAD}>
                  Gross fee income
                </TableHead>
                <TableHead scope="col" className={NUMERIC_HEAD}>
                  LP − HODL, week
                </TableHead>
                <TableHead scope="col" className={NUMERIC_HEAD}>
                  5% of gross fees
                </TableHead>
                <TableHead scope="col" className={NUMERIC_HEAD}>
                  Share-price HWM fee
                </TableHead>
                <TableHead scope="col" className={NUMERIC_HEAD}>
                  Charter, net of clawback
                </TableHead>
                <TableHead scope="col" className={NUMERIC_HEAD}>
                  Charter before clawback
                </TableHead>
                <TableHead scope="col" className={NUMERIC_HEAD}>
                  Epochs the ratio fell
                </TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {headlines.map((row) => (
                <TableRow key={row.key}>
                  <TableHead scope="row">
                    <span className="flex flex-col gap-0.5 py-1">
                      <span>{strategyMeta[row.key].name}</span>
                      <span className="text-xs font-normal text-muted-foreground">
                        {strategyMeta[row.key].detail}
                      </span>
                    </span>
                  </TableHead>
                  <TableCell className={NUMERIC}>
                    {formatUsdc(row.grossFeeIncome)}
                  </TableCell>
                  <TableCell className={NUMERIC}>
                    {formatUsdc(row.lpMinusHodl)}
                  </TableCell>
                  <TableCell className={NUMERIC}>
                    {formatUsdc(row.gross5pct)}
                  </TableCell>
                  <TableCell className={NUMERIC}>
                    {formatUsdc(row.shareHwm)}
                  </TableCell>
                  <TableCell className={cn(NUMERIC, "font-semibold")}>
                    {formatUsdc(row.charterNet)}
                  </TableCell>
                  <TableCell className={NUMERIC}>
                    {formatUsdc(row.charterBeforeClawback)}
                  </TableCell>
                  <TableCell className={NUMERIC}>
                    {row.epochsRatioFell} of {row.epochs}
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>

          <ul className="flex max-w-3xl list-disc flex-col gap-2 pl-5 text-[0.9375rem] leading-relaxed text-muted-foreground">
            <li>
              Charter never paid in an epoch where the vault was behind the
              week&apos;s HODL or where its ratio fell: 0 of 14 and 0 of 11
              epochs across the three strategies.
            </li>
            <li>
              On day 2, ETH fell and NAV per share fell for every vault. Wide
              and moderate still gained on HODL, and Charter paid them 0.14 and
              1.06. The share-price HWM fee paid nothing that day, because NAV
              per share was below its day-1 peak.
            </li>
            <li>
              Every Charter fee was paid at a ratio peak on day 1 or 2. Every
              vault fell below parity by day 4, and by then the clawback had
              burned every fee.
            </li>
          </ul>

          <div id="caveats" className="flex scroll-mt-20 flex-col gap-4">
            <SubHeading>What the backtest does not show</SubHeading>
            <div className="grid gap-4 lg:grid-cols-3">
              <Alert role="note" className="content-start">
                <AlertTitle>It is one falling week</AlertTitle>
                <AlertDescription>
                  One week, one pool, one direction (ETH −12.4%, one up day).
                  The result for rising markets is unmeasured, beyond day 1. So
                  is the cost of the escrow to a curator whose gains hold: in a
                  rising week, a {backtest.vestEpochs}-epoch term would pay
                  nothing until day 8. The week also does not show the
                  share-price HWM paying while LPs trail HODL; on day 1 all
                  three vaults were ahead of HODL.
                </AlertDescription>
              </Alert>
              <Alert role="note" className="content-start">
                <AlertTitle>
                  The clawback result depends on the vesting term
                </AlertTitle>
                <AlertDescription>
                  It held in this week at a term of 3 epochs or more. With a
                  1-epoch term the curator keeps {kept(vestTerms.wide[1].kept)}{" "}
                  (wide) and {kept(vestTerms.moderate[1].kept)} (moderate); with
                  2 epochs, {kept(vestTerms.wide[2].kept)} and{" "}
                  {kept(vestTerms.moderate[2].kept)}. A gain that holds for the
                  whole term and is given back afterwards is not clawed back.
                </AlertDescription>
              </Alert>
              <Alert role="note" className="content-start">
                <AlertTitle>
                  The clawback returns the fee; it does not make the LPs whole
                </AlertTitle>
                <AlertDescription>
                  All three vaults lost to HODL:{" "}
                  {formatUsdc(Math.abs(wide.lpMinusHodl))},{" "}
                  {formatUsdc(Math.abs(narrow.lpMinusHodl))} and{" "}
                  {formatUsdc(Math.abs(moderate.lpMinusHodl))}. The clawback
                  only means the LPs paid nothing on top of that.
                </AlertDescription>
              </Alert>
            </div>
            <Prose>
              The method, every assumption and its bias are in{" "}
              <Code>replay/BACKTEST.md</Code>. To rebuild every output from the
              committed swap CSV, run <Code>./replay/reproduce.sh</Code>.
            </Prose>
          </div>
        </div>
      </details>
      <Prose>
        This replay covers one pool in one falling week. Taking back a fee does
        not undo the vault’s losses.
      </Prose>
    </Section>
  )
}

export { Evidence }
