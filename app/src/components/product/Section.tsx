import { cn } from "@/lib/utils"

/** A page section with one heading level and an optional lead sentence. */
export function Section({
  id,
  eyebrow,
  title,
  lead,
  children,
  className,
}: {
  id?: string
  eyebrow?: string
  title: string
  lead?: string
  children: React.ReactNode
  className?: string
}) {
  return (
    <section id={id} className={cn("flex scroll-mt-28 flex-col gap-6", className)}>
      <div className="flex max-w-2xl flex-col gap-2">
        {eyebrow && <p className="text-sm font-medium text-primary">{eyebrow}</p>}
        <h2 className="text-2xl font-semibold tracking-tight text-balance">{title}</h2>
        {lead && <p className="text-base text-pretty text-muted-foreground">{lead}</p>}
      </div>
      {children}
    </section>
  )
}
