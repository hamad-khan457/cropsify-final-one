import { useLocation } from 'react-router-dom';
import { NAV } from './Sidebar';

// One entry per route in App.jsx. Matched exactly: a prefix match let '/'
// claim every path, so any page missing here was titled "Dashboard".
const TITLES = {
  '/':        'Dashboard',
  '/users':   'User Management',
  '/task-insights':        'Task Insights',
  '/financial-oversight':  'Financial Oversight',
  '/manager-salary-scale': 'Manager Salary Scale',
  '/payouts': 'Manager Payouts',
  '/agent-runs': 'AI Farm Agent',
  '/support':    'Help & Support',
  '/moderation': 'Moderation',
  '/reports':    'Reports & Export',
  '/audit-log':  'Audit Log',
  '/settings':   'System Settings',
  '/crop-pipeline':  'Recommendation Pipeline',
  '/training-data':  'Yield Training Data',
  '/market-prices':  'Market Prices',
  '/knowledge-base': 'Agro Knowledge Base',
  '/profile': 'My Profile',
};

// The nav section a path sits under ("Oversight", "Account"…), or null for
// the top-level pages.
const SECTION_OF = (() => {
  const map = {};
  let section = null;
  for (const item of NAV) {
    if (item.section) section = item.section;
    else map[item.to] = section;
  }
  return map;
})();

export function usePageMeta() {
  const { pathname } = useLocation();
  const path = pathname.length > 1 ? pathname.replace(/\/+$/, '') : pathname;
  return { path, title: TITLES[path] ?? 'Admin', section: SECTION_OF[path] ?? null };
}

export default function Header({ onMenuClick }) {
  const { title, section } = usePageMeta();

  return (
    <header className="sticky top-0 z-10 bg-sand/85 backdrop-blur border-b border-line-soft px-4 sm:px-10 py-3.5 flex flex-wrap items-center gap-4">
      <button
        onClick={onMenuClick}
        className="lg:hidden w-10 h-10 -ml-1 inline-flex items-center justify-center rounded-full bg-paper shadow-lift text-forest hover:bg-sage-soft transition"
        aria-label="Open menu"
      >
        <MenuIcon className="w-5 h-5" />
      </button>

      <nav aria-label="Breadcrumb">
        <p className="eyebrow">
          Admin
          {section && <><span aria-hidden="true" className="mx-1.5 text-line-strong">/</span>{section}</>}
          <span aria-hidden="true" className="mx-1.5 text-line-strong">/</span>
          <span className="text-ink font-semibold" aria-current="page">{title}</span>
        </p>
      </nav>

      <span className="ml-auto hidden sm:inline-flex items-center gap-2 px-3 py-1.5 rounded-full bg-sage-soft text-[0.75rem] font-semibold text-forest">
        <span className="w-1.5 h-1.5 rounded-full bg-brass" />
        Admin
      </span>
    </header>
  );
}

function MenuIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M4 6h16M4 12h16M4 18h16" />
    </svg>
  );
}