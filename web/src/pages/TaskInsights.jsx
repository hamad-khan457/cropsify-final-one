import { useEffect, useState } from 'react';
import { insightsApi } from '../api/insightsApi';
import Badge from '../components/ui/Badge';
import { PageLoader } from '../components/ui/Spinner';
import { BarChart, Bar, XAxis, YAxis, Tooltip, ResponsiveContainer, Cell } from 'recharts';
import toast from 'react-hot-toast';
import ExportButton from '../components/ExportButton';
import PageHeader from '../components/ui/PageHeader';
import StatStrip from '../components/ui/StatStrip';
import Panel from '../components/ui/Panel';

/**
 * Task & workflow insights (FR10.6).
 *
 * Platform-wide, across every landowner. The figures come from
 * `/admin/insights/tasks`, which is gated to admins on the server — this page is
 * the only surface that shows them.
 */

/** Where each task came from. Agent sources are coloured apart from human ones. */
const SOURCE_COLORS = {
  // Checked with the dataviz palette validator on white (adjacent pairs in
  // this order); every bar is also named on the axis and in the list below.
  landowner: '#1E7A45',
  manager:   '#2A68B0',
  calendar:  '#C27C0E',
  satellite: '#8A62B8',
  weather:   '#00909A',
  disease:   '#C0442C',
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
    <div className="flex flex-col gap-10">
      <PageHeader
        title="Task & workflow insights"
        description="Across every account on the platform."
      >
        <ExportButton dataset="tasks" label="Export tasks" />
      </PageHeader>

      <StatStrip
        items={[
          { label: 'Tasks created', value: data.total },
          {
            label: 'Completion rate',
            // Null means nothing has been approved yet, which is not 0%.
            value: data.completionRate === null ? '—' : `${data.completionRate}%`,
            hint: `${data.approved} approved`,
            tone: data.completionRate !== null && data.completionRate < 50 ? 'clay' : 'sage',
          },
          {
            label: 'Overdue',
            value: data.overdue,
            hint: `${data.escalated} escalated`,
            tone: data.overdue > 0 ? 'ochre' : undefined,
          },
          {
            label: 'Avg. turnaround',
            value: data.avgHoursToApprove === null ? '—' : `${data.avgHoursToApprove}h`,
            hint: 'creation to approval',
          },
        ]}
      />

      <div className="grid grid-cols-1 xl:grid-cols-5 gap-8 items-start">
        {/* Who raised the work */}
        <Panel
          className="xl:col-span-2"
          eyebrow="Sources"
          title="What raised the work"
          subtitle={`${agentShare}% raised automatically`}
        >
          {data.bySource.length === 0 ? (
            <Empty>No tasks yet.</Empty>
          ) : (
            <>
              <ResponsiveContainer width="100%" height={Math.max(160, data.bySource.length * 52)}>
                <BarChart data={data.bySource} layout="vertical" margin={{ left: 8, right: 24 }}>
                  <XAxis type="number" hide />
                  <YAxis
                    type="category"
                    dataKey="source"
                    width={90}
                    tick={{ fontSize: 13, fill: '#5B6B60', style: { textTransform: 'capitalize' } }}
                    axisLine={false}
                    tickLine={false}
                  />
                  <Tooltip
                    cursor={{ fill: 'rgba(30,107,63,0.06)' }}
                    formatter={(v, _n, p) => [`${v} tasks (${p.payload.share}%)`, 'Raised']}
                  />
                  <Bar dataKey="total" barSize={22} radius={[0, 6, 6, 0]}>
                    {data.bySource.map((s) => (
                      <Cell key={s.source} fill={SOURCE_COLORS[s.source] ?? '#8A918B'} />
                    ))}
                  </Bar>
                </BarChart>
              </ResponsiveContainer>

              <div className="mt-4 border-t border-line-soft">
                {data.bySource.map((s) => (
                  <div key={s.source} className="flex items-center gap-3 py-2.5 border-b border-line-soft text-sm">
                    <span className="w-2.5 h-2.5 rounded-full" style={{ background: SOURCE_COLORS[s.source] ?? '#8A918B' }} />
                    <span className="flex-1 capitalize">{s.source}</span>
                    <span className="font-figure tabular-nums text-base">{s.total}</span>
                    <span className="w-12 text-right text-xs text-muted">{s.share}%</span>
                  </div>
                ))}
              </div>

              {agentShare === 0 && (
                <p className="mt-4 text-xs text-ochre bg-ochre-soft border border-ochre/30 rounded px-3 py-2">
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
          className="xl:col-span-3"
          eyebrow="Bottlenecks"
          title="Most delayed"
          subtitle="Grouped by title — only where the same wording recurs"
          flush
        >
          {data.mostDelayed.length === 0 ? (
            <Empty>
              Nothing recurring yet. Tasks are free text, so this only groups where
              the same title is used more than once.
            </Empty>
          ) : (
            <table className="w-full text-[1rem]">
              <thead>
                <tr className="border-b border-line">
                  <th className="th pl-6">Task</th>
                  <th className="th text-right">Raised</th>
                  <th className="th text-right">Escalated</th>
                  <th className="th text-right pr-6">Avg</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line-soft">
                {data.mostDelayed.map((d) => (
                  <tr key={d.title}>
                    <td className="py-3 pl-6 pr-3 capitalize">{d.title}</td>
                    <td className="py-3 px-3 text-right text-muted">{d.total}</td>
                    <td className="py-3 px-3 text-right">
                      {d.escalated > 0 ? (
                        <Badge variant="red">{d.escalated}</Badge>
                      ) : (
                        <span className="text-gray-400">—</span>
                      )}
                    </td>
                    <td className="py-3 pl-3 pr-6 text-right text-muted">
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

function Empty({ children }) {
  return <p className="text-sm text-muted py-10 px-6 text-center">{children}</p>;
}
