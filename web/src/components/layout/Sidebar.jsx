import { NavLink } from 'react-router-dom';
import { useAuth } from '../../context/AuthContext';
import LogoMark from '../ui/LogoMark';

// Also read by Header for the breadcrumb section.
export const NAV = [
  { to: '/',        icon: GridIcon,     label: 'Dashboard' },
  { to: '/users',   icon: UsersIcon,    label: 'Users' },
  { section: 'Oversight' },
  { to: '/task-insights',       icon: WorkflowIcon, label: 'Task insights' },
  { to: '/financial-oversight', icon: MoneyIcon,    label: 'Financial oversight' },
  { to: '/manager-salary-scale', icon: MoneyIcon,   label: 'Manager salary scale' },
  { to: '/payouts',             icon: MoneyIcon,    label: 'Manager payouts' },
  { to: '/agent-runs',          icon: WorkflowIcon, label: 'AI farm agent' },
  { to: '/support',             icon: HelpIcon,     label: 'Help & support' },
  { to: '/moderation',          icon: FlagIcon,     label: 'Moderation' },
  { to: '/reports',             icon: TableIcon,    label: 'Reports & export' },
  { to: '/audit-log',           icon: TableIcon,    label: 'Audit log' },
  { to: '/settings',            icon: CogIcon,      label: 'System settings' },
  { section: 'Crop recommendation' },
  { to: '/crop-pipeline',  icon: PipelineIcon, label: 'Pipeline & models' },
  { to: '/training-data',  icon: TableIcon,    label: 'Training data' },
  { to: '/market-prices',  icon: PriceIcon,    label: 'Market prices' },
  { to: '/knowledge-base', icon: BookIcon,     label: 'Knowledge base' },
  { section: 'Account' },
  { to: '/profile', icon: ProfileIcon,  label: 'My Profile' },
];

export default function Sidebar({ open, onClose }) {
  const { user, logout } = useAuth();

  return (
    <>
      {/* Mobile overlay */}
      {open && (
        <div
          className="fixed inset-0 z-20 bg-ink/50 lg:hidden"
          onClick={onClose}
        />
      )}

      <aside
        className={`
          fixed inset-y-0 left-0 z-30 flex flex-col w-[17rem] bg-forest text-cream
          transform transition-transform duration-200 ease-in-out
          lg:relative lg:translate-x-0 lg:z-auto
          ${open ? 'translate-x-0' : '-translate-x-full'}
        `}
      >
        {/* Logo */}
        <div className="flex items-center gap-3 px-6 pt-6 pb-[22px] border-b border-cream/[0.12]">
          <LogoMark size={42} />
          <div>
            <p className="font-serif text-2xl leading-none">Cropsify</p>
            <p className="mt-[5px] text-[0.5625rem] font-semibold uppercase tracking-[0.24em] text-brass">Admin panel</p>
          </div>
        </div>

        {/* Nav */}
        <nav aria-label="Main" className="flex-1 flex flex-col gap-0.5 px-3 pt-3.5 pb-[18px] overflow-y-auto overscroll-contain scrollbar-dark">
          {NAV.map(({ to, icon: Icon, label, section }) => section ? (
            <p key={section} className="px-3 pt-[18px] pb-1.5 text-[0.5625rem] font-semibold uppercase tracking-[0.24em] text-brass">
              {section}
            </p>
          ) : (
            <NavLink
              key={to}
              to={to}
              end={to === '/'}
              onClick={onClose}
              className={({ isActive }) =>
                `flex items-center gap-3 min-h-[42px] px-3 rounded text-[0.8438rem] transition-colors ${
                  isActive
                    ? 'bg-cream/[0.09] text-cream font-semibold'
                    : 'text-cream/[0.72] font-medium hover:bg-cream/[0.06] hover:text-cream'
                }`
              }
            >
              {({ isActive }) => (
                <>
                  <Icon className={`w-[18px] h-[18px] shrink-0 ${isActive ? 'text-brass' : ''}`} />
                  <span className="flex-1">{label}</span>
                  {isActive && <span aria-hidden="true" className="w-[5px] h-[5px] rounded-full bg-brass" />}
                </>
              )}
            </NavLink>
          ))}
        </nav>

        {/* User footer */}
        <div className="px-5 pt-[18px] pb-[22px] border-t border-cream/[0.12]">
          <div className="flex items-center gap-3">
            <div className="w-9 h-9 shrink-0 rounded-full bg-brass text-forest flex items-center justify-center font-bold text-[0.8125rem]">
              {user?.full_name?.[0]?.toUpperCase() ?? 'A'}
            </div>
            <div className="min-w-0">
              <p className="font-serif text-lg leading-tight truncate">{user?.full_name ?? 'Admin'}</p>
              <p className="mt-0.5 text-[0.7188rem] text-cream/[0.72] truncate">{user?.email}</p>
            </div>
          </div>
          <button
            onClick={logout}
            className="inline-flex items-center gap-[9px] mt-4 pb-1 border-b border-brass/50 text-[0.625rem] font-semibold uppercase tracking-[0.2em] text-brass hover:text-cream hover:border-cream/50 transition-colors"
          >
            <LogoutIcon className="w-3.5 h-3.5" />
            Sign out
          </button>
        </div>
      </aside>
    </>
  );
}

