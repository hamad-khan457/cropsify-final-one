import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { format } from 'date-fns';
import { useAuth } from '../context/AuthContext';
import { adminApi } from '../api/adminApi';
import { PageLoader } from '../components/ui/Spinner';
import SystemHealth from '../components/SystemHealth';
import ExportButton from '../components/ExportButton';
import PageHeader from '../components/ui/PageHeader';
import StatStrip from '../components/ui/StatStrip';
import { ROLE_TONE } from '../components/ui/Badge';

export default function Dashboard() {
  const [stats,   setStats]   = useState(null);
  const [loading, setLoading] = useState(true);
  const { user } = useAuth();

  useEffect(() => {
    adminApi.getStats()
      .then(setStats)
      .finally(() => setLoading(false));
  }, []);

  if (loading) return <PageLoader />;
  if (!stats)  return <p className="text-muted">Failed to load stats.</p>;

  const total = Number(stats.total);
  const share = (value) => (total > 0 ? Math.round((Number(value) / total) * 100) : 0);

  const roles = [
    { label: 'Landowners', value: Number(stats.landowners), tone: ROLE_TONE.landowner },
    { label: 'Managers',   value: Number(stats.managers),   tone: ROLE_TONE.manager },
    { label: 'Workers',    value: Number(stats.workers),    tone: ROLE_TONE.worker },
    { label: 'Admins',     value: Number(stats.admins),     tone: ROLE_TONE.admin },
  ];
  const hasRoles = roles.some((r) => r.value > 0);

  return (
    <div className="flex flex-col gap-10">
      <PageHeader
        eyebrow={`Dashboard · ${format(new Date(), 'EEE, d MMM')}`}
        title={`${greeting()}, ${user?.full_name?.split(' ')[0] ?? 'Admin'}`}
        description={`${Number(stats.active).toLocaleString()} active accounts across Cropsify, and ${Number(stats.new_this_week).toLocaleString()} joined this week.`}
        footer={
          <div className="flex flex-wrap gap-2.5">
            {QUICK.map(({ to, label, icon: Icon }) => (
              <Link key={to} to={to}
                    className="inline-flex items-center gap-2 h-10 pl-1.5 pr-4 rounded-full bg-white/10 border border-white/20 text-[0.94rem] font-semibold text-white hover:bg-white/20 hover:border-white/40 transition">
                <span className="inline-flex items-center justify-center w-7 h-7 rounded-full bg-paper text-forest-deep"><Icon className="w-4 h-4" /></span>
                {label}
              </Link>
            ))}
          </div>
        }
      >
        <ExportButton dataset="kpis" label="Export KPIs" />
        <ExportButton dataset="users" label="Export users" className="btn-primary" />
      </PageHeader>

      <StatStrip
        items={[
          { label: 'Total users',   value: stats.total,         icon: UsersIcon },
          { label: 'Active',        value: stats.active,        icon: CheckIcon, tone: 'sage' },
          { label: 'Inactive',      value: stats.inactive,      icon: PauseIcon, tone: 'clay' },
          { label: 'New this week', value: stats.new_this_week, icon: PlusIcon,  tone: 'ochre' },
        ]}
      />

      <div className="grid grid-cols-1 min-[1400px]:grid-cols-3 gap-8 items-start">
        {/* FR10.2 — what the scheduler actually did, beside the user counts. */}
        <div className="min-[1400px]:col-span-2">
          <SystemHealth />
        </div>

        <div className="flex flex-col gap-8">
          <section className="card p-6">
            <div className="heading-pill">
              <span className="heading-pill-icon"><PieIcon className="w-5 h-5" /></span>
              <h2 className="heading-pill-text">Users by role</h2>
            </div>

            {hasRoles ? (
              <div
                role="img"
                aria-label={`Share of users by role: ${roles.map((r) => `${r.label} ${share(r.value)}%`).join(', ')}`}
                className="mt-[22px] flex h-3.5 gap-0.5 rounded-full overflow-hidden"
              >
                {roles.filter((r) => r.value > 0).map((r) => (
                  <span key={r.label} className={r.tone.swatch} style={{ flexGrow: r.value, flexBasis: 0 }} />
                ))}
              </div>
            ) : (
              <p className="mt-[22px] text-sm text-muted">No data yet</p>
            )}

            <div className="mt-5 border-t border-line-soft">
              {roles.map((r) => (
                <RoleRow key={r.label} label={r.label} value={r.value} pct={share(r.value)}
                  swatch={<span className={`w-2.5 h-2.5 rounded-full ${r.tone.swatch}`} />} />
              ))}
              <RoleRow label="Unverified" value={Number(stats.unverified)} pct={share(stats.unverified)} muted last
                swatch={<span className="w-[9px] h-[9px] rounded-full border border-gray-400" />} />
            </div>
          </section>

        </div>
      </div>
    </div>
  );
}

