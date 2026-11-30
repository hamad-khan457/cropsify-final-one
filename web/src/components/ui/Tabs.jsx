// Underlined uppercase tabs, the panel's one tab style.
// tabs: [{ key, label, count? }]
export default function Tabs({ tabs, value, onChange, label }) {
  return (
    <div role="tablist" aria-label={label} className="flex flex-wrap gap-x-8 border-b border-line">
      {tabs.map((t) => (
        <button
          key={t.key}
          type="button"
          role="tab"
          aria-selected={value === t.key}
          onClick={() => onChange(t.key)}
          className={`h-11 -mb-px border-b-2 text-[0.6875rem] uppercase tracking-[0.18em] transition-colors ${
            value === t.key ? 'border-forest text-ink font-bold' : 'border-transparent text-muted font-semibold hover:text-ink'
          }`}
        >
          {t.label}{t.count != null && ` · ${t.count}`}
        </button>
      ))}
    </div>
  );
}
