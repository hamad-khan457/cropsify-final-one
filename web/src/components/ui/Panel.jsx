// A titled card (MCard with a heading): small muted eyebrow, semibold title,
// optional subtitle, and actions on the right. `flush` drops the body padding
// for tables and lists that draw their own row padding.
export default function Panel({ eyebrow, title, subtitle, actions, flush = false, className = '', children }) {
  return (
    <section className={`card ${className}`}>
      {(title || eyebrow || actions) && (
        <div className="flex flex-wrap items-end justify-between gap-3 px-6 pt-5 pb-4 border-b border-line-soft">
          <div className="min-w-0">
            {eyebrow && <p className="kicker">{eyebrow}</p>}
            {title && <h2 className={`${eyebrow ? 'mt-0.5' : ''} font-serif text-[1.2rem] leading-tight text-ink`}>{title}</h2>}
            {subtitle && <p className="mt-1 text-[0.8rem] text-muted">{subtitle}</p>}
          </div>
          {actions && <div className="flex flex-wrap items-center gap-2.5">{actions}</div>}
        </div>
      )}
      <div className={flush ? '' : 'px-6 py-5'}>{children}</div>
    </section>
  );
}
