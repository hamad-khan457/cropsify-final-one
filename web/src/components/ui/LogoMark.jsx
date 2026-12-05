// The Cropsify seedling mark, traced from CropsifyMark in
// cropsify/lib/widgets/marks.dart (viewBox 0 0 120 120).
//   onDark = false: the compact mark for a light ground — one leaf-green ring,
//                   forest stem, no bud (CropsifyMark.compact).
//   onDark = true:  the full lockup for a green ground — two mint rings, white
//                   stem and bud (CropsifyMark.onDark).
export default function LogoMark({ size = 42, onDark = false, className = '' }) {
  const stem = onDark ? '#FFFFFF' : '#1E6B3F';
  const ring = onDark ? '#9FE0B5' : '#2E8B57';
  const drop = onDark ? 0 : 2; // the compact mark's leaves sit 2px lower

  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 120 120"
      fill="none"
      strokeLinecap="round"
      strokeLinejoin="round"
      className={`shrink-0 ${className}`}
    >
      <circle cx="60" cy="60" r="52" stroke={ring} strokeWidth={onDark ? 2 : 3} strokeOpacity={onDark ? 0.55 : 1} />
      {onDark && <circle cx="60" cy="60" r="44" stroke={ring} strokeWidth="1.6" />}
      <path d={`M60 88V${onDark ? 44 : 46}`} stroke={stem} strokeWidth="3" />
      <path d={`M60 ${62 + drop}c0-10 6-17 17-18-1 11-7 17-17 18z`} stroke={stem} strokeWidth="2.6" />
      <path d={`M60 ${74 + drop}c0-9-5-15-15-16 1 10 6 15 15 16z`} stroke={ring} strokeWidth="2.6" />
      {onDark && <path d="M60 44c4.5-2.5 4.5-9 0-12-4.5 3-4.5 9.5 0 12z" stroke={stem} strokeWidth="2.4" />}
    </svg>
  );
}
