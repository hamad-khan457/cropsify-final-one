// The top of a page (MScreenHeading): a semibold title, optional description,
// and any actions. On wide screens the actions stay on the title's right even
// when the description runs long.
export default function PageHeader({ title, description, children }) {
  return (
    <div className="flex flex-col gap-5 lg:flex-row lg:items-end lg:justify-between lg:gap-10">
      <div className="min-w-0 max-w-4xl">
        <h1 className="font-serif text-[1.75rem] sm:text-[2rem] leading-[1.15] text-ink">{title}</h1>
        {description && <p className="mt-2 text-sm leading-relaxed text-muted">{description}</p>}
      </div>
      {children && <div className="flex flex-wrap gap-2.5 lg:shrink-0 lg:justify-end">{children}</div>}
    </div>
  );
}
