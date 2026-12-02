"use client"

import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card"
import { HOW_LINES } from "@/components/landing/facts"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { describeVsFair, formatUsd, type LeanView } from "@/lib/product-view"

interface Trade {
  payUsd: number
  receiveEth: number
  beatsNormalPoolUsd: number
  shareBeforePct: number
  shareAfterPct: number
}

const STEPS = [
  {
    value: "tilts",
    title: "The vault tilts",
    line: HOW_LINES.tilts,
  },
  {
    value: "leans",
    title: "The price leans",
    line: HOW_LINES.leans,
  },
  {
    value: "returns",
    title: "Traders bring it back",
    line: HOW_LINES.returns,
  },
] as const

/** Three jobs in a ruled list, the chosen one opened to a line, with one glass pane that changes with it. */
export function HowTour({ vault, trade }: { vault: LeanView; trade: Trade }) {
  return (
    <Tabs defaultValue="tilts" orientation="vertical" className="dl-tour">
      <TabsList variant="line" aria-label="How one trade rebalances the vault">
        {STEPS.map((step) => (
          <TabsTrigger key={step.value} value={step.value}>
            {step.title}
            <span className="dl-tour__line">{step.line}</span>
          </TabsTrigger>
        ))}
      </TabsList>

      <div>
        <TabsContent value="tilts">
          <Card>
            <CardHeader>
              <CardTitle>The vault after a sell-off</CardTitle>
            </CardHeader>
            <CardContent className="flex flex-col gap-4">
              <div
                role="img"
                aria-label={`${Math.round(vault.ethSharePct)}% ETH, ${Math.round(vault.usdcSharePct)}% USDC`}
                className="dl-meter"
              >
                <i style={{ width: `${vault.ethSharePct}%` }} />
              </div>
              <dl className="dl-rows">
                <div>
                  <dt>ETH in the vault</dt>
                  <dd className="num">
                    {vault.ethAmount.toFixed(2)}
                    <small>{Math.round(vault.ethSharePct)}% of its value</small>
                  </dd>
                </div>
                <div>
                  <dt>USDC in the vault</dt>
                  <dd className="num">
                    {formatUsd(vault.usdcAmount, 0)}
                    <small>{Math.round(vault.usdcSharePct)}% of its value</small>
                  </dd>
                </div>
                <div>
                  <dt>Fair price of ETH</dt>
                  <dd className="num">
                    {formatUsd(vault.fairUsd)}
                    <small>from the oracle</small>
                  </dd>
                </div>
              </dl>
            </CardContent>
          </Card>
        </TabsContent>

        <TabsContent value="leans">
          <Card>
            <CardHeader>
              <CardTitle>The two prices, now</CardTitle>
            </CardHeader>
            <CardContent className="flex flex-col gap-4">
              <dl className="dl-rows">
                <div>
                  <dt>You buy ETH at</dt>
                  <dd className="num">
                    {formatUsd(vault.buyUsd)}
                    <small className="dl-note-up">{describeVsFair(vault.buyOffsetBps)}</small>
                  </dd>
                </div>
                <div>
                  <dt>You sell ETH at</dt>
                  <dd className="num">
                    {formatUsd(vault.sellUsd)}
                    <small className="dl-note-owed">{describeVsFair(vault.sellOffsetBps)}</small>
                  </dd>
                </div>
                <div>
                  <dt>When the vault is balanced</dt>
                  <dd className="num">
                    {(vault.restingSpreadBps / 100).toFixed(2)}% from fair
                    <small>on both sides</small>
                  </dd>
                </div>
              </dl>
            </CardContent>
          </Card>
        </TabsContent>

        <TabsContent value="returns">
          <Card>
            <CardHeader>
              <CardTitle>One trade against the tilted vault</CardTitle>
            </CardHeader>
            <CardContent className="flex flex-col gap-4">
              <dl className="dl-rows">
                <div>
                  <dt>A trader pays</dt>
                  <dd className="num">{formatUsd(trade.payUsd, 0)} in USDC</dd>
                </div>
                <div>
                  <dt>And receives</dt>
                  <dd className="num">{trade.receiveEth.toFixed(4)} ETH</dd>
                </div>
                <div>
                  <dt>Against a normal pool</dt>
                  <dd className="num">
                    <span className="dl-note-up">{formatUsd(trade.beatsNormalPoolUsd)} more</span>
                  </dd>
                </div>
                <div>
                  <dt>The vault&rsquo;s ETH share</dt>
                  <dd className="num">
                    {trade.shareBeforePct.toFixed(1)}% to {trade.shareAfterPct.toFixed(1)}%
                  </dd>
                </div>
              </dl>
            </CardContent>
          </Card>
        </TabsContent>
      </div>
    </Tabs>
  )
}
