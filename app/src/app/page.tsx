import {
  ChevronDownIcon,
  LockKeyholeIcon,
  LogOutIcon,
  ScaleIcon,
} from "lucide-react"

import { Addresses } from "@/components/landing/addresses"
import { Evidence } from "@/components/landing/evidence"
import { Gallery } from "@/components/landing/gallery"
import { Hero } from "@/components/landing/hero"
import { HowItWorks } from "@/components/landing/how-it-works"
import { Problem } from "@/components/landing/problem"
import { ThreatModel } from "@/components/landing/threat-model"

const terms = [
  {
    icon: LockKeyholeIcon,
    title: "Rules before you deposit",
    description:
      "The vault enforces limits on when and how the manager can move your tokens.",
  },
  {
    icon: ScaleIcon,
    title: "Fees tied to performance",
    description:
      "The vault can take back pending fees if the manager’s gains fade during the waiting period.",
  },
  {
    icon: LogOutIcon,
    title: "Withdraw whenever you want",
    description:
      "Take your share of the tokens without an exit fee, even while the manager is paused.",
  },
]

const technicalDetails = [
  { label: "How vault fees compare", Content: Problem },
  { label: "Vault rules and fee calculation", Content: HowItWorks },
  { label: "Testnet transaction records", Content: Gallery },
  { label: "Risks and assumptions", Content: ThreatModel },
  { label: "Deployed contracts", Content: Addresses },
]

export default function Page() {
  return (
    <main className="mx-auto max-w-6xl px-4 sm:px-6">
      <Hero />
      <section
        id="how-it-works"
        aria-labelledby="terms-title"
        className="scroll-mt-24 border-y py-8 sm:py-10"
      >
        <h2
          id="terms-title"
          className="mb-6 text-2xl font-semibold tracking-tight"
        >
          What you get as a depositor
        </h2>
        <ul className="grid gap-6 md:grid-cols-3 md:gap-8">
          {terms.map(({ icon: Icon, title, description }) => (
            <li
              key={title}
              className="grid grid-cols-[auto_1fr] items-start gap-3"
            >
              <span className="rounded-xl bg-accent p-2.5 text-accent-foreground">
                <Icon className="size-5" aria-hidden="true" />
              </span>
              <div>
                <h3 className="font-semibold">{title}</h3>
                <p className="mt-1 max-w-[36ch] text-sm leading-relaxed text-muted-foreground">
                  {description}
                </p>
              </div>
            </li>
          ))}
        </ul>
      </section>
      <Evidence />
      <section
        id="technical-details"
        aria-labelledby="details-title"
        className="scroll-mt-24 border-t py-10 sm:py-14"
      >
        <h2
          id="details-title"
          className="mb-5 text-2xl font-semibold tracking-tight"
        >
          Technical details
        </h2>
        <div className="divide-y rounded-2xl border bg-card px-4 sm:px-6">
          {technicalDetails.map(({ label, Content }) => (
            <details key={label} className="group">
              <summary className="flex cursor-pointer list-none items-center justify-between gap-4 rounded-md py-4 font-medium marker:content-none focus-visible:outline-2 focus-visible:outline-ring [&::-webkit-details-marker]:hidden">
                {label}
                <ChevronDownIcon
                  className="size-5 shrink-0 group-open:rotate-180"
                  aria-hidden="true"
                />
              </summary>
              <Content />
            </details>
          ))}
        </div>
      </section>
    </main>
  )
}
