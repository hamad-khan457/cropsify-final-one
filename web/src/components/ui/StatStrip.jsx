// A row of headline figures, each on its own white tile (MStatTile).
// items: [{ label, value, hint?, tone? }]
//   value: a number (formatted with separators) or a ready string ("3%", "PKR 4,200", "—").
//   tone:  'clay' (bad), 'ochre' (attention) or 'sage' (good).
const TONES = { clay: 'text-clay', ochre: 'text-ochre', sage: 'text-forest' };

function display(value) {
  if (value === null || value === undefined || value === '') return '—';
  const n = Number(value);
  return Number.isFinite(n) && String(value).trim() !== '' ? n.toLocaleString() : value;
}

export default function StatStrip({ items, compact = false }) {
  return (
    <div className="grid gap-3.5 grid-cols-[repeat(auto-fit,minmax(min(100%,180px),1fr))]">
      {items.map(({ label, value, hint, tone }) => (
        <div key={label} className={`bg-paper rounded-tile shadow-card px-5 ${compact ? 'py-4' : 'py-5'}`}>
          <p className="kicker">{label}</p>
          <p className={`font-figure tabular-nums leading-none whitespace-nowrap ${compact ? 'mt-2.5 text-[1.85rem]' : 'mt-3 text-[2.15rem]'} ${TONES[tone] ?? 'text-ink'}`}>
            {display(value)}
          </p>
          {hint && <p className="mt-2 text-xs text-muted">{hint}</p>}
        </div>
      ))}
    </div>
  );
}
