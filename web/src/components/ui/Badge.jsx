// Square status chip in the app's palette. Variant names are unchanged so
// callers keep choosing by meaning: green = good, red = bad, amber/yellow =
// needs attention, blue = informational, purple = notable, gray = neutral.
const VARIANTS = {
  green:  'bg-sage-soft text-sage border-sage-soft',
  red:    'bg-clay-soft text-clay border-clay-soft',
  yellow: 'bg-ochre-soft text-ochre border-ochre-soft',
  amber:  'bg-ochre-soft text-ochre border-ochre-soft',
  blue:   'bg-steel-soft text-steel border-steel-soft',
  purple: 'bg-transparent text-brass-dark border-brass',
  gray:   'bg-transparent text-muted border-line-strong',
};

export default function Badge({ children, variant = 'gray', dot = false }) {
  return (
    <span className={`chip ${VARIANTS[variant] ?? VARIANTS.gray}`}>
      {dot && <span className={`w-1.5 h-1.5 rounded-full ${dotColor(variant)}`} />}
      {children}
    </span>
  );
}

function dotColor(v) {
  const map = {
    green: 'bg-sage', red: 'bg-clay', yellow: 'bg-ochre', amber: 'bg-ochre',
    blue: 'bg-steel', purple: 'bg-brass', gray: 'bg-gray-400',
  };
  return map[v] ?? 'bg-gray-400';
}

// Role → badge variant
export function roleBadge(role) {
  return { landowner: 'green', manager: 'blue', worker: 'amber', admin: 'purple' }[role] ?? 'gray';
}

// Role → the colour the role is drawn in (avatars, role labels, the role bar).
export const ROLE_TONE = {
  landowner: { swatch: 'bg-forest', text: 'text-forest', avatar: 'bg-forest text-cream' },
  manager:   { swatch: 'bg-steel',  text: 'text-steel',  avatar: 'bg-steel text-cream' },
  worker:    { swatch: 'bg-brass',  text: 'text-brass-dark', avatar: 'bg-line text-ink' },
  admin:     { swatch: 'bg-clay',   text: 'text-clay',   avatar: 'bg-brass text-forest' },
};
