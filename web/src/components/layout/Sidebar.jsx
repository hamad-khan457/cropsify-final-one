import { useEffect, useRef } from 'react';
import { NavLink, useLocation } from 'react-router-dom';
import { useAuth } from '../../context/AuthContext';
import LogoMark from '../ui/LogoMark';

// Also read by Header (breadcrumb section) and PageHeader (the title's icon).
// Every page has its own icon, so the sidebar and the page title agree.
export const NAV = [
  { to: '/',        icon: GridIcon,     label: 'Dashboard' },
  { to: '/users',   icon: UsersIcon,    label: 'Users' },
  { section: 'Oversight' },
  { to: '/task-insights',       icon: ChartIcon,    label: 'Task insights' },
  { to: '/financial-oversight', icon: MoneyIcon,    label: 'Financial oversight' },
  { to: '/manager-salary-scale', icon: ScaleIcon,   label: 'Manager salary scale' },
  { to: '/payouts',             icon: WalletIcon,   label: 'Manager payouts' },
  { to: '/agent-runs',          icon: SparkIcon,    label: 'AI farm agent' },
  { to: '/support',             icon: HelpIcon,     label: 'Help & support' },
  { to: '/moderation',          icon: FlagIcon,     label: 'Moderation' },
  { to: '/reports',             icon: DownloadIcon, label: 'Reports & export' },
  { to: '/audit-log',           icon: HistoryIcon,  label: 'Audit log' },
  { to: '/settings',            icon: CogIcon,      label: 'System settings' },
  { section: 'Crop recommendation' },
  { to: '/crop-pipeline',  icon: PipelineIcon, label: 'Pipeline & models' },
  { to: '/training-data',  icon: DatabaseIcon, label: 'Training data' },
  { to: '/market-prices',  icon: PriceIcon,    label: 'Market prices' },
  { to: '/knowledge-base', icon: BookIcon,     label: 'Knowledge base' },
  { section: 'Account' },
  { to: '/profile', icon: ProfileIcon,  label: 'My Profile' },
];

