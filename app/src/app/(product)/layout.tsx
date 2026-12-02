import { ModeStatus } from "@/components/site/ModeStatus"

/** Product views: one column on the landing's grid, under the shared nav and the mode line. */
export default function ProductLayout({ children }: { children: React.ReactNode }) {
  return (
    <main className="site-container flex flex-1 flex-col gap-8 py-6 sm:gap-10 sm:py-8">
      <ModeStatus />
      {children}
    </main>
  )
}
