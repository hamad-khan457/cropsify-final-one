// A rounded status pill in the app's tones (MPill / MTone). Variant names are
// unchanged so callers keep choosing by meaning: green = good, red = bad,
// amber/yellow = needs attention, blue = informational, purple = notable
// (the app's solid green pill), gray = neutral.
const VARIANTS = {
  green:  'bg-sage-soft text-forest border-forest/25',
  red:    'bg-clay-soft text-clay border-clay/25',
  yellow: 'bg-ochre-soft text-ochre border-ochre/25',
  amber:  'bg-ochre-soft text-ochre border-ochre/25',
  blue:   'bg-steel-soft text-steel border-steel/25',
  purple: 'bg-gradient-to-b from-[#23804A] to-forest-deep text-white border-forest-deep',
  gray:   'bg-neutral-soft text-neutral border-neutral/25',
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
    green: 'bg-brass', red: 'bg-clay', yellow: 'bg-ochre', amber: 'bg-ochre',
    blue: 'bg-steel', purple: 'bg-mint-glow', gray: 'bg-neutral',
  };
  return map[v] ?? 'bg-neutral';
}

// Role → badge variant
export function roleBadge(role) {
  return { landowner: 'green', manager: 'blue', worker: 'amber', admin: 'purple' }[role] ?? 'gray';
}

// Role → the colour the role is drawn in (avatars, role labels, the role bar).
// Avatars are the app's MAvatar: initials on a soft wash of the role's tone.
export const ROLE_TONE = {
  landowner: { swatch: 'bg-forest', text: 'text-forest', avatar: 'bg-sage-soft text-forest' },
  manager:   { swatch: 'bg-steel',  text: 'text-steel',  avatar: 'bg-steel-soft text-steel' },
  worker:    { swatch: 'bg-ochre',  text: 'text-ochre',  avatar: 'bg-ochre-soft text-ochre' },
  admin:     { swatch: 'bg-clay',   text: 'text-clay',   avatar: 'bg-clay-soft text-clay' },
};
