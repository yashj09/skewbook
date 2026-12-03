"use client"

import * as React from "react"
import { PauseIcon, PlayIcon, ShieldCheckIcon, TriangleAlertIcon } from "lucide-react"
import { toast } from "sonner"

import { Advanced } from "@/components/product/Advanced"
import { ConnectMenu } from "@/components/site/ConnectMenu"
import { shortAccount } from "@/components/site/WalletButton"
import { Button } from "@/components/ui/button"
import {
  Card,
  CardContent,
  CardHeader,
} from "@/components/ui/card"
import { Field, FieldDescription, FieldGroup, FieldLabel } from "@/components/ui/field"
import { Skeleton } from "@/components/ui/skeleton"
import { Slider } from "@/components/ui/slider"
import { Spinner } from "@/components/ui/spinner"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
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
import { TIER_COPY, TIER_ORDER } from "@/lib/product-view"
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

/** The curator's tune, the guardian's pause and the rule tests, one at a time. */
export function CuratorDesk({ className }: { className?: string }) {
  const { tierKey, setTierKey, pool, mode } = useDesk()
  const roles = usePoolRoles(tierKey, mode === "testnet")

  return (
    <Card className={className}>
      <Tabs defaultValue="tune" className="gap-4">
        <CardHeader className="flex flex-wrap items-center justify-between gap-3">
          <TabsList>
            <TabsTrigger value="tune" className="px-3">
              Tune
            </TabsTrigger>
            <TabsTrigger value="pause" className="px-3">
              Pause
            </TabsTrigger>
            <TabsTrigger value="rules" className="px-3">
              Break the rules
            </TabsTrigger>
          </TabsList>
          <ToggleGroup
            type="single"
            variant="outline"
            size="sm"
            spacing={0}
            value={tierKey}
            onValueChange={(next) => isTier(next) && setTierKey(next)}
            aria-label="Pool"
          >
            {TIER_ORDER.map((key) => (
              <ToggleGroupItem key={key} value={key}>
                {TIER_COPY[key].name}
              </ToggleGroupItem>
            ))}
          </ToggleGroup>
        </CardHeader>
        <CardContent>
          {pool ? (
            <PoolCurator key={`${mode}-${tierKey}`} pool={pool} roles={roles} />
          ) : (
            <Skeleton className="h-80 w-full rounded-xl" aria-busy />
          )}
        </CardContent>
      </Tabs>
    </Card>
  )
}

function PoolCurator({ pool, roles }: { pool: PoolView; roles: PoolRoles | null }) {
  const { mode, wallet } = useDesk()
  const testnet = mode === "testnet"
  const { tier } = pool
  const m = tier.mandate
  const p = tier.curveParams
  const role = walletRole(wallet.address, roles)

  return (
    <>
      <TabsContent value="tune" className="flex flex-col gap-4">
        <TuneCard pool={pool} roles={roles} />
        <Advanced
          rows={[
            ...(testnet
              ? ([
                  ["Curator", roles ? shortAccount(roles.curator) : "…"],
                  ["Guardian", roles ? shortAccount(roles.guardian) : "…"],
                  ["Your wallet", wallet.connected ? role.label : "Not connected"],
                ] as Array<[string, string]>)
              : []),
            ["Oldest price trusted", `${m.oracleMaxAge} s`],
            ["Risk aversion γ", (p.gammaBps / 10_000).toFixed(2)],
            ["Volatility charge κ", `${p.kappaBps} bps`],
            ["Target skew q*", `${p.targetSkewBps} bps`],
            ["Mandate κ range", `${m.kappaMinBps}–${m.kappaMaxBps} bps`],
            ["Mandate q* range", `${m.targetSkewMinBps}–${m.targetSkewMaxBps} bps`],
            ["Volatility σ now", `${tier.sigmaBps} bps`],
          ]}
        />
      </TabsContent>
      <TabsContent value="pause">
        <GuardianCard pool={pool} roles={roles} />
      </TabsContent>
      <TabsContent value="rules">
        <RuleTests pool={pool} roles={roles} />
      </TabsContent>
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
    <div className="flex flex-col gap-6">
      <p className="text-sm text-pretty text-muted-foreground">
        Each slider stops at the limits LPs approved. Tightening a limit is instant; loosening one waits a day.
      </p>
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
                <FieldDescription className="flex justify-between gap-4 tabular-nums">
                  <span>{TUNE_COPY[key].hint}</span>
                  <span className="shrink-0">
                    {TUNE_COPY[key].format(range.min)}–{TUNE_COPY[key].format(range.max)}
                  </span>
                </FieldDescription>
              </Field>
            )
          })}
        </FieldGroup>
      <div className="flex flex-col items-stretch gap-3">
        {testnet && !wallet.connected ? (
          <ConnectMenu align="center">
            <Button size="xl" className="w-full">
              Connect the curator&rsquo;s wallet
            </Button>
          </ConnectMenu>
        ) : (
          <div className="flex flex-wrap gap-2">
            <Button
              size="xl"
              className="flex-1"
              disabled={disabled}
              onClick={() => (testnet ? void signIntent() : applyDemo(true))}
            >
              {tx.busy && <Spinner data-icon="inline-start" />}
              Sign intent
            </Button>
            <Button
              size="xl"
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
              ? "Every change is checked against the limits before it takes effect"
              : "Move a slider to draft a change")}
        </p>
      </div>
    </div>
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
    <div className="flex flex-col gap-4">
      <div className="flex flex-col gap-1 rounded-xl bg-muted p-4">
        <span className="text-sm text-muted-foreground">Trading</span>
        <span className="text-2xl font-medium tracking-tight">{paused ? "Paused" : "Open"}</span>
        <span className="text-sm text-pretty text-muted-foreground">
          {paused
            ? "Trading and new deposits are paused. Withdrawals stay open."
            : "A pause stops trading and new deposits. It never blocks a withdrawal."}
        </span>
      </div>
        <Button
          size="xl"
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
    </div>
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
        <p className="text-sm text-pretty text-muted-foreground">
          {testnet
            ? "Each test is simulated against the live pool on Unichain Sepolia. Nothing is sent."
            : "Each test runs against the Demo pool's copy of the contract's checks."}
        </p>
      </div>
      <ul className="flex flex-col divide-y divide-border">
        {(Object.keys(RULE_TESTS) as RuleTest[]).map((test) => {
          const result = results[test]
          return (
            <li key={test} className="flex flex-col gap-3 py-4">
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div className="flex min-w-0 flex-1 flex-col gap-1">
                  <span className="font-medium">{RULE_TESTS[test].title}</span>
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
      {testnet && <p className="text-xs text-muted-foreground">On testnet one deployer holds every role.</p>}
    </div>
  )
}
