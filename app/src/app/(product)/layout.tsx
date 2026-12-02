/** Product views: one column on the landing's grid, under the shared nav. */
export default function ProductLayout({ children }: { children: React.ReactNode }) {
  return <main className="site-container flex-1 py-8 sm:py-12">{children}</main>
}
