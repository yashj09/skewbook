"use client"

import * as React from "react"
import { PauseIcon, PlayIcon, ShieldCheckIcon, TriangleAlertIcon } from "lucide-react"
import { toast } from "sonner"

import { LimitRanges } from "@/components/landing/vantage/LimitRanges"
import { limitRangesFor } from "@/components/landing/vantage/story"
import { Advanced, DetailRow } from "@/components/product/Advanced"
import { ConnectMenu } from "@/components/site/ConnectMenu"
import { shortAccount } from "@/components/site/WalletButton"
import { Button } from "@/components/ui/button"
import {
  Card,
  CardContent,
  CardDescription,
  CardFooter,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import { Field, FieldDescription, FieldGroup, FieldLabel } from "@/components/ui/field"
import { Skeleton } from "@/components/ui/skeleton"
import { Slider } from "@/components/ui/slider"
import { Spinner } from "@/components/ui/spinner"
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import { skewBookAbi } from "@/generated/abis"
import type { TierKey } from "@/generated/deployments"
import type { CurveParams } from "@/lib/as-math"
import {
  RULE_TESTS,
  TUNE_COPY,
  exitTestResult,
  readPoolRoles,
  ruleBreakingParams,
  sameParams,
  simulatePausedExit,
  simulateTune,
  tuneRanges,
  tuneTestResult,
  type RuleResult,
  type RuleTest,
  type TunableKey,
} from "@/lib/curator"
import { ACTION_TOAST_ID, useDesk, type PoolView } from "@/lib/desk-state"
import { TIER_COPY, TIER_ORDER, formatPct } from "@/lib/product-view"
import { triggerSimScenario, withdrawSimLiquidity } from "@/lib/sim-engine"
import { buildTuneIntentTypedData, getTierConfig } from "@/lib/skewbook-chain"
import { deadlineFrom, walletRole, type PoolRoles } from "@/lib/testnet"
import { useTestnetTx } from "@/lib/use-testnet-tx"
import { cn } from "@/lib/utils"

const TUNABLE: readonly TunableKey[] = ["gammaBps", "baseSpreadBps", "maxShiftBps", "maxSwapFractionBps"]
const INTENT_LIFETIME_SECONDS = 600

function isTier(value: string): value is TierKey {
  return (TIER_ORDER as readonly string[]).includes(value)
}

/** The selected pool's admin, curator and guardian, read once per pool in Testnet. */
function usePoolRoles(tierKey: TierKey, enabled: boolean): PoolRoles | null {
  const [roles, setRoles] = React.useState<{ key: TierKey; roles: PoolRoles } | null>(null)
  React.useEffect(() => {
    if (!enabled) return
    let cancelled = false
    readPoolRoles(tierKey)
      .then((next) => !cancelled && setRoles({ key: tierKey, roles: next }))
      .catch(() => {})
    return () => {
      cancelled = true
    }
  }, [tierKey, enabled])
  return enabled && roles?.key === tierKey ? roles.roles : null
}

/** The limits LPs approved, the curator's tune, the guardian's pause and the rule tests. */
export function CuratorDesk() {
  const { tierKey, setTierKey, pool, mode } = useDesk()
  const roles = usePoolRoles(tierKey, mode === "testnet")
  const poolId = React.useId()

  return (
    <div className="flex flex-col gap-12">
      <Field className="w-auto">
        <FieldLabel id={poolId}>Pool</FieldLabel>
        <ToggleGroup
          type="single"
          variant="outline"
          spacing={0}
          value={tierKey}
          onValueChange={(next) => isTier(next) && setTierKey(next)}
          aria-labelledby={poolId}
          className="self-start"
        >
          {TIER_ORDER.map((key) => (
            <ToggleGroupItem key={key} value={key} className="px-4">
              {TIER_COPY[key].name}
            </ToggleGroupItem>
          ))}
        </ToggleGroup>
      </Field>
      {pool ? (
        <PoolCurator key={`${mode}-${tierKey}`} pool={pool} roles={roles} />
      ) : (
        <div className="grid gap-6 lg:grid-cols-2" aria-busy>
          <Skeleton className="h-80 w-full" />
          <Skeleton className="h-80 w-full" />
        </div>
      )}
    </div>
  )
}

function PoolCurator({ pool, roles }: { pool: PoolView; roles: PoolRoles | null }) {
  const { mode, tierKey, wallet } = useDesk()
  const testnet = mode === "testnet"
  const { tier } = pool
  const m = tier.mandate
  const p = tier.curveParams
  const poolName = `${TIER_COPY[tierKey].name} pool`
  const role = walletRole(wallet.address, roles)

  return (
    <>
      <div className="grid items-start gap-6 lg:grid-cols-2 lg:gap-10">
        <section aria-labelledby="limits-title" className="vl">
          <div className="vl-limits vl-ticks">
            <div className="vl-limits__head">
              <h2 id="limits-title" className="vl-h2--quiet">
                Limits LPs approved
              </h2>
              <p className="vl-legend" aria-hidden>
                <span>
                  <span className="vl-legend__bar" />
                  Allowed
                </span>
                <span>
                  <span className="vl-legend__dot" />
                  {poolName} now
                </span>
              </p>
            </div>
            <LimitRanges ranges={limitRangesFor(tier)} poolName={`The ${poolName}`} />
            <p className="vl-foot">
              Written into the pool when it was created. Tightening is instant; loosening waits a day.
            </p>
          </div>
        </section>

        <div className="flex flex-col gap-6">
          <TuneCard pool={pool} roles={roles} />
          <GuardianCard pool={pool} roles={roles} />
        </div>
      </div>

      <section aria-labelledby="settings-title" className="grid gap-6 lg:grid-cols-2 lg:gap-10">
        <div className="flex flex-col gap-4">
          <h2 id="settings-title" className="text-xl">
            Current settings
          </h2>
          <dl className="flex flex-col gap-2 text-sm">
            {TUNABLE.map((key) => (
              <DetailRow key={key} label={TUNE_COPY[key].label}>
                {TUNE_COPY[key].format(p[key])}
              </DetailRow>
            ))}
            <DetailRow label="Oldest price the pool trusts">{m.oracleMaxAge} seconds</DetailRow>
            <DetailRow label="Trading">{tier.paused ? "Paused" : "Open"}</DetailRow>
            {testnet && (
              <>
                <DetailRow label="Curator">{roles ? shortAccount(roles.curator) : "…"}</DetailRow>
                <DetailRow label="Guardian">{roles ? shortAccount(roles.guardian) : "…"}</DetailRow>
                <DetailRow label="Your wallet">
                  {wallet.connected ? role.label : "Not connected"}
                </DetailRow>
              </>
            )}
          </dl>
          <Advanced
            rows={[
              ["Risk aversion γ", (p.gammaBps / 10_000).toFixed(2)],
              ["Base spread", `${p.baseSpreadBps} bps`],
              ["Volatility charge κ", `${p.kappaBps} bps`],
              ["Target skew q*", `${p.targetSkewBps} bps`],
              ["Max reservation shift", `${p.maxShiftBps} bps`],
              ["Max swap fraction", `${p.maxSwapFractionBps} bps`],
              ["Mandate γ range", `${m.gammaMinBps}–${m.gammaMaxBps} bps`],
              ["Mandate κ range", `${m.kappaMinBps}–${m.kappaMaxBps} bps`],
              ["Mandate q* range", `${m.targetSkewMinBps}–${m.targetSkewMaxBps} bps`],
              ["Volatility σ now", `${tier.sigmaBps} bps`],
            ]}
          />
        </div>
        <RuleTests pool={pool} roles={roles} />
      </section>
    </>
  )
}

/** Why the connected wallet cannot act, in one sentence, or null when it can. */
function roleBlock(
  testnet: boolean,
  wallet: { connected: boolean; rightChain: boolean },
  allowed: boolean,
  who: string,
  holder: string | undefined
): string | null {
  if (!testnet) return null
  if (!wallet.connected) return `Connect the ${who}'s wallet to do this on Unichain Sepolia.`
  if (!allowed) {
    return `Only this pool's ${who}${holder ? ` (${holder})` : ""} can do this. Your wallet is view only here.`
  }
  return null
}

function TuneCard({ pool, roles }: { pool: PoolView; roles: PoolRoles | null }) {
  const { mode, tierKey, demo, wallet } = useDesk()
  const tx = useTestnetTx()
  const testnet = mode === "testnet"
  const current = pool.tier.curveParams
  const [draft, setDraft] = React.useState<CurveParams>(current)
  const ranges = tuneRanges(pool.tier.mandate)
  const changed = !sameParams(draft, current)
  const poolName = `${TIER_COPY[tierKey].name} pool`
  const role = walletRole(wallet.address, roles)
  const blocked = roleBlock(testnet, wallet, role.canTune, "curator", roles ? shortAccount(roles.curator) : undefined)
  const id = React.useId()

  const applyDemo = (viaIntent: boolean) => {
    const outcome = demo.tune(draft, viaIntent)
    if (!outcome.ok) {
      toast.error("The pool refused that tune.", { id: ACTION_TOAST_ID, description: outcome.message })
      return
    }
    toast.success(
      viaIntent
        ? `${poolName} tuned by a signed intent. In Demo no wallet signature is needed.`
        : `${poolName} tuned directly.`,
      { id: ACTION_TOAST_ID }
    )
  }

  const { hook } = getTierConfig(tierKey)
  const signIntent = () =>
    tx.send({ pending: "Sign the tune intent in your wallet", done: `${poolName} tuned by signed intent` }, async () => {
      const nonce = BigInt(Date.now())
      const deadline = deadlineFrom(Date.now(), INTENT_LIFETIME_SECONDS)
      const signature = await tx.signTypedData(buildTuneIntentTypedData(hook, draft, nonce, deadline))
      return tx.writeContract({
        address: hook,
        abi: skewBookAbi,
        functionName: "tuneWithIntent",
        args: [{ params: draft, nonce, deadline }, signature],
      })
    })

  const tuneDirectly = () =>
    tx.send({ pending: "Confirm the tune in your wallet", done: `${poolName} tuned` }, () =>
      tx.writeContract({ address: hook, abi: skewBookAbi, functionName: "tune", args: [draft] })
    )

  const disabled = !changed || tx.busy || (testnet && !role.canTune)

  return (
    <Card>
      <CardHeader>
        <CardTitle>Tune the {poolName}</CardTitle>
        <CardDescription>
          The curator moves these inside the limits. A signed intent lets anyone relay the
          curator&rsquo;s change.
        </CardDescription>
      </CardHeader>
      <CardContent>
        <FieldGroup>
          {TUNABLE.map((key) => {
            const range = ranges[key]
            const value = Math.max(range.min, Math.min(range.max, draft[key]))
            return (
              <Field key={key} data-disabled={testnet && !role.canTune ? true : undefined}>
                <div className="flex items-baseline justify-between gap-4">
                  <FieldLabel htmlFor={`${id}-${key}`}>{TUNE_COPY[key].label}</FieldLabel>
                  <span className={cn("text-sm tabular-nums", draft[key] !== current[key] && "text-primary")}>
                    {TUNE_COPY[key].format(value)}
                  </span>
                </div>
                <Slider
                  id={`${id}-${key}`}
                  min={range.min}
                  max={range.max}
                  step={range.step}
                  value={[value]}
                  disabled={testnet && !role.canTune}
                  onValueChange={([next]) => setDraft((d) => ({ ...d, [key]: next }))}
                  aria-label={TUNE_COPY[key].label}
                  aria-valuetext={TUNE_COPY[key].format(value)}
                />
                <FieldDescription>{TUNE_COPY[key].hint}</FieldDescription>
              </Field>
            )
          })}
        </FieldGroup>
      </CardContent>
      <CardFooter className="flex-col items-stretch gap-3">
        {testnet && !wallet.connected ? (
          <ConnectMenu align="center">
            <Button size="lg" className="w-full">
              Connect the curator&rsquo;s wallet
            </Button>
          </ConnectMenu>
        ) : (
          <div className="flex flex-wrap gap-2">
            <Button
              size="lg"
              className="flex-1"
              disabled={disabled}
              onClick={() => (testnet ? void signIntent() : applyDemo(true))}
            >
              {tx.busy && <Spinner data-icon="inline-start" />}
              Sign intent
            </Button>
            <Button
              size="lg"
              variant="outline"
              disabled={disabled}
              onClick={() => (testnet ? void tuneDirectly() : applyDemo(false))}
            >
              Apply directly
            </Button>
          </div>
        )}
        <p className="text-xs text-pretty text-muted-foreground" aria-live="polite">
          {blocked ??
            (changed
              ? "Every change is checked against the limits before it takes effect."
              : "Move a slider to draft a change.")}
        </p>
      </CardFooter>
    </Card>
  )
}

function GuardianCard({ pool, roles }: { pool: PoolView; roles: PoolRoles | null }) {
  const { mode, tierKey, demo, wallet } = useDesk()
  const tx = useTestnetTx()
  const testnet = mode === "testnet"
  const paused = pool.tier.paused
  const poolName = `${TIER_COPY[tierKey].name} pool`
  const role = walletRole(wallet.address, roles)
  const blocked = roleBlock(testnet, wallet, role.canPause, "guardian", roles ? shortAccount(roles.guardian) : undefined)

  const toggle = () => {
    if (!testnet) {
      demo.togglePause()
      toast.success(
        paused ? `${poolName} is trading again.` : `${poolName} paused. Withdrawals stay open.`,
        { id: ACTION_TOAST_ID }
      )
      return
    }
    void tx.send(
      {
        pending: `Confirm the ${paused ? "unpause" : "pause"} in your wallet`,
        done: paused ? `${poolName} is trading again` : `${poolName} paused. Withdrawals stay open`,
      },
      () =>
        tx.writeContract({
          address: getTierConfig(tierKey).hook,
          abi: skewBookAbi,
          functionName: "pause",
          args: [!paused],
        })
    )
  }

  return (
    <Card size="sm">
      <CardHeader>
        <CardTitle>Guardian pause</CardTitle>
        <CardDescription>
          {paused
            ? "Trading and new deposits are paused. Withdrawals stay open."
            : "Stops trading and new deposits. It never blocks a withdrawal."}
        </CardDescription>
      </CardHeader>
      <CardFooter className="flex-col items-stretch gap-3">
        <Button
          variant={paused ? "outline" : "destructive"}
          disabled={tx.busy || (testnet && !role.canPause)}
          onClick={toggle}
        >
          {tx.busy ? (
            <Spinner data-icon="inline-start" />
          ) : paused ? (
            <PlayIcon data-icon="inline-start" />
          ) : (
            <PauseIcon data-icon="inline-start" />
          )}
          {paused ? "Unpause trading" : "Pause trading"}
        </Button>
        {blocked && <p className="text-xs text-pretty text-muted-foreground">{blocked}</p>}
      </CardFooter>
    </Card>
  )
}

function RuleTests({ pool, roles }: { pool: PoolView; roles: PoolRoles | null }) {
  const { mode, tierKey, sim, demo, wallet } = useDesk()
  const testnet = mode === "testnet"
  const [results, setResults] = React.useState<Partial<Record<RuleTest, RuleResult>>>({})
  const [running, setRunning] = React.useState<RuleTest | null>(null)
  const m = pool.tier.mandate

  const runDemo = (test: RuleTest): RuleResult | null => {
    if (test !== "exit") {
      return tuneTestResult(test, m, demo.checkTune(ruleBreakingParams(test, pool.tier.curveParams, m)))
    }
    if (sim.tiers[tierKey].userShares === 0n) {
      toast.info("Deposit into this pool first. There is no position here to withdraw.", { id: ACTION_TOAST_ID })
      return null
    }
    // On a copy of the Demo state, so the real Demo pool is left as it was.
    const paused = sim.tiers[tierKey].paused ? sim : triggerSimScenario(sim, tierKey, "toggle-pause")
    const out = withdrawSimLiquidity(paused, tierKey, 10)
    return exitTestResult(
      out.error
        ? null
        : {
            eth: Number(out.state.userWeth - paused.userWeth) / 1e18,
            usdc: Number(out.state.userUsdc - paused.userUsdc) / 1e6,
          },
      out.error ?? null,
      "With the pool paused,"
    )
  }

  const runOnChain = async (test: RuleTest): Promise<RuleResult> => {
    if (test !== "exit") {
      const curator = roles?.curator ?? (await readPoolRoles(tierKey)).curator
      const error = await simulateTune(tierKey, curator, ruleBreakingParams(test, pool.tier.curveParams, m))
      return tuneTestResult(test, m, error)
    }
    const res = await simulatePausedExit(tierKey, wallet.address)
    const by = res.who === wallet.address ? "your wallet" : `the seed LP (${shortAccount(res.who)})`
    return exitTestResult(res.withdrawn, res.error, "Simulated on Unichain Sepolia with the pool paused,", by)
  }

  const run = async (test: RuleTest) => {
    setRunning(test)
    try {
      const result = testnet ? await runOnChain(test) : runDemo(test)
      if (result) setResults((r) => ({ ...r, [test]: result }))
    } catch (err) {
      toast.error("The test could not reach Unichain Sepolia.", {
        id: ACTION_TOAST_ID,
        description: err instanceof Error ? err.message.split("\n")[0] : String(err),
      })
    } finally {
      setRunning(null)
    }
  }

  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-col gap-2">
        <h2 className="text-xl">Try to break the rules</h2>
        <p className="text-sm text-pretty text-muted-foreground">
          {testnet
            ? "Each test is simulated against the live pool on Unichain Sepolia. Nothing is sent."
            : "Each test runs against the Demo pool's copy of the contract's checks."}
        </p>
      </div>
      <ul className="flex flex-col divide-y divide-border border-y">
        {(Object.keys(RULE_TESTS) as RuleTest[]).map((test) => {
          const result = results[test]
          return (
            <li key={test} className="flex flex-col gap-3 py-4">
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div className="flex min-w-0 flex-1 flex-col gap-1">
                  <span className="text-base">{RULE_TESTS[test].title}</span>
                  <span className="text-sm text-pretty text-muted-foreground">
                    {RULE_TESTS[test].attempt(m)}
                  </span>
                </div>
                <Button
                  variant="outline"
                  size="sm"
                  disabled={running !== null}
                  onClick={() => void run(test)}
                >
                  {running === test && <Spinner data-icon="inline-start" />}
                  Try it
                </Button>
              </div>
              {result && (
                <p className="flex items-start gap-2 text-sm" aria-live="polite">
                  {result.outcome === "held" ? (
                    <ShieldCheckIcon aria-hidden className="mt-0.5 size-4 shrink-0 text-positive" />
                  ) : (
                    <TriangleAlertIcon aria-hidden className="mt-0.5 size-4 shrink-0 text-caution" />
                  )}
                  <span className="flex flex-col gap-0.5">
                    <span className="text-pretty">{result.text}</span>
                    {result.detail && (
                      <span className="text-xs break-all text-muted-foreground">
                        The contract answered {result.detail}
                      </span>
                    )}
                  </span>
                </p>
              )}
            </li>
          )
        })}
      </ul>
      <p className="text-xs text-muted-foreground">
        {formatPct(m.maxShiftCapBps / 100)} cap, lean limit {(m.gammaMaxBps / 10_000).toFixed(2)}.
        On testnet one deployer holds every role.
      </p>
    </div>
  )
}
