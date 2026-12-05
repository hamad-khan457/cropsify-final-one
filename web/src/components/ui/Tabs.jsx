// The app's segmented picker (MSegmented): options in a pale green track, the
// chosen one raised on white. The panel's one tab style.
// tabs: [{ key, label, count? }]
export default function Tabs({ tabs, value, onChange, label }) {
  return (
    <div role="tablist" aria-label={label} className="w-fit max-w-full flex flex-wrap gap-1 p-1 rounded-btn bg-mint-track">
      {tabs.map((t) => (
        <button
          key={t.key}
          type="button"
          role="tab"
          aria-selected={value === t.key}
          onClick={() => onChange(t.key)}
          className={tabClass(value === t.key)}
        >
          {t.label}
          {t.count != null && (
            <span className={`ml-1.5 px-1.5 py-px rounded-full text-[0.7rem] ${value === t.key ? 'bg-sage-soft text-forest' : 'bg-paper/70 text-muted'}`}>
              {t.count}
            </span>
          )}
        </button>
      ))}
    </div>
  );
}

// Shared with pages that draw their own tab row, so every tab looks the same.
export function tabClass(active) {
  return `h-9 px-4 rounded-xl text-[0.82rem] transition-all ${
    active ? 'bg-paper text-forest font-semibold shadow-lift' : 'text-muted font-medium hover:text-ink'
  }`;
}
