import * as React from "react"

import { cn } from "@/lib/utils"

function Section({
  id,
  eyebrow,
  title,
  lead,
  children,
}: {
  id: string
  eyebrow: string
  title: string
  lead?: React.ReactNode
  children: React.ReactNode
}) {
  return (
    <section
      id={id}
      aria-labelledby={`${id}-title`}
      className="flex scroll-mt-20 flex-col gap-8 py-14 md:py-20"
    >
      <header className="flex max-w-3xl flex-col gap-3">
        <p className="font-mono text-xs tracking-widest text-muted-foreground uppercase">
          {eyebrow}
        </p>
        <h2
          id={`${id}-title`}
          className="text-2xl font-semibold tracking-tight text-balance md:text-3xl"
        >
          {title}
        </h2>
        {lead ? (
          <p className="text-base leading-relaxed text-pretty text-muted-foreground md:text-lg">
            {lead}
          </p>
        ) : null}
      </header>
      {children}
    </section>
  )
}

function SubHeading({ className, ...props }: React.ComponentProps<"h3">) {
  return (
    <h3
      className={cn("text-lg font-semibold tracking-tight", className)}
      {...props}
    />
  )
}

function Prose({ className, ...props }: React.ComponentProps<"p">) {
  return (
    <p
      className={cn(
        "max-w-3xl text-[0.9375rem] leading-relaxed text-pretty text-muted-foreground",
        className
      )}
      {...props}
    />
  )
}

function Code({ className, ...props }: React.ComponentProps<"code">) {
  return (
    <code
      className={cn(
        "rounded-sm bg-muted px-1 py-0.5 font-mono text-[0.85em] text-foreground",
        className
      )}
      {...props}
    />
  )
}

function TextLink({ className, ...props }: React.ComponentProps<"a">) {
  const external = props.href?.startsWith("http")
  return (
    <a
      className={cn(
        "rounded-sm text-foreground underline decoration-muted-foreground/50 underline-offset-4 outline-none hover:decoration-foreground focus-visible:ring-3 focus-visible:ring-ring/50",
        className
      )}
      {...(external ? { target: "_blank", rel: "noreferrer" } : {})}
      {...props}
    />
  )
}

export { Code, Prose, Section, SubHeading, TextLink }
