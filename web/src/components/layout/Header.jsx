import { useState } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { format } from 'date-fns';
import { NAV } from './Sidebar';
import { useAuth } from '../../context/AuthContext';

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
  const { user } = useAuth();

  return (
    <header className="mx-3 sm:mx-6 mt-3 lg:mt-4 px-3 sm:px-5 py-3 flex items-center gap-3 sm:gap-4
                       rounded-[24px] bg-paper/90 border border-line shadow-[0_14px_34px_-24px_rgba(20,60,36,0.45)]">
      <button
        onClick={onMenuClick}
        className="lg:hidden w-11 h-11 inline-flex items-center justify-center rounded-[14px] bg-sage-soft text-forest-deep hover:bg-forest hover:text-white transition"
        aria-label="Open menu"
      >
        <MenuIcon className="w-5 h-5" />
      </button>

      <nav aria-label="Breadcrumb" className="min-w-0 flex-1 flex items-center gap-1.5 text-[0.9rem]">
        <span className="hidden sm:inline-flex shrink-0 items-center gap-1.5 h-9 px-2.5 2xl:px-3 rounded-full bg-mint-field border border-line-soft font-medium text-muted">
          <HomeIcon className="w-4 h-4 text-forest" />
          <span className="hidden 2xl:inline">Admin</span>
        </span>
        {section && (
          <>
            <ChevronIcon className="hidden 2xl:block w-4 h-4 text-line-strong shrink-0" />
            <span className="hidden 2xl:inline-flex items-center h-9 px-3 rounded-full bg-mint-field border border-line-soft font-medium text-muted whitespace-nowrap">{section}</span>
          </>
        )}
        <ChevronIcon className="hidden sm:block w-4 h-4 text-line-strong shrink-0" />
        <span aria-current="page"
              className="min-w-0 truncate h-9 leading-9 px-3.5 rounded-full bg-gradient-to-b from-[#23804A] to-forest-deep text-white font-semibold shadow-[0_2px_0_0_#0E3B21]">
          {title}
        </span>
      </nav>

      <div className="ml-auto shrink-0 flex items-center gap-2.5">
        <PageJump />
        <span className="hidden 2xl:inline-flex items-center gap-2.5 h-11 pl-1.5 pr-4 rounded-full bg-mint-field border border-line-soft text-[0.88rem] font-medium text-body">
          <span className="inline-flex items-center justify-center w-8 h-8 rounded-full bg-paper border border-line text-forest-deep">
            <CalendarIcon className="w-4 h-4" />
          </span>
          {format(new Date(), 'EEE, d MMM yyyy')}
        </span>
        <span className="hidden sm:inline-flex items-center gap-2.5 h-11 pl-1.5 pr-2 rounded-full bg-paper border border-line">
          <span className="w-8 h-8 rounded-full bg-gradient-to-br from-[#2E8B57] to-forest-deep text-white flex items-center justify-center text-[0.85rem] font-bold">
            {user?.full_name?.[0]?.toUpperCase() ?? 'A'}
          </span>
          <span className="hidden xl:block text-[0.9rem] font-semibold text-ink max-w-[10rem] truncate">{user?.full_name ?? 'Admin'}</span>
          <span className="px-2.5 py-1 rounded-full bg-sage-soft border border-forest/20 text-[0.72rem] font-bold text-forest-deep">Admin</span>
        </span>
      </div>
    </header>
  );
}

// "Go to a page": type part of a page name and pick it. Plain navigation over
// the sidebar's pages, so nothing here can reach a page the sidebar doesn't.
function PageJump() {
  const navigate = useNavigate();
  const [text, setText] = useState('');
  const pages = NAV.filter((n) => n.to);

  const go = (value) => {
    const hit = pages.find((p) => p.label.toLowerCase() === value.trim().toLowerCase());
    if (hit) { navigate(hit.to); setText(''); }
  };

  return (
    <form
      role="search"
      className="relative hidden lg:block"
      onSubmit={(e) => {
        e.preventDefault();
        const q = text.trim().toLowerCase();
        const hit = pages.find((p) => p.label.toLowerCase().includes(q));
        if (q && hit) { navigate(hit.to); setText(''); }
      }}
    >
      <SearchIcon className="absolute left-3.5 top-1/2 -translate-y-1/2 w-[18px] h-[18px] text-forest pointer-events-none" />
      <input
        list="admin-pages"
        aria-label="Go to a page"
        placeholder="Go to a page…"
        value={text}
        onChange={(e) => { setText(e.target.value); go(e.target.value); }}
        className="h-11 w-[12rem] 2xl:w-[14rem] pl-10 pr-4 rounded-full bg-mint-field border-[1.5px] border-line-soft text-[0.9rem] text-ink
                   placeholder:text-muted hover:border-line-strong focus:outline-none focus:border-forest focus:bg-paper focus:ring-[3px] focus:ring-forest/15 transition"
      />
      <datalist id="admin-pages">
        {pages.map((p) => <option key={p.to} value={p.label} />)}
      </datalist>
    </form>
  );
}

function MenuIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M4 6h16M4 12h16M4 18h16" />
    </svg>
  );
}
function CalendarIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M7 3v3m10-3v3M4 9h16M5 5h14a1 1 0 011 1v13a1 1 0 01-1 1H5a1 1 0 01-1-1V6a1 1 0 011-1z" />
    </svg>
  );
}
function ChevronIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2.2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M9 6l6 6-6 6" />
    </svg>
  );
}
function HomeIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 11l9-7 9 7v8a2 2 0 01-2 2h-4v-6H9v6H5a2 2 0 01-2-2v-8z" />
    </svg>
  );
}
function SearchIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M21 21l-4.35-4.35M17 10.5a6.5 6.5 0 11-13 0 6.5 6.5 0 0113 0z" />
    </svg>
  );
}
