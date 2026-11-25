import { Section, TextLink } from "@/components/landing/primitives"
import { Badge } from "@/components/ui/badge"
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import { liveDeployment, sandboxDeployment } from "@/generated/deployments"
import { addressUrl } from "@/lib/chain"

type Entry = { name: string; note: string; address: string; demo?: boolean }

const VAULT: Entry[] = [
  {
    name: "Charter",
    note: "Hook, vault and ERC-6909 share token",
    address: liveDeployment.charter,
  },
  {
    name: "MandateLib",
    note: "Linked library: the mandate gates and settlement",
    address: liveDeployment.mandateLib,
  },
  {
    name: "PositionLib",
    note: "Linked library: the unlock callback",
    address: liveDeployment.positionLib,
  },
  {
    name: "PoolManager",
    note: "Uniswap v4 on Unichain Sepolia",
    address: liveDeployment.poolManager,
  },
  {
    name: "Curator (DemoDesk)",
    note: "A contract only the deployer can call",
    address: liveDeployment.curator,
    demo: true,
  },
  {
    name: "Oracle (MockOracle)",
    note: "Price set by the deployer",
    address: liveDeployment.oracle,
    demo: true,
  },
  {
    name: "Token 0",
    note: "Worthless, mintable by anyone",
    address: liveDeployment.token0,
    demo: true,
  },
  {
    name: "Token 1",
    note: "Worthless, mintable by anyone",
    address: liveDeployment.token1,
    demo: true,
  },
]

const SANDBOX: Entry[] = [
  {
    name: "SandboxFactory",
    note: "Creates a Charter vault you own in two transactions",
    address: sandboxDeployment.sandboxFactory,
  },
  {
    name: "OpenProbe",
    note: "Permissionless faucet, price push and fee churn for demo vaults",
    address: sandboxDeployment.openProbe,
  },
  {
    name: "Example sandbox Charter",
    note: `Sandbox ${sandboxDeployment.exampleSandboxId}`,
    address: sandboxDeployment.exampleCharter,
    demo: true,
  },
]

function AddressList({ entries }: { entries: Entry[] }) {
  return (
    <dl className="flex flex-col divide-y">
      {entries.map((entry) => (
        <div
          key={entry.name}
          className="flex flex-col gap-1 py-3 first:pt-0 last:pb-0"
        >
          <dt className="flex flex-wrap items-center gap-2 font-medium">
            {entry.name}
            {entry.demo ? <Badge variant="outline">Demo only</Badge> : null}
            <span className="font-normal text-muted-foreground">
              {entry.note}
            </span>
          </dt>
          <dd>
            <TextLink
              href={addressUrl(entry.address)}
              className="font-mono text-xs break-all"
            >
              {entry.address}
            </TextLink>
          </dd>
        </div>
      ))}
    </dl>
  )
}

function Addresses() {
  return (
    <Section
      id="addresses"
      eyebrow="Live addresses"
      title={`Deployed on ${liveDeployment.network}, chain ${liveDeployment.chainId}`}
      lead="Every address links to Uniscan. Charter's bytecode fixes only the addresses of its two linked libraries."
    >
      <div className="grid gap-4 lg:grid-cols-2">
        <Card>
          <CardHeader>
            <CardTitle>
              <h3>The live vault</h3>
            </CardTitle>
            <CardDescription>
              Deployed at block{" "}
              {liveDeployment.deployBlock.toLocaleString("en-US")}. The attack
              gallery ran against it.
            </CardDescription>
          </CardHeader>
          <CardContent>
            <AddressList entries={VAULT} />
          </CardContent>
        </Card>
        <Card>
          <CardHeader>
            <CardTitle>
              <h3>The sandbox</h3>
            </CardTitle>
            <CardDescription>
              Deployed at block{" "}
              {sandboxDeployment.deployBlock.toLocaleString("en-US")}. It
              deploys the same Charter creation code for each new vault.
            </CardDescription>
          </CardHeader>
          <CardContent>
            <AddressList entries={SANDBOX} />
          </CardContent>
        </Card>
      </div>
    </Section>
  )
}

export { Addresses }