// Morning until noon, afternoon until five, evening after.
function greeting() {
  const h = new Date().getHours();
  return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening';
}

// Shortcuts in the welcome banner to the pages an admin opens most.
const QUICK = [
  { to: '/users',     label: 'Manage users',   icon: UsersIcon },
  { to: '/support',   label: 'Support tickets', icon: HelpIcon },
  { to: '/audit-log', label: 'Audit log',      icon: HistoryIcon },
  { to: '/settings',  label: 'Settings',       icon: CogIcon },
];

function RoleRow({ label, value, pct, swatch, muted = false, last = false }) {
  return (
    <div className={`grid grid-cols-[14px_1fr_auto_64px] items-center gap-3 py-3.5 text-[1rem] ${last ? '' : 'border-b border-line-soft'}`}>
      {swatch}
      <span className={muted ? 'text-muted' : 'font-medium'}>{label}</span>
      <span className="font-figure tabular-nums text-[1.2rem]">{value.toLocaleString()}</span>
      <span className="justify-self-end px-2 py-0.5 rounded-full bg-sage-soft border border-forest/20 text-[0.92rem] font-bold text-forest-deep tabular-nums">{pct}%</span>
    </div>
  );
}

// ── Icons ─────────────────────────────────────────────────────────────────────
const stroke = { fill: 'none', viewBox: '0 0 24 24', stroke: 'currentColor', strokeWidth: 2, strokeLinecap: 'round', strokeLinejoin: 'round' };
function UsersIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M17 20h5v-2a3 3 0 00-5.36-1.86M17 20H7m10 0v-2c0-.77-.23-1.48-.63-2.07M7 20H2v-2a3 3 0 015.36-1.86M7 20v-2c0-.77.23-1.48.63-2.07m0 0A5 5 0 0112 11a5 5 0 014.37 2.57M15 7a3 3 0 11-6 0 3 3 0 016 0z" /></svg>;
}
function CheckIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M9 12.75L11.25 15 15 9.75M21 12a9 9 0 11-18 0 9 9 0 0118 0z" /></svg>;
}
function PauseIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M14.25 9v6m-4.5 0V9M21 12a9 9 0 11-18 0 9 9 0 0118 0z" /></svg>;
}
function PlusIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M18 7.5v3m0 0v3m0-3h3m-3 0h-3M12.75 6.38a3.38 3.38 0 11-6.75 0 3.38 3.38 0 016.75 0zM3 19.24a6.38 6.38 0 0112.75 0A12.3 12.3 0 019.37 21 12.3 12.3 0 013 19.24z" /></svg>;
}
function PieIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M10.5 6a7.5 7.5 0 107.5 7.5h-7.5V6z" /><path d="M13.5 10.5H21A7.5 7.5 0 0013.5 3v7.5z" /></svg>;
}
function HelpIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M8.23 9c.55-1.17 2.03-2 3.77-2 2.21 0 4 1.34 4 3 0 1.4-1.28 2.58-3 2.9-.55.11-1 .55-1 1.1m0 3h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" /></svg>;
}
function HistoryIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M3 12a9 9 0 109-9 9.75 9.75 0 00-6.74 2.74L3 8m0-5v5h5m4-1v5l4 2" /></svg>;
}
function CogIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M10.3 4.3c.4-1.7 2.9-1.7 3.4 0a1.7 1.7 0 002.6 1.1c1.5-.9 3.3.8 2.4 2.4a1.7 1.7 0 001 2.5c1.8.5 1.8 2.9 0 3.4a1.7 1.7 0 00-1 2.6c.9 1.5-.9 3.3-2.4 2.4a1.7 1.7 0 00-2.6 1c-.5 1.8-2.9 1.8-3.4 0a1.7 1.7 0 00-2.5-1c-1.6.9-3.3-.9-2.4-2.4a1.7 1.7 0 00-1.1-2.6c-1.7-.5-1.7-2.9 0-3.4a1.7 1.7 0 001.1-2.5c-.9-1.6.8-3.3 2.4-2.4 1 .6 2.3.1 2.5-1.1z" /><path d="M15 12a3 3 0 11-6 0 3 3 0 016 0z" /></svg>;
}