export default function Sidebar({ open, onClose }) {
  const { user, logout } = useAuth();
  const { pathname } = useLocation();
  const navRef = useRef(null);

  // Keep the current page's link in view when the list is taller than the screen.
  useEffect(() => {
    navRef.current?.querySelector('[aria-current="page"]')?.scrollIntoView({ block: 'nearest' });
  }, [pathname]);

  return (
    <>
      {/* Mobile overlay */}
      {open && (
        <div
          className="fixed inset-0 z-20 bg-ink/40 backdrop-blur-[2px] lg:hidden"
          onClick={onClose}
        />
      )}

      {/* A floating rounded container on the mint page: a green brand card on
          top, each page's dark icon on a white tile, section names in pills,
          the current page a solid green pill. */}
      <aside
        className={`
          fixed inset-y-0 left-0 z-30 flex flex-col w-[19rem] text-ink
          bg-gradient-to-b from-[#F8FBF7] via-paper to-[#E9F3EB]
          border-r border-line lg:border lg:rounded-[30px] lg:my-4 lg:ml-4
          shadow-[0_24px_50px_-30px_rgba(20,60,36,0.45)]
          transform transition-transform duration-200 ease-in-out
          lg:relative lg:translate-x-0 lg:z-auto
          ${open ? 'translate-x-0' : '-translate-x-full'}
        `}
      >
        {/* Brand card */}
        <div className="relative overflow-hidden flex items-center gap-3.5 mx-3.5 mt-3.5 mb-1 px-4 py-4 rounded-[22px] text-white
                        bg-[radial-gradient(130%_140%_at_0%_0%,#2E8B57_0%,#1E6B3F_45%,#123F26_100%)] shadow-hero">
          <span aria-hidden="true" className="pointer-events-none absolute -right-8 -top-10 w-32 h-32 rounded-full border border-white/10" />
          <span className="relative inline-flex shrink-0 items-center justify-center w-[3.4rem] h-[3.4rem]">
            <span aria-hidden="true" className="absolute inset-0 rounded-full border border-dashed border-mint-glow/60 animate-spin-slow motion-reduce:animate-none" />
            <LogoMark size={44} onDark />
          </span>
          <div className="relative min-w-0">
            <p className="font-serif !font-extrabold text-[1.45rem] leading-none tracking-tight">Cropsify</p>
            <p className="mt-1.5 inline-flex items-center gap-1.5 px-2 py-0.5 rounded-full bg-white/10 border border-white/15 text-[0.72rem] font-semibold text-mint-glow">
              <span className="w-1.5 h-1.5 rounded-full bg-mint-glow" />
              Admin panel
            </p>
          </div>
        </div>

        {/* Nav */}
        <nav ref={navRef} aria-label="Main" className="flex-1 flex flex-col gap-1 px-3.5 pt-2 pb-4 overflow-y-auto overscroll-contain scrollbar-light">
          {NAV.map(({ to, icon: Icon, label, section }) => section ? (
            <p key={section} className="pt-5 pb-1.5 pl-1">
              <span className="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-sage-soft border border-forest/15 text-[0.78rem] font-bold text-forest-deep">
                <span className="w-1.5 h-1.5 rounded-full bg-forest" />
                {section}
              </span>
            </p>
          ) : (
            <NavLink
              key={to}
              to={to}
              end={to === '/'}
              onClick={onClose}
              className={({ isActive }) =>
                `group flex items-center gap-3 min-h-[50px] pl-1.5 pr-3 rounded-[17px] text-[1rem] transition-all duration-150 ${
                  isActive
                    ? 'bg-gradient-to-r from-forest to-forest-deep text-white font-semibold shadow-[0_3px_0_0_#0E3B21,0_12px_22px_-12px_rgba(30,107,63,0.7)]'
                    : 'text-ink font-medium hover:bg-paper hover:shadow-lift hover:text-forest-deep'
                }`
              }
            >
              {({ isActive }) => (
                <>
                  <span className={`inline-flex shrink-0 items-center justify-center w-10 h-10 rounded-[13px] transition-colors ${
                    isActive
                      ? 'bg-paper text-forest-deep shadow-[0_2px_6px_rgba(0,0,0,0.18)]'
                      : 'bg-paper border border-line text-forest-deep group-hover:border-forest/30 group-hover:bg-sage-soft'
                  }`}>
                    <Icon className="w-5 h-5" />
                  </span>
                  <span className="flex-1 truncate">{label}</span>
                  {isActive && <ChevronIcon className="w-4 h-4 text-mint-glow" />}
                </>
              )}
            </NavLink>
          ))}
        </nav>

        {/* User footer */}
        <div className="m-3.5 mt-1 p-2.5 flex items-center gap-3 rounded-[22px] bg-paper border border-line shadow-card">
          <div className="w-11 h-11 shrink-0 rounded-full bg-gradient-to-br from-[#2E8B57] to-forest-deep text-white ring-[3px] ring-sage-soft flex items-center justify-center font-serif text-[1.05rem]">
            {user?.full_name?.[0]?.toUpperCase() ?? 'A'}
          </div>
          <div className="min-w-0 flex-1">
            <p className="text-[0.95rem] font-semibold leading-tight truncate">{user?.full_name ?? 'Admin'}</p>
            <p className="mt-0.5 text-[0.78rem] text-muted truncate">{user?.email}</p>
          </div>
          <button
            onClick={logout}
            aria-label="Sign out"
            title="Sign out"
            className="w-11 h-11 shrink-0 inline-flex items-center justify-center rounded-[14px] bg-clay-soft/70 border-[1.5px] border-clay/25 text-clay hover:bg-clay hover:text-white hover:border-clay transition-colors"
          >
            <LogoutIcon className="w-5 h-5" />
          </button>
        </div>
      </aside>
    </>
  );
}

// ── Inline SVG icons ──────────────────────────────────────────────────────────
function GridIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z" />
    </svg>
  );
}
function UsersIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M17 20h5v-2a3 3 0 00-5.356-1.857M17 20H7m10 0v-2c0-.768-.231-1.48-.63-2.073M7 20H2v-2a3 3 0 015.356-1.857M7 20v-2c0-.768.231-1.48.63-2.073m0 0A5.002 5.002 0 0112 11a5 5 0 014.37 2.57M15 7a3 3 0 11-6 0 3 3 0 016 0z" />
    </svg>
  );
}
function ProfileIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M16 7a4 4 0 11-8 0 4 4 0 018 0zM12 14a7 7 0 00-7 7h14a7 7 0 00-7-7z" />
    </svg>
  );
}
function PipelineIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M4 6h4v4H4zM16 6h4v4h-4zM10 14h4v4h-4zM8 8h8M6 10v2a2 2 0 002 2h2m8-4v2a2 2 0 01-2 2h-2" />
    </svg>
  );
}
function PriceIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M7 7h.01M7 3h5a2 2 0 011.41.59l7 7a2 2 0 010 2.82l-5 5a2 2 0 01-2.82 0l-7-7A2 2 0 015 10V5a2 2 0 012-2z" />
    </svg>
  );
}
function BookIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M12 6.25C10.5 5 8.5 4.5 6 4.5c-1 0-2 .1-3 .4v13c1-.3 2-.4 3-.4 2.5 0 4.5.5 6 1.75m0-13c1.5-1.25 3.5-1.75 6-1.75 1 0 2 .1 3 .4v13c-1-.3-2-.4-3-.4-2.5 0-4.5.5-6 1.75m0-13v13" />
    </svg>
  );
}
function ChevronIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2.4}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M9 6l6 6-6 6" />
    </svg>
  );
}
function LogoutIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M17 16l4-4m0 0l-4-4m4 4H7m6 4v1a2 2 0 01-2 2H5a2 2 0 01-2-2V7a2 2 0 012-2h6a2 2 0 012 2v1" />
    </svg>
  );
}


function MoneyIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
  );
}

function FlagIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 21V4m0 0h13l-2 4 2 4H3" />
    </svg>
  );
}

function CogIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M10.3 4.3c.4-1.7 2.9-1.7 3.4 0a1.7 1.7 0 002.6 1.1c1.5-.9 3.3.8 2.4 2.4a1.7 1.7 0 001 2.5c1.8.5 1.8 2.9 0 3.4a1.7 1.7 0 00-1 2.6c.9 1.5-.9 3.3-2.4 2.4a1.7 1.7 0 00-2.6 1c-.5 1.8-2.9 1.8-3.4 0a1.7 1.7 0 00-2.5-1c-1.6.9-3.3-.9-2.4-2.4a1.7 1.7 0 00-1.1-2.6c-1.7-.5-1.7-2.9 0-3.4a1.7 1.7 0 001.1-2.5c-.9-1.6.8-3.3 2.4-2.4 1 .6 2.3.1 2.5-1.1z" />
      <path strokeLinecap="round" strokeLinejoin="round" d="M15 12a3 3 0 11-6 0 3 3 0 016 0z" />
    </svg>
  );
}

function HelpIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M8.228 9c.549-1.165 2.03-2 3.772-2 2.21 0 4 1.343 4 3 0 1.4-1.278 2.575-3.006 2.907-.542.104-.994.54-.994 1.093m0 3h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
  );
}

function ChartIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M4 20h16M7 16v-5m5 5V7m5 9v-3" />
    </svg>
  );
}
function ScaleIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M12 4v16m-6 0h12M5 7h14M5 7l-3 6a3 3 0 006 0L5 7zm14 0l-3 6a3 3 0 006 0l-3-6z" />
    </svg>
  );
}
function WalletIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 7.5A2.5 2.5 0 015.5 5h12A1.5 1.5 0 0119 6.5V8M3 7.5v10A2.5 2.5 0 005.5 20h13a1.5 1.5 0 001.5-1.5V15M3 7.5A2.5 2.5 0 005.5 10H20v5m0 0h-3.5a2.5 2.5 0 010-5H20" />
    </svg>
  );
}
function SparkIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M9.8 15.9L9 18.75l-.8-2.85a4.5 4.5 0 00-3.1-3.1L2.25 12l2.85-.8a4.5 4.5 0 003.1-3.1L9 5.25l.8 2.85a4.5 4.5 0 003.1 3.1l2.85.8-2.85.8a4.5 4.5 0 00-3.1 3.1zM18.26 8.72L18 9.75l-.26-1.03a3.38 3.38 0 00-2.46-2.46L14.25 6l1.03-.26a3.38 3.38 0 002.46-2.46L18 2.25l.26 1.03a3.38 3.38 0 002.46 2.46l1.03.26-1.03.26a3.38 3.38 0 00-2.46 2.46z" />
    </svg>
  );
}
function DownloadIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M12 4v11m0 0l-4-4m4 4l4-4M4 17v1a2 2 0 002 2h12a2 2 0 002-2v-1" />
    </svg>
  );
}
function HistoryIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 12a9 9 0 109-9 9.75 9.75 0 00-6.74 2.74L3 8m0-5v5h5m4-1v5l4 2" />
    </svg>
  );
}
function DatabaseIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M4 6c0-1.66 3.58-3 8-3s8 1.34 8 3-3.58 3-8 3-8-1.34-8-3zm0 0v6c0 1.66 3.58 3 8 3s8-1.34 8-3V6M4 12v6c0 1.66 3.58 3 8 3s8-1.34 8-3v-6" />
    </svg>
  );
}
