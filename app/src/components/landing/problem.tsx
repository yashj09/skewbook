import { Prose, Section } from "@/components/landing/primitives"
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import { formatUsdc, headline } from "@/lib/backtest"

const narrow = headline("narrow")

function Problem() {
  return (
    <Section
      id="problem"
      eyebrow="The problem"
      title="Managers get paid when LPs trail holding"
      lead="Liquidity managers are usually paid in one of two ways, and neither asks whether the LPs would have done better holding the two tokens."
    >
      <div className="grid gap-4 md:grid-cols-2">
        <Card>
          <CardHeader>
            <CardTitle>
              <h3>A cut of gross fee income</h3>
            </CardTitle>
            <CardDescription>
              Paid in every epoch that earns fees
            </CardDescription>
          </CardHeader>
          <CardContent className="leading-relaxed text-muted-foreground">
            The manager is paid in every epoch that earns fees, including epochs
            where the position lost more to price moves than it earned. In the
            replayed week below, a churning strategy earned{" "}
            <strong className="font-medium text-foreground">
              {formatUsdc(narrow.grossFeeIncome)} USDC
            </strong>{" "}
            of fees per 1,000 USDC deposited and ended{" "}
            <strong className="font-medium text-foreground">
              {formatUsdc(Math.abs(narrow.lpMinusHodl))} USDC behind HODL
            </strong>
            . A 5% cut still paid its manager{" "}
            <strong className="font-medium text-foreground">
              {formatUsdc(narrow.gross5pct)}
            </strong>
            .
          </CardContent>
        </Card>
        <Card>
          <CardHeader>
            <CardTitle>
              <h3>A fee above a share-price high-water mark</h3>
            </CardTitle>
            <CardDescription>A hurdle with no HODL benchmark</CardDescription>
          </CardHeader>
          <CardContent className="leading-relaxed text-muted-foreground">
            The hurdle is share price. A rising market lifts share price and
            pays the manager whether or not the LPs beat holding. A falling
            market holds share price under its peak, so a manager who beat
            holding is paid nothing.
          </CardContent>
        </Card>
      </div>
      <Prose className="text-base text-foreground">
        Charter replaces both with one rule. The curator is paid a share of what
        the vault gained over holding, and keeps it only if the gain lasts.
      </Prose>
    </Section>
  )
}

export { Problem }
