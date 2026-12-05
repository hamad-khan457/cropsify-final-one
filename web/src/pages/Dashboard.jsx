import { useEffect, useState } from 'react';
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
      <PageHeader title="Dashboard">
        <ExportButton dataset="kpis" label="Export KPIs" />
        <ExportButton dataset="users" label="Export users" className="btn-primary" />
      </PageHeader>

      <StatStrip
        items={[
          { label: 'Total users',   value: stats.total },
          { label: 'Active',        value: stats.active },
          { label: 'Inactive',      value: stats.inactive, tone: 'clay' },
          { label: 'New this week', value: stats.new_this_week },
        ]}
      />

      <div className="grid grid-cols-1 xl:grid-cols-3 gap-8 items-start">
        {/* FR10.2 — what the scheduler actually did, beside the user counts. */}
        <div className="xl:col-span-2">
          <SystemHealth />
        </div>

        <div className="flex flex-col gap-8">
          <section className="card p-6">
            <p className="kicker">Accounts</p>
            <h2 className="mt-1.5 font-serif text-[1.2rem] leading-tight">Users by role</h2>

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

function RoleRow({ label, value, pct, swatch, muted = false, last = false }) {
  return (
    <div className={`grid grid-cols-[14px_1fr_auto_56px] items-center gap-3 py-3 text-sm ${last ? '' : 'border-b border-line-soft'}`}>
      {swatch}
      <span className={muted ? 'text-muted' : ''}>{label}</span>
      <span className="font-figure tabular-nums text-[1.05rem]">{value.toLocaleString()}</span>
      <span className="text-right text-xs text-muted">{pct}%</span>
    </div>
  );
}
