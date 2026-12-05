// A titled card (MCard with a heading). The header is a pale green band; the
// title sits in a raised heading pill (.heading-pill in index.css) with the
// icon on a dark green disc. Optional small eyebrow above, subtitle below, and
// actions on the right. `flush` drops the body padding for tables and lists
// that draw their own row padding.
export default function Panel({ eyebrow, title, subtitle, actions, icon: Icon, flush = false, className = '', children }) {
  return (
    <section className={`card ${className}`}>
      {(title || eyebrow || actions) && (
        <div className="flex flex-wrap items-center justify-between gap-4 px-6 py-4 bg-gradient-to-r from-[#EEF6EF] via-[#F6FAF6] to-paper border-b-[1.5px] border-line-soft">
          <div className="min-w-0">
            {eyebrow && <p className="kicker mb-2 pl-1">{eyebrow}</p>}
            {title && (
              <div className="heading-pill">
                <span className="heading-pill-icon">
                  {Icon ? <Icon className="w-5 h-5" /> : <LeafIcon className="w-5 h-5" />}
                </span>
                <h2 className="heading-pill-text">{title}</h2>
              </div>
            )}
            {subtitle && <p className="mt-2.5 pl-1 text-[0.9rem] leading-relaxed text-muted">{subtitle}</p>}
          </div>
          {actions && <div className="flex flex-wrap items-center gap-2.5">{actions}</div>}
        </div>
      )}
      <div className={flush ? '' : 'px-6 py-5'}>{children}</div>
    </section>
  );
}

function LeafIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.9} strokeLinecap="round" strokeLinejoin="round">
      <path d="M5 19c0-8 5-13 15-14-1 10-6 15-14 15M5 19l7-7" />
    </svg>
  );
}
