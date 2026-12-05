import { useEffect, useState } from 'react';
import { insightsApi } from '../api/insightsApi';
import Badge from '../components/ui/Badge';
import { PageLoader } from '../components/ui/Spinner';
import { PieChart, Pie, Cell, Tooltip, ResponsiveContainer } from 'recharts';
import { format } from 'date-fns';
import toast from 'react-hot-toast';
import ExportButton from '../components/ExportButton';
import PageHeader from '../components/ui/PageHeader';
import StatStrip from '../components/ui/StatStrip';
import Panel from '../components/ui/Panel';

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
  // Checked with the dataviz palette validator on white (adjacent pairs in
  // this order); "other" is the grey fold. Each slice is named in the legend.
  fertiliser: '#1E7A45', pesticide: '#C0442C', seed: '#8A62B8',
  labour:     '#C27C0E', irrigation: '#00909A', machinery: '#8E5A1C',
  transport:  '#2A68B0', other: '#8A918B',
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
    <div className="flex flex-col gap-10">
      <PageHeader
        title="Financial oversight"
        description="Across every account. Read-only — approval stays with the landowner."
      >
        <ExportButton dataset="finance" label="Export expenses" />
      </PageHeader>

      <StatStrip
        items={[
          { label: 'Approved', value: pkr(data.approvedPkr), hint: `${data.totalClaims} claims` },
          { label: 'Awaiting review', value: pkr(data.pendingPkr), tone: data.pendingPkr > 0 ? 'ochre' : undefined },
          {
            label: 'Rejection rate',
            // Null means nothing has been reviewed yet, which is not 0%.
            value: data.rejectionRate === null ? '—' : `${data.rejectionRate}%`,
            hint: pkr(data.rejectedPkr),
          },
          {
            label: 'Flagged claims',
            value: data.flaggedCount,
            hint: 'possible duplicates',
            tone: data.flaggedCount > 0 ? 'clay' : undefined,
          },
        ]}
      />

      <div className="grid grid-cols-1 xl:grid-cols-2 gap-8 items-start">
        <Panel eyebrow="Spending" title="Approved spend by category">
          {pie.length === 0 ? (
            <Empty>Nothing approved yet.</Empty>
          ) : (
            <div className="grid sm:grid-cols-[220px_1fr] gap-6 items-center">
              <ResponsiveContainer width="100%" height={220}>
                <PieChart>
                  <Pie data={pie} dataKey="value" nameKey="name" innerRadius={62} outerRadius={100} stroke="#FFFFFF" strokeWidth={2}>
                    {pie.map((c) => (
                      <Cell key={c.name} fill={CATEGORY_COLORS[c.name] ?? '#8A918B'} />
                    ))}
                  </Pie>
                  <Tooltip formatter={(v, n) => [pkr(v), n]} />
                </PieChart>
              </ResponsiveContainer>
              <div className="border-t border-line-soft">
                {pie.map((c) => (
                  <div key={c.name} className="flex items-center gap-3 py-3 border-b border-line-soft text-sm">
                    <span className="w-2.5 h-2.5 shrink-0 rounded-full" style={{ background: CATEGORY_COLORS[c.name] ?? '#8A918B' }} />
                    <span className="flex-1 capitalize">{c.name}</span>
                    <span className="font-figure tabular-nums text-base whitespace-nowrap">{pkr(c.value)}</span>
                    <span className="w-12 shrink-0 text-right text-xs text-muted">{c.pct}%</span>
                  </div>
                ))}
              </div>
            </div>
          )}
        </Panel>

        {/* Budgets nearest their limit. Ordered by utilisation so the ones about
            to overspend are at the top rather than buried. */}
        <Panel eyebrow="Budgets" title="Budget pressure" subtitle="Highest utilisation first">
          {data.budgets.length === 0 ? (
            <Empty>No budgets allocated yet.</Empty>
          ) : (
            <div className="flex flex-col gap-5">
              {data.budgets.map((b) => (
                <div key={b.id}>
                  <div className="flex items-baseline justify-between gap-3 text-sm">
                    <span className="truncate">
                      <span className="font-medium">{b.parcelName}</span>
                      <span className="text-muted text-xs ml-2">{b.ownerName}</span>
                    </span>
                    <span className={`font-figure tabular-nums text-base ${b.overThreshold ? 'text-clay' : 'text-ink'}`}>
                      {b.utilisationPct === null ? '—' : `${b.utilisationPct}%`}
                    </span>
                  </div>
                  <div className="h-1.5 bg-line-soft rounded-full mt-2 overflow-hidden">
                    <div
                      className={`h-full rounded-full ${b.overThreshold ? 'bg-clay' : 'bg-sage'}`}
                      style={{ width: `${Math.min(100, b.utilisationPct ?? 0)}%` }}
                    />
                  </div>
                  <p className="text-xs text-muted mt-1.5">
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
        eyebrow="Anomalies"
        title="Flagged for attention"
        subtitle="Possible duplicates, and claims well above the usual for their category"
        flush
      >
        {data.anomalies.length === 0 ? (
          <Empty>Nothing unusual.</Empty>
        ) : (
          <table className="w-full text-[1rem]">
            <thead>
              <tr className="border-b border-line">
                <th className="th pl-6">Claim</th>
                <th className="th">Farm</th>
                <th className="th text-right">Amount</th>
                <th className="th">Why</th>
                <th className="th pr-6">Status</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-line-soft">
              {data.anomalies.map((a) => (
                <tr key={a.id}>
                  <td className="py-3 pl-6 pr-3 max-w-xs">
                    <p className="truncate">{a.description}</p>
                    <p className="text-xs text-muted capitalize">
                      {a.category}
                      {a.submittedByName && ` · ${a.submittedByName}`}
                      {a.submittedAt && ` · ${format(new Date(a.submittedAt), 'd MMM')}`}
                    </p>
                  </td>
                  <td className="py-3 px-3">
                    <p>{a.parcelName}</p>
                    <p className="text-xs text-muted">{a.ownerName}</p>
                  </td>
                  <td className="py-3 px-3 text-right font-medium font-data tabular-nums">
                    {pkr(a.amountPkr)}
                    {/* The comparison that made it unusual, so the admin can
                        judge it rather than take the flag on faith. */}
                    {a.reason !== 'possible duplicate' && a.categoryMeanPkr !== null && (
                      <p className="text-xs text-muted font-normal">
                        usual {pkr(a.categoryMeanPkr)}
                      </p>
                    )}
                  </td>
                  <td className="py-3 px-3">
                    <Badge variant={a.reason === 'possible duplicate' ? 'amber' : 'red'}>
                      {a.reason}
                    </Badge>
                  </td>
                  <td className="py-3 pl-3 pr-6">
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

function Empty({ children }) {
  return <p className="text-sm text-muted py-10 px-6 text-center">{children}</p>;
}