// ── Inline SVG icons ──────────────────────────────────────────────────────────
function GridIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z" />
    </svg>
  );
}
function UsersIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M17 20h5v-2a3 3 0 00-5.356-1.857M17 20H7m10 0v-2c0-.768-.231-1.48-.63-2.073M7 20H2v-2a3 3 0 015.356-1.857M7 20v-2c0-.768.231-1.48.63-2.073m0 0A5.002 5.002 0 0112 11a5 5 0 014.37 2.57M15 7a3 3 0 11-6 0 3 3 0 016 0z" />
    </svg>
  );
}
function ProfileIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M16 7a4 4 0 11-8 0 4 4 0 018 0zM12 14a7 7 0 00-7 7h14a7 7 0 00-7-7z" />
    </svg>
  );
}
function PipelineIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M4 6h4v4H4zM16 6h4v4h-4zM10 14h4v4h-4zM8 8h8M6 10v2a2 2 0 002 2h2m8-4v2a2 2 0 01-2 2h-2" />
    </svg>
  );
}
function TableIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 5h18v14H3zM3 10h18M3 15h18M9 5v14" />
    </svg>
  );
}
function PriceIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M7 7h.01M7 3h5a2 2 0 011.41.59l7 7a2 2 0 010 2.82l-5 5a2 2 0 01-2.82 0l-7-7A2 2 0 015 10V5a2 2 0 012-2z" />
    </svg>
  );
}
function BookIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M12 6.25C10.5 5 8.5 4.5 6 4.5c-1 0-2 .1-3 .4v13c1-.3 2-.4 3-.4 2.5 0 4.5.5 6 1.75m0-13c1.5-1.25 3.5-1.75 6-1.75 1 0 2 .1 3 .4v13c-1-.3-2-.4-3-.4-2.5 0-4.5.5-6 1.75m0-13v13" />
    </svg>
  );
}
function LogoutIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M17 16l4-4m0 0l-4-4m4 4H7m6 4v1a2 2 0 01-2 2H5a2 2 0 01-2-2V7a2 2 0 012-2h6a2 2 0 012 2v1" />
    </svg>
  );
}

function WorkflowIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2m-3 7h3m-6 0h.01M12 16h3m-6 0h.01" />
    </svg>
  );
}

function MoneyIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
  );
}

function FlagIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 21V4m0 0h13l-2 4 2 4H3" />
    </svg>
  );
}

function CogIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M10.3 4.3c.4-1.7 2.9-1.7 3.4 0a1.7 1.7 0 002.6 1.1c1.5-.9 3.3.8 2.4 2.4a1.7 1.7 0 001 2.5c1.8.5 1.8 2.9 0 3.4a1.7 1.7 0 00-1 2.6c.9 1.5-.9 3.3-2.4 2.4a1.7 1.7 0 00-2.6 1c-.5 1.8-2.9 1.8-3.4 0a1.7 1.7 0 00-2.5-1c-1.6.9-3.3-.9-2.4-2.4a1.7 1.7 0 00-1.1-2.6c-1.7-.5-1.7-2.9 0-3.4a1.7 1.7 0 001.1-2.5c-.9-1.6.8-3.3 2.4-2.4 1 .6 2.3.1 2.5-1.1z" />
      <path strokeLinecap="round" strokeLinejoin="round" d="M15 12a3 3 0 11-6 0 3 3 0 016 0z" />
    </svg>
  );
}

function HelpIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M8.228 9c.549-1.165 2.03-2 3.772-2 2.21 0 4 1.343 4 3 0 1.4-1.278 2.575-3.006 2.907-.542.104-.994.54-.994 1.093m0 3h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
  );
}
