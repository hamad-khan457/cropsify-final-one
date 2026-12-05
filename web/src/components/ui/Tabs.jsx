// The app's segmented picker (MSegmented): options on an outlined white track,
// the chosen one a solid green pill. The panel's one tab style.
// tabs: [{ key, label, count? }]
export default function Tabs({ tabs, value, onChange, label }) {
  return (
    <div role="tablist" aria-label={label} className="w-fit max-w-full flex flex-wrap gap-1 p-1.5 rounded-[20px] bg-paper border-[1.5px] border-line shadow-[0_3px_0_0_#E3ECE3]">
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
            <span className={`ml-2 px-2 py-px rounded-full text-[0.8rem] font-bold ${value === t.key ? 'bg-white/20 text-white' : 'bg-sage-soft text-forest'}`}>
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
  return `inline-flex items-center h-11 px-5 rounded-[14px] text-[0.95rem] transition-all ${
    active
      ? 'bg-gradient-to-b from-[#23804A] to-forest-deep text-white font-semibold shadow-[0_3px_0_0_#0E3B21]'
      : 'text-body font-medium hover:bg-sage-soft hover:text-forest-deep'
  }`;
}
