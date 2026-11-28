import { useEffect, useState } from 'react';
import { insightsApi } from '../api/insightsApi';
import Badge from '../components/ui/Badge';
import { PageLoader } from '../components/ui/Spinner';
import { BarChart, Bar, XAxis, YAxis, Tooltip, ResponsiveContainer, Cell } from 'recharts';
import toast from 'react-hot-toast';
import ExportButton from '../components/ExportButton';

/**
 * Task & workflow insights (FR10.6).
 *
 * Platform-wide, across every landowner. The figures come from
 * `/admin/insights/tasks`, which is gated to admins on the server — this page is
 * the only surface that shows them.
 */

/** Where each task came from. Agent sources are coloured apart from human ones. */
const SOURCE_COLORS = {
  landowner: '#15803d',
  manager:   '#2563eb',
  calendar:  '#7c3aed',
  satellite: '#dc2626',
  weather:   '#0891b2',
  disease:   '#d97706',
};

const AGENT_SOURCES = ['calendar', 'satellite', 'weather', 'disease'];

export default function TaskInsights() {
  const [data, setData] = useState(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    insightsApi.tasks()
      .then(setData)
      .catch((err) => toast.error(err.message))
      .finally(() => setLoading(false));
  }, []);

  if (loading) return <PageLoader />;
  if (!data) return <p className="text-gray-500">Failed to load task insights.</p>;

  // The SRS's distinguishing claim is that the system creates work on its own
  // (BO-10). This is where that stops being a claim: if it reads 0%, no agent
  // has ever raised a task.
  const agentShare = data.bySource
    .filter((s) => AGENT_SOURCES.includes(s.source))
    .reduce((n, s) => n + s.share, 0);

  return (
    <div className="space-y-6">
      <header className="flex items-start justify-between gap-3">
        <div>
          <h1 className="text-xl font-bold text-gray-900">Task &amp; workflow insights</h1>
          <p className="text-sm text-gray-500 mt-0.5">
            Across every account on the platform.
          </p>
        </div>
        <ExportButton dataset="tasks" label="Export tasks" />
      </header>

      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        <Stat label="Tasks created" value={data.total} />
        <Stat
          label="Completion rate"
          // Null means nothing has been approved yet, which is not 0%.
          value={data.completionRate === null ? '—' : `${data.completionRate}%`}
          hint={`${data.approved} approved`}
          tone={data.completionRate !== null && data.completionRate < 50 ? 'red' : 'green'}
        />
        <Stat
          label="Overdue"
          value={data.overdue}
          hint={`${data.escalated} escalated`}
          tone={data.overdue > 0 ? 'amber' : 'gray'}
        />
        <Stat
          label="Avg. turnaround"
          value={data.avgHoursToApprove === null ? '—' : `${data.avgHoursToApprove}h`}
          hint="creation to approval"
        />
      </div>

      <div className="grid lg:grid-cols-2 gap-6">
        {/* Who raised the work */}
        <Panel
          title="What raised the work"
          subtitle={`${agentShare}% raised automatically`}
        >
          {data.bySource.length === 0 ? (
            <Empty>No tasks yet.</Empty>
          ) : (
            <>
              <ResponsiveContainer width="100%" height={220}>
                <BarChart data={data.bySource} layout="vertical" margin={{ left: 20 }}>
                  <XAxis type="number" hide />
                  <YAxis
                    type="category"
                    dataKey="source"
                    width={80}
                    tick={{ fontSize: 12 }}
                    axisLine={false}
                    tickLine={false}
                  />
                  <Tooltip
                    formatter={(v, _n, p) => [`${v} tasks (${p.payload.share}%)`, 'Raised']}
                  />
                  <Bar dataKey="total" radius={[0, 4, 4, 0]}>
                    {data.bySource.map((s) => (
                      <Cell key={s.source} fill={SOURCE_COLORS[s.source] ?? '#6b7280'} />
                    ))}
                  </Bar>
                </BarChart>
              </ResponsiveContainer>

              {agentShare === 0 && (
                <p className="text-xs text-amber-700 bg-amber-50 border border-amber-200 rounded-lg px-3 py-2 mt-2">
                  No tasks have been raised automatically. The satellite, weather and
                  calendar agents create work without a landowner asking — a zero here
                  means none of them has fired yet.
                </p>
              )}
            </>
          )}
        </Panel>

        {/* Bottlenecks */}
        <Panel
          title="Most delayed"
          subtitle="Grouped by title — only where the same wording recurs"
        >
          {data.mostDelayed.length === 0 ? (
            <Empty>
              Nothing recurring yet. Tasks are free text, so this only groups where
              the same title is used more than once.
            </Empty>
          ) : (
            <table className="w-full text-sm">
              <thead>
                <tr className="text-left text-xs uppercase tracking-wide text-gray-400">
                  <th className="pb-2 font-medium">Task</th>
                  <th className="pb-2 font-medium text-right">Raised</th>
                  <th className="pb-2 font-medium text-right">Escalated</th>
                  <th className="pb-2 font-medium text-right">Avg</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-gray-100">
                {data.mostDelayed.map((d) => (
                  <tr key={d.title}>
                    <td className="py-2.5 text-gray-800 capitalize">{d.title}</td>
                    <td className="py-2.5 text-right text-gray-500">{d.total}</td>
                    <td className="py-2.5 text-right">
                      {d.escalated > 0 ? (
                        <Badge variant="red">{d.escalated}</Badge>
                      ) : (
                        <span className="text-gray-400">—</span>
                      )}
                    </td>
                    <td className="py-2.5 text-right text-gray-500">
                      {d.avgHours === null ? '—' : `${d.avgHours}h`}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </Panel>
      </div>
    </div>
  );
}

function Stat({ label, value, hint, tone = 'gray' }) {
  const tones = {
    green: 'text-green-700',
    red:   'text-red-600',
    amber: 'text-amber-700',
    gray:  'text-gray-900',
  };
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
