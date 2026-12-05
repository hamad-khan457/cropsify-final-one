// A row of headline figures, each on a compact outlined tile (MStatTile): a
// thin accent bar in the figure's tone down the left edge, the icon on a solid
// disc, and beside it the label with the figure under it. Any hint sits below.
// items: [{ label, value, hint?, tone?, icon? }]
//   value: a number (formatted with separators) or a ready string ("3%", "PKR 4,200", "—").
//   tone:  'clay' (bad), 'ochre' (attention) or 'sage' (good).
//   icon:  an icon component, drawn white on a disc in the figure's tone.
const TONE = {
  clay:  { figure: 'text-clay',   border: 'border-clay/25',   bar: 'bg-clay',   tile: 'from-[#B8503A] to-clay-deep' },
  ochre: { figure: 'text-ochre',  border: 'border-ochre/25',  bar: 'bg-ochre',  tile: 'from-[#A8792A] to-ochre' },
  sage:  { figure: 'text-forest', border: 'border-forest/25', bar: 'bg-forest', tile: 'from-[#2E8B57] to-forest-deep' },
};
const PLAIN = { figure: 'text-ink', border: 'border-line', bar: 'bg-forest/60', tile: 'from-[#2E8B57] to-forest-deep' };

function display(value) {
  if (value === null || value === undefined || value === '') return '—';
  const n = Number(value);
  return Number.isFinite(n) && String(value).trim() !== '' ? n.toLocaleString() : value;
}

export default function StatStrip({ items, compact = false }) {
  return (
    <div className="grid gap-4 grid-cols-[repeat(auto-fit,minmax(min(100%,190px),1fr))]">
      {items.map(({ label, value, hint, tone, icon: Icon }) => {
        const t = TONE[tone] ?? PLAIN;
        return (
          <div key={label}
               className={`relative overflow-hidden bg-paper rounded-[18px] border-[1.5px] ${t.border} shadow-card pl-5 pr-4 ${compact ? 'py-3' : 'py-3.5'}
                           transition duration-200 hover:-translate-y-0.5 hover:shadow-[0_2px_4px_rgba(20,36,26,0.05),0_14px_28px_-12px_rgba(20,36,26,0.16)]`}>
            <span aria-hidden="true" className={`absolute left-0 top-3 bottom-3 w-1 rounded-r-full ${t.bar}`} />
            <div className="flex items-center gap-3">
              {Icon && (
                <span className={`inline-flex shrink-0 items-center justify-center w-10 h-10 rounded-[12px] text-white bg-gradient-to-br ${t.tile}`}>
                  <Icon className="w-5 h-5" />
                </span>
              )}
              <div className="min-w-0">
                <p className="text-[0.86rem] font-semibold leading-snug text-muted">{label}</p>
                <p className={`mt-0.5 font-figure tabular-nums leading-tight whitespace-nowrap text-[1.45rem] ${t.figure}`}>
                  {display(value)}
                </p>
              </div>
            </div>
            {hint && <p className="mt-1.5 text-[0.84rem] leading-snug text-muted">{hint}</p>}
          </div>
        );
      })}
    </div>
  );
}
