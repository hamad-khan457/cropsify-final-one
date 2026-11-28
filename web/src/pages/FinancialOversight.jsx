import { useEffect, useState } from 'react';
import { insightsApi } from '../api/insightsApi';
import Badge from '../components/ui/Badge';
import { PageLoader } from '../components/ui/Spinner';
import { PieChart, Pie, Cell, Tooltip, ResponsiveContainer, Legend } from 'recharts';
import { format } from 'date-fns';
import toast from 'react-hot-toast';
import ExportButton from '../components/ExportButton';

/**
 * Financial oversight (FR10.7).
 *
 * Spending across every landowner account, the budgets closest to their limit,
 * and the claims the server flagged. Read-only by design: the panel oversees,
 * it does not approve or reject on a landowner's behalf. Approval is theirs —
 * an admin quietly approving an expense would break the whole accountability
 * story the product rests on.
 */

const CATEGORY_COLORS = {
  fertiliser: '#15803d', pesticide: '#dc2626', seed: '#ca8a04',
  labour:     '#2563eb', irrigation: '#0891b2', machinery: '#7c3aed',
  transport:  '#d97706', other: '#6b7280',
};

const pkr = (n) => `PKR ${Math.round(n).toLocaleString()}`;

export default function FinancialOversight() {
  const [data, setData] = useState(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    insightsApi.finance()
      .then(setData)
      .catch((err) => toast.error(err.message))
      .finally(() => setLoading(false));
  }, []);

  if (loading) return <PageLoader />;
  if (!data) return <p className="text-gray-500">Failed to load financial oversight.</p>;

  const pie = data.byCategory
    .filter((c) => c.amountPkr > 0)
    .map((c) => ({ name: c.category, value: c.amountPkr, pct: c.pct }));

  return (
    <div className="space-y-6">
      <header className="flex items-start justify-between">
        <div>
          <h1 className="text-xl font-bold text-gray-900">Financial oversight</h1>
          <p className="text-sm text-gray-500 mt-0.5">
            Across every account. Read-only — approval stays with the landowner.
          </p>
        </div>
        <ExportButton dataset="finance" label="Export expenses" />
      </header>

      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        <Stat label="Approved" value={pkr(data.approvedPkr)} hint={`${data.totalClaims} claims`} />
        <Stat label="Awaiting review" value={pkr(data.pendingPkr)} tone="amber" />
        <Stat
          label="Rejection rate"
          // Null means nothing has been reviewed yet, which is not 0%.
          value={data.rejectionRate === null ? '—' : `${data.rejectionRate}%`}
          hint={pkr(data.rejectedPkr)}
        />
        <Stat
          label="Flagged claims"
          value={data.flaggedCount}
          hint="possible duplicates"
          tone={data.flaggedCount > 0 ? 'red' : 'gray'}
        />
      </div>

      <div className="grid lg:grid-cols-2 gap-6">
        <Panel title="Approved spend by category">
          {pie.length === 0 ? (
            <Empty>Nothing approved yet.</Empty>
          ) : (
            <ResponsiveContainer width="100%" height={260}>
              <PieChart>
                <Pie data={pie} dataKey="value" nameKey="name" innerRadius={55} outerRadius={90}>
                  {pie.map((c) => (
                    <Cell key={c.name} fill={CATEGORY_COLORS[c.name] ?? '#6b7280'} />
                  ))}
                </Pie>
                <Tooltip formatter={(v, n) => [pkr(v), n]} />
                <Legend />
              </PieChart>
            </ResponsiveContainer>
          )}
        </Panel>

        {/* Budgets nearest their limit. Ordered by utilisation so the ones about
            to overspend are at the top rather than buried. */}
        <Panel title="Budget pressure" subtitle="Highest utilisation first">
          {data.budgets.length === 0 ? (
            <Empty>No budgets allocated yet.</Empty>
          ) : (
            <div className="space-y-3 max-h-[260px] overflow-y-auto pr-1">
              {data.budgets.map((b) => (
                <div key={b.id}>
                  <div className="flex items-baseline justify-between text-sm">
                    <span className="text-gray-800 truncate">
                      {b.parcelName}
                      <span className="text-gray-400 text-xs ml-1.5">{b.ownerName}</span>
                    </span>
                    <span className={b.overThreshold ? 'text-red-600 font-semibold' : 'text-gray-500'}>
                      {b.utilisationPct === null ? '—' : `${b.utilisationPct}%`}
                    </span>
                  </div>
                  <div className="h-1.5 bg-gray-100 rounded-full mt-1.5 overflow-hidden">
                    <div
                      className={`h-full rounded-full ${b.overThreshold ? 'bg-red-500' : 'bg-primary-600'}`}
                      style={{ width: `${Math.min(100, b.utilisationPct ?? 0)}%` }}
                    />
                  </div>
                  <p className="text-xs text-gray-400 mt-1">
                    {pkr(b.spentPkr)} of {pkr(b.amountPkr)} · {b.season}
                  </p>
                </div>
              ))}
            </div>
          )}
        </Panel>
      </div>

      {/* FR10.7's "unusual spending anomalies".
          Two narrow rules — a duplicate the submission check already caught, or a
          claim far above what that category normally costs. Narrow on purpose: a
          list that cries wolf teaches an admin to scroll past it. */}
      <Panel
        title="Flagged for attention"
        subtitle="Possible duplicates, and claims well above the usual for their category"
      >
        {data.anomalies.length === 0 ? (
          <Empty>Nothing unusual.</Empty>
        ) : (
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-xs uppercase tracking-wide text-gray-400">
                <th className="pb-2 font-medium">Claim</th>
                <th className="pb-2 font-medium">Farm</th>
                <th className="pb-2 font-medium text-right">Amount</th>
                <th className="pb-2 font-medium">Why</th>
                <th className="pb-2 font-medium">Status</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100">
              {data.anomalies.map((a) => (
                <tr key={a.id}>
                  <td className="py-2.5 max-w-xs">
                    <p className="text-gray-800 truncate">{a.description}</p>
                    <p className="text-xs text-gray-400 capitalize">
                      {a.category}
                      {a.submittedByName && ` · ${a.submittedByName}`}
                      {a.submittedAt && ` · ${format(new Date(a.submittedAt), 'd MMM')}`}
                    </p>
                  </td>
                  <td className="py-2.5">
                    <p className="text-gray-700">{a.parcelName}</p>
                    <p className="text-xs text-gray-400">{a.ownerName}</p>
                  </td>
                  <td className="py-2.5 text-right font-medium text-gray-900">
                    {pkr(a.amountPkr)}
                    {/* The comparison that made it unusual, so the admin can
                        judge it rather than take the flag on faith. */}
                    {a.reason !== 'possible duplicate' && a.categoryMeanPkr !== null && (
                      <p className="text-xs text-gray-400 font-normal">
                        usual {pkr(a.categoryMeanPkr)}
                      </p>
                    )}
                  </td>
                  <td className="py-2.5">
                    <Badge variant={a.reason === 'possible duplicate' ? 'amber' : 'red'}>
                      {a.reason}
                    </Badge>
                  </td>
                  <td className="py-2.5">
                    <Badge variant={statusVariant(a.status)}>{a.status}</Badge>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Panel>
    </div>
  );
}

function statusVariant(status) {
  return { approved: 'green', rejected: 'red', pending: 'yellow' }[status] ?? 'gray';
}

function Stat({ label, value, hint, tone = 'gray' }) {
  const tones = { green: 'text-green-700', red: 'text-red-600',
                  amber: 'text-amber-700', gray: 'text-gray-900' };
  return (
    <div className="bg-white rounded-xl border border-gray-200 p-4">
      <p className="text-xs uppercase tracking-wide text-gray-400">{label}</p>
      <p className={`text-2xl font-bold mt-1 ${tones[tone]}`}>{value}</p>
      {hint && <p className="text-xs text-gray-400 mt-0.5">{hint}</p>}
    </div>
  );
}

function Panel({ title, subtitle, children }) {
  return (
    <div className="bg-white rounded-xl border border-gray-200 p-5">
      <div className="mb-4">
        <h2 className="font-semibold text-gray-900">{title}</h2>
        {subtitle && <p className="text-xs text-gray-400 mt-0.5">{subtitle}</p>}
      </div>
      {children}
    </div>
  );
}

function Empty({ children }) {
  return <p className="text-sm text-gray-400 py-8 text-center">{children}</p>;
}
