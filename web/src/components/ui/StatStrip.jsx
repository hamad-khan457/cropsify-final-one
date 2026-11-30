// A row of headline figures between a dark rule and a light one.
// items: [{ label, value, hint?, tone? }]
//   value: a number (formatted with separators) or a ready string ("3%", "PKR 4,200", "—").
//   tone:  'clay' (bad), 'ochre' (attention) or 'sage' (good).
const TONES = { clay: 'text-clay', ochre: 'text-ochre', sage: 'text-sage' };

function display(value) {
  if (value === null || value === undefined || value === '') return '—';
  const n = Number(value);
  return Number.isFinite(n) && String(value).trim() !== '' ? n.toLocaleString() : value;
}

export default function StatStrip({ items, compact = false }) {
  return (
    <div className="stat-strip grid grid-cols-[repeat(auto-fit,minmax(min(100%,170px),1fr))] border-t border-ink border-b border-line">
      {items.map(({ label, value, hint, tone }) => (
        <div key={label} className={`border-l border-line px-5 ${compact ? 'pt-5 pb-[18px]' : 'pt-[22px] pb-5'}`}>
          <p className="kicker">{label}</p>
          <p className={`stat-figure font-figure tabular-nums leading-none whitespace-nowrap ${compact ? 'is-compact mt-3 text-[2.5rem]' : 'mt-3.5 text-[3rem]'} ${TONES[tone] ?? 'text-forest'}`}>
            {display(value)}
          </p>
          {hint && <p className="mt-2 text-xs text-muted">{hint}</p>}
        </div>
      ))}
    </div>
  );
}
