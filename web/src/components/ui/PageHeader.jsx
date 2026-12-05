import { useLocation } from 'react-router-dom';
import { NAV } from '../layout/Sidebar';
import LogoMark from './LogoMark';

// The top of every page: a compact dark green banner. Row 1: the page's icon on
// a glass tile, the section pill and title beside it, and the actions on the
// right (white and glass versions of the usual buttons, see .hero-actions in
// index.css). Row 2: the description across the banner's full width, starting
// exactly under the title, so it reads in long even lines; `footer` adds a row
// under it.
// The icon is the page's own from the sidebar; pass `icon` to override it, and
// `eyebrow` to override the section pill.
//
// No transform, filter or isolation on the card itself: an action's dialog
// (ui/Modal) renders inside it and must stay fixed to the viewport.
export default function PageHeader({ title, description, icon, eyebrow, footer, children }) {
  const { pathname } = useLocation();
  const path = pathname.length > 1 ? pathname.replace(/\/+$/, '') : pathname;
  const index = NAV.findIndex((n) => n.to === path);
  const Icon = icon ?? NAV[index]?.icon;
  const section = eyebrow ?? sectionOf(index);

  return (
    <header className="relative rounded-[24px] bg-forest-deep text-white shadow-hero">
      {/* Decoration, clipped to the card. Sits first so the content paints over it. */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 overflow-hidden rounded-[24px]">
        <div className="absolute inset-0 bg-[radial-gradient(120%_150%_at_0%_0%,#2E8B57_0%,#1E6B3F_42%,#123F26_100%)]" />
        <svg className="absolute right-0 bottom-0 h-full w-[55%] opacity-[0.1]" viewBox="0 0 600 240" preserveAspectRatio="none" fill="none" stroke="#9FE0B5" strokeWidth="1.3">
          {Array.from({ length: 8 }, (_, i) => (
            <path key={i} d={`M${40 + i * 55} 240 C ${200 + i * 40} ${170 - i * 6}, ${380 + i * 20} ${110 - i * 6}, 640 ${40 + i * 18}`} />
          ))}
        </svg>
        <span className="absolute -right-16 -top-24 w-64 h-64 rounded-full border border-white/10" />
        <span className="absolute right-[20%] -bottom-20 w-60 h-36 rounded-full bg-mint-glow/15 blur-3xl" />
        <LogoMark size={150} onDark className="absolute -right-6 top-1/2 -translate-y-1/2 opacity-[0.08]" />
      </div>

      <div className="relative px-5 sm:px-7 py-5">
        {/* Row 1: icon, section pill and title on the left; actions on the right. */}
        <div className="flex flex-col gap-4 md:flex-row md:items-center md:justify-between md:gap-8">
          <div className="min-w-0 flex items-center gap-4">
            {Icon && (
              <span className="hidden sm:inline-flex shrink-0 items-center justify-center w-12 h-12 rounded-[15px] bg-white/[0.13] ring-1 ring-white/25 shadow-[inset_0_1px_0_rgba(255,255,255,0.18),0_8px_18px_-10px_rgba(0,0,0,0.5)]">
                <Icon className="w-6 h-6 text-white" />
              </span>
            )}
            <div className="min-w-0">
              {section && (
                <span className="inline-flex items-center gap-1.5 px-2.5 py-0.5 rounded-full bg-white/10 border border-white/20 text-[0.74rem] font-semibold text-mint-glow">
                  <span className="w-1.5 h-1.5 rounded-full bg-mint-glow" />
                  {section}
                </span>
              )}
              <h1 className="mt-1.5 font-serif !font-extrabold text-[1.45rem] sm:text-[1.6rem] leading-tight">{title}</h1>
            </div>
          </div>
          {children && <div className="hero-actions flex flex-wrap items-center gap-2.5 md:shrink-0 md:justify-end">{children}</div>}
        </div>

        {/* Row 2: the full width of the banner, starting exactly under the title
            (icon 3rem + gap 1rem), so the description runs in long, even lines. */}
        {(description || footer) && (
          <div className={Icon ? 'sm:pl-16' : ''}>
            {description && (
              <p className="mt-2.5 text-[0.95rem] leading-relaxed text-mint-hero [&_*]:!text-white [&_*]:!bg-transparent">{description}</p>
            )}
            {footer && <div className="mt-4">{footer}</div>}
          </div>
        )}
      </div>
    </header>
  );
}

// The sidebar section a page sits under ("Oversight", "Account"…); the top-level
// pages read "Cropsify admin".
function sectionOf(index) {
  if (index < 0) return 'Cropsify admin';
  for (let i = index; i >= 0; i -= 1) if (NAV[i].section) return NAV[i].section;
  return 'Cropsify admin';
}
