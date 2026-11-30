// Cropsify mark: a sprouting stem inside a brass ring, as in the phone app.
export default function LogoMark({ size = 42, className = '' }) {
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
      <circle cx="60" cy="60" r="52" stroke="#A98C4B" strokeWidth="3" />
      <path d="M60 88V46" stroke="#F6F2E7" strokeWidth="3" />
      <path d="M60 64c0-10 6-17 17-18-1 11-7 17-17 18z" stroke="#F6F2E7" strokeWidth="2.6" />
      <path d="M60 76c0-9-5-15-15-16 1 10 6 15 15 16z" stroke="#A98C4B" strokeWidth="2.6" />
    </svg>
  );
}
