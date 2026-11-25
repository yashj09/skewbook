import { Addresses } from "@/components/landing/addresses"
import { Evidence } from "@/components/landing/evidence"
import { Gallery } from "@/components/landing/gallery"
import { Hero } from "@/components/landing/hero"
import { HowItWorks } from "@/components/landing/how-it-works"
import { Problem } from "@/components/landing/problem"
import { ThreatModel } from "@/components/landing/threat-model"
import { Separator } from "@/components/ui/separator"

export default function Page() {
  return (
    <main className="mx-auto max-w-6xl px-4 sm:px-6">
      <Hero />
      <Separator />
      <Problem />
      <Separator />
      <HowItWorks />
      <Separator />
      <Evidence />
      <Separator />
      <Gallery />
      <Separator />
      <Addresses />
      <Separator />
      <ThreatModel />
    </main>
  )
}
