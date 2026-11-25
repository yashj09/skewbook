import { CheckIcon, XIcon } from "lucide-react"

import { Code, Prose, Section, TextLink } from "@/components/landing/primitives"
import { Badge } from "@/components/ui/badge"
import {
  Table,
  TableBody,
  TableCaption,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"
import { liveDeployment } from "@/generated/deployments"
import { galleryGas, galleryRows } from "@/generated/gallery"
import { addressUrl, txUrl } from "@/lib/chain"

function shortHash(hash: string): string {
  return `${hash.slice(0, 10)}…`
}

function Gallery() {
  return (
    <Section
      id="gallery"
      eyebrow="Attack gallery"
      title={`${galleryRows.length} recorded transactions on ${liveDeployment.network}`}
      lead="Every row is a real transaction. Attacks were sent with an explicit gas limit, so they were mined and failed on chain with the expected error. Every legitimate step succeeded, including LP withdrawals while the curator was paused and while a looser mandate was pending."
    >
      <Prose>
        The gallery ran against the Charter at{" "}
        <TextLink
          href={addressUrl(liveDeployment.charter)}
          className="font-mono text-[0.85em] break-all"
        >
          {liveDeployment.charter}
        </TextLink>
        . The demo uses two worthless demo tokens and a{" "}
        <strong className="font-medium text-foreground">
          demo-only MockOracle
        </strong>{" "}
        whose price the deployer sets, because test tokens cannot follow a real
        feed. The deployer is owner, guardian and LP; the curator is a small
        contract (<Code>DemoDesk</Code>) only the deployer can call.
      </Prose>

      <Table>
        <TableCaption>
          The recorded gallery, {galleryGas.transactions} transactions using{" "}
          {galleryGas.gasUsed.toLocaleString("en-US")} gas in total. Each revert
          was decoded by replaying the call.
        </TableCaption>
        <TableHeader>
          <TableRow>
            <TableHead scope="col">Step</TableHead>
            <TableHead scope="col">Action</TableHead>
            <TableHead scope="col">Status</TableHead>
            <TableHead scope="col">Decoded revert</TableHead>
            <TableHead scope="col">As expected</TableHead>
            <TableHead scope="col">Transaction</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {galleryRows.map((row) => (
            <TableRow key={row.txHash} data-gallery-row={row.step}>
              <TableHead scope="row" className="font-mono text-xs">
                {row.step}
              </TableHead>
              <TableCell className="min-w-64 whitespace-normal">
                {row.action}
              </TableCell>
              <TableCell>
                <Badge
                  variant={
                    row.status === "reverted" ? "destructive" : "secondary"
                  }
                >
                  {row.status === "reverted" ? "Reverted" : "Success"}
                </Badge>
              </TableCell>
              <TableCell className="min-w-56 whitespace-normal">
                {row.revert ? (
                  <code className="font-mono text-xs break-words">
                    {row.revert}
                  </code>
                ) : (
                  <span className="text-muted-foreground">
                    <span aria-hidden="true">–</span>
                    <span className="sr-only">None</span>
                  </span>
                )}
              </TableCell>
              <TableCell>
                <span className="inline-flex items-center gap-1.5 text-muted-foreground [&>svg]:size-3.5">
                  {row.asExpected ? <CheckIcon /> : <XIcon />}
                  {row.asExpected ? "Yes" : "No"}
                </span>
              </TableCell>
              <TableCell>
                <TextLink
                  href={txUrl(row.txHash)}
                  className="font-mono text-xs"
                  aria-label={`Step ${row.step} on Uniscan, transaction ${row.txHash}`}
                >
                  {shortHash(row.txHash)}
                </TextLink>
              </TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
    </Section>
  )
}

export { Gallery }
