/**
 * Writes a deterministic downsample of the replayed mainnet swaps for the Vantage landing page:
 * every STRIDE-th swap of each replayed week, as the swap's time, the pool price after it and
 * its size. Run `pnpm gen:points`. Nothing here is modelled; each point is one row of the CSV
 * the backtest replays.
 */
import { createReadStream, writeFileSync } from "node:fs"
import { createInterface } from "node:readline"
import { dirname, resolve } from "node:path"
import { fileURLToPath } from "node:url"

const STRIDE = 80
const root = resolve(dirname(fileURLToPath(import.meta.url)), "..", "..")

const WEEKS = [
  { key: "falling", csv: "replay/data/3258f413-63592198-64196998.csv" },
  { key: "rising", csv: "replay/data/3258f413-64494400-65099200.csv" },
] as const

async function readWeek(csv: string) {
  const lines = createInterface({ input: createReadStream(resolve(root, csv)) })
  let header: string[] | null = null
  let row = 0
  let firstTs = 0
  let lastTs = 0
  // Each point: seconds since the first swap, USD per ETH after the swap (to the cent),
  // and the swap's size in whole USD, negative when the trader sold ETH to the pool.
  const points: [number, number, number][] = []
  for await (const line of lines) {
    if (header === null) {
      header = line.split(",")
      continue
    }
    const cols = line.split(",")
    const columns = header
    const get = (name: string) => cols[columns.indexOf(name)]
    const ts = Number(get("block_timestamp"))
    if (row === 0) firstTs = ts
    lastTs = ts
    if (row % STRIDE === 0) {
      const sqrt = Number(get("sqrt_price_x96")) / 2 ** 96
      const usdPerEth = sqrt * sqrt * 1e12
      const ethOut = BigInt(get("amount0"))
      const usd = Math.abs(Number(get("amount1"))) / 1e6
      points.push([ts - firstTs, Math.round(usdPerEth * 100), Math.round(ethOut < 0n ? usd : -usd)])
    }
    row += 1
  }
  return { rows: row, firstTs, lastTs, points }
}

const weeks = []
for (const week of WEEKS) weeks.push({ key: week.key, ...(await readWeek(week.csv)) })

const out = resolve(root, "app/src/components/landing/vantage/replay-points.json")
writeFileSync(out, JSON.stringify({ stride: STRIDE, weeks }) + "\n")
console.log(`wrote ${out}: ${weeks.map((w) => `${w.key} ${w.points.length}/${w.rows}`).join(", ")}`)
