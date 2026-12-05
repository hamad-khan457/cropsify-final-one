import { useCallback, useEffect, useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { format } from 'date-fns';
import { adminApi } from '../api/adminApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import PageHeader from '../components/ui/PageHeader';
import Panel from '../components/ui/Panel';
import StatStrip from '../components/ui/StatStrip';
import { PageLoader } from '../components/ui/Spinner';

const LIMIT = 50;
const when = (d) => (d ? format(new Date(d), 'd MMM yyyy, HH:mm:ss') : '—');
const errorOf = (err) => err.response?.data?.errors?.[0]?.message || err.response?.data?.message || err.message;

const TRIGGER = {
  daily_review: 'Daily review',
  stage_change: 'Stage change',
  weather_alert: 'Weather alert',
  heavy_rain: 'Heavy rain',
  satellite_stress: 'Satellite stress',
  task_overdue: 'Task overdue',
  budget_threshold: 'Budget threshold',
  manual: 'Run now',
};

const RUN_STATUS = {
  queued: ['Queued', 'gray'], running: ['Running', 'blue'], done: ['Done', 'green'],
  failed: ['Failed', 'red'], skipped: ['Skipped', 'gray'],
};

const ACTION_STATUS = {
  done: ['Done', 'green'], shadow: ['Shadow', 'blue'], awaiting_approval: ['Awaiting approval', 'amber'],
  approved: ['Approved', 'green'], rejected: ['Rejected', 'red'], expired: ['Expired', 'gray'],
  failed: ['Failed', 'red'], refused: ['Refused', 'gray'],
};

const VERDICT = { auto: ['Alone', 'green'], approval: ['Landowner approves', 'amber'], refused: ['Refused', 'gray'] };

// The values each simulated trigger takes, with the demo's defaults.
const SIM_FIELDS = {
  heavy_rain: [['rain_mm', 'Rain yesterday (mm)', 18], ['threshold_mm', 'Threshold (mm)', 10]],
  weather_alert: [['event', 'Event', 'heatwave'], ['severity', 'Severity', 'warning'], ['date', 'Date', ''], ['max_c', 'Max °C', 43]],
  satellite_stress: [['area_ha', 'Area (ha)', 0.4], ['ndvi', 'NDVI', 0.31], ['cause', 'Likely cause', 'water stress']],
  task_overdue: [['days', 'Days overdue', 2]],
  budget_threshold: [['pct', 'Spent %', 85], ['alert_pct', 'Alert at %', 80]],
  stage_change: [['from', 'From stage', 'development'], ['to', 'To stage', 'mid-season']],
  daily_review: [],
  manual: [],
};

function Status({ map, value }) {
  const [label, variant] = map[value] || [value, 'gray'];
  return <Badge variant={variant} dot>{label}</Badge>;
}

/**
 * The AI farm agent's runs (docs/AGENT-PLAN.md): what woke it, what it read,
 * what it did alone, what it asked the landowner and what the policy refused,
 * every step recorded. "Simulate trigger" queues a run marked simulated, for
 * testing and the demo; in shadow mode it changes nothing on the farm.
 */
export default function AgentRuns() {
  const [status, setStatus] = useState('');
  const [parcelId, setParcelId] = useState('');
  const [data, setData] = useState(null);
  const [loading, setLoading] = useState(true);
  const [openId, setOpenId] = useState(null);
  const [simOpen, setSimOpen] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      setData(await adminApi.getAgentRuns({ status: status || undefined, parcelId: parcelId || undefined, limit: LIMIT }));
    } catch (err) {
      toast.error(errorOf(err));
    } finally {
      setLoading(false);
    }
  }, [status, parcelId]);

  useEffect(() => { load(); }, [load]);

  // Refresh while something is waiting or running, so a simulated run is seen to finish.
  const busy = data?.runs?.some((r) => r.status === 'queued' || r.status === 'running');
  useEffect(() => {
    if (!busy) return undefined;
    const t = setInterval(load, 5000);
    return () => clearInterval(t);
  }, [busy, load]);

  const runs = data?.runs ?? [];
  const parcels = useMemo(() => {
    const seen = new Map();
    for (const r of runs) if (!seen.has(r.parcelId)) seen.set(r.parcelId, r.parcelName);
    return [...seen];
  }, [runs]);

  const totals = runs.reduce((t, r) => ({
    auto: t.auto + (r.actions?.auto || 0),
    approval: t.approval + (r.actions?.approval || 0),
    refused: t.refused + (r.actions?.refused || 0),
    failed: t.failed + (r.status === 'failed' ? 1 : 0),
  }), { auto: 0, approval: 0, refused: 0, failed: 0 });

  return (
    <div className="flex flex-col gap-10">
      <PageHeader
        title="AI farm agent"
        description={(
          <>
            One agent woken by the daily review, a stage change, weather, rain, satellite stress, an overdue task, the
            budget or <b className="text-ink font-semibold">Run now</b>. It reads the parcel&apos;s tasks, weather,
            satellite, budget and crop plan, then acts through a policy in code: alone, with the landowner&apos;s
            approval, or not at all. Every step is recorded here.
          </>
        )}
      >
        <button className="btn-primary" onClick={() => setSimOpen(true)} disabled={data && !data.enabled}>Simulate trigger</button>
      </PageHeader>

      {data && (
        <StatStrip
          items={[
            { label: 'Agent', value: data.enabled ? (data.live ? 'Live' : 'Shadow') : 'Off',
              tone: data.enabled ? (data.live ? 'sage' : 'ochre') : 'clay',
              hint: data.enabled ? (data.live ? 'It changes tasks and sends notices' : 'It records what it would do, and changes nothing')
                : 'Turn it on in System settings → Agents' },
            { label: 'Done alone', value: totals.auto, tone: 'sage' },
            { label: 'Asked the landowner', value: totals.approval, tone: totals.approval ? 'ochre' : undefined },
            { label: 'Refused by the policy', value: totals.refused },
            { label: 'Failed runs', value: totals.failed, tone: totals.failed ? 'clay' : undefined },
          ]}
        />
      )}

      <Panel
        flush
        title="Runs"
        subtitle={`The latest ${LIMIT}`}
        actions={(
          <div className="flex gap-2">
            <select className="input w-56" value={parcelId} onChange={(e) => setParcelId(e.target.value)} aria-label="Parcel">
              <option value="">Every parcel</option>
              {parcels.map(([id, name]) => <option key={id} value={id}>{name || id}</option>)}
            </select>
            <select className="input w-40" value={status} onChange={(e) => setStatus(e.target.value)} aria-label="Status">
              <option value="">Any status</option>
              {Object.entries(RUN_STATUS).map(([k, [label]]) => <option key={k} value={k}>{label}</option>)}
            </select>
            <button className="btn-secondary" onClick={load}>Refresh</button>
          </div>
        )}
      >
        {loading && !data ? <PageLoader /> : (
          <div className="overflow-x-auto">
            <table className="w-full text-[1rem]">
              <thead>
                <tr className="border-b border-line">
                  <th className="th pl-6">Time</th>
                  <th className="th">Parcel</th>
                  <th className="th">Triggers</th>
                  <th className="th">Mode</th>
                  <th className="th text-right">Rounds</th>
                  <th className="th text-right">Alone · ask · refused</th>
                  <th className="th">Status</th>
                  <th className="th text-right">Latency</th>
                  <th className="th text-right pr-6">Tokens</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line-soft">
                {runs.map((r) => (
                  <tr key={r.id} className="hover:bg-ink/[0.03] cursor-pointer" onClick={() => setOpenId(r.id)}>
                    <td className="pl-6 pr-3 py-3 text-xs text-muted whitespace-nowrap">{when(r.createdAt)}</td>
                    <td className="px-3 py-3 text-ink font-semibold">{r.parcelName || '—'}</td>
                    <td className="px-3 py-3">
                      <div className="flex flex-wrap gap-1.5">
                        {(r.triggers || []).map((t, i) => <Badge key={i} variant="purple">{TRIGGER[t.type] || t.type}</Badge>)}
                        {r.simulated && <Badge variant="blue">Simulated</Badge>}
                      </div>
                    </td>
                    <td className="px-3 py-3">{r.mode ? <Badge variant={r.mode === 'live' ? 'green' : 'gray'}>{r.mode}</Badge> : '—'}</td>
                    <td className="px-3 py-3 text-right tabular-nums">{r.rounds ?? '—'}</td>
                    <td className="px-3 py-3 text-right tabular-nums">
                      {r.actions ? `${r.actions.auto} · ${r.actions.approval} · ${r.actions.refused}` : '—'}
                    </td>
                    <td className="px-3 py-3"><Status map={RUN_STATUS} value={r.status} /></td>
                    <td className="px-3 py-3 text-right tabular-nums text-xs">{r.latencyMs != null ? `${(r.latencyMs / 1000).toFixed(1)} s` : '—'}</td>
                    <td className="pl-3 pr-6 py-3 text-right tabular-nums text-xs">
                      {r.promptTokens != null ? `${r.promptTokens} / ${r.completionTokens ?? 0}` : '—'}
                    </td>
                  </tr>
                ))}
                {data && runs.length === 0 && (
                  <tr><td colSpan={9} className="text-sm text-muted py-10 text-center">
                    {data.enabled ? 'No runs yet. The daily review runs every morning; or simulate a trigger.'
                      : 'The agent is switched off. Turn it on in System settings → Agents.'}
                  </td></tr>
                )}
              </tbody>
            </table>
          </div>
        )}
      </Panel>

      <RunDetail id={openId} onClose={() => setOpenId(null)} />
      <SimulateForm open={simOpen} parcels={parcels} onClose={() => setSimOpen(false)}
        onQueued={(runId) => { setSimOpen(false); load(); setOpenId(runId); }} />
    </div>
  );
}

function RunDetail({ id, onClose }) {
  const [d, setD] = useState(null);

  useEffect(() => {
    if (!id) { setD(null); return undefined; }
    let stop = false;
    let timer;
    const fetchRun = () => adminApi.getAgentRun(id).then((run) => {
      if (stop) return;
      setD(run);
      // A simulated run starts within a minute; follow it until it ends.
      if (run.status === 'queued' || run.status === 'running') timer = setTimeout(fetchRun, 4000);
    }).catch((err) => toast.error(errorOf(err)));
    fetchRun();
    return () => { stop = true; clearTimeout(timer); };
  }, [id]);

  return (
    <Modal open={Boolean(id)} onClose={onClose} title={d ? `${d.parcelName || 'Parcel'} · ${when(d.createdAt)}` : 'Agent run'} size="xl">
      {!d ? <PageLoader /> : (
        <div className="flex flex-col gap-6 text-sm">
          <div className="flex flex-wrap items-center gap-3">
            <Status map={RUN_STATUS} value={d.status} />
            {d.mode && <Badge variant={d.mode === 'live' ? 'green' : 'gray'}>{d.mode}</Badge>}
            {d.simulated && <Badge variant="blue">Simulated</Badge>}
            <span className="text-xs text-muted ml-auto">
              {[d.model, d.promptVersion, d.rounds != null && `${d.rounds} rounds`,
                d.latencyMs != null && `${(d.latencyMs / 1000).toFixed(1)} s`].filter(Boolean).join(' · ')}
            </span>
          </div>

          <div>
            <p className="section-label mb-3">Why it woke</p>
            <ul className="flex flex-col gap-1.5">
              {(d.triggers || []).map((t, i) => (
                <li key={i}><b className="text-ink">{TRIGGER[t.type] || t.type}</b> — {t.reason}</li>
              ))}
            </ul>
          </div>

          {d.error && (
            <div className="rounded border border-clay/40 bg-clay-soft/40 p-4">
              <p className="kicker text-clay">Error</p>
              <p className="mt-1 text-ink font-mono text-xs break-words">{d.error}</p>
            </div>
          )}

          {d.summary && (
            <div className="soft-box rounded border border-line p-4">
              <p className="section-label">Summary</p>
              <p className="mt-1.5 text-ink">{d.summary}</p>
            </div>
          )}

          <div>
            <p className="section-label mb-3">Actions</p>
            {d.actions.length === 0 ? <p className="text-muted">It proposed nothing. Doing nothing is a valid answer.</p> : (
              <div className="flex flex-col gap-3">
                {d.actions.map((a) => (
                  <div key={a.id} className="soft-box rounded border border-line p-4">
                    <div className="flex flex-wrap items-center gap-2">
                      <p className="text-ink font-semibold mr-auto">{a.summary}</p>
                      <Status map={VERDICT} value={a.verdict} />
                      <Status map={ACTION_STATUS} value={a.status} />
                    </div>
                    <p className="mt-1.5">{a.reason}</p>
                    {a.why && <p className="mt-1 text-xs text-muted">Policy: {a.why}</p>}
                    {a.textEn && <p className="mt-1 text-xs text-muted">EN: {a.textEn}</p>}
                    {a.textUr && <p className="mt-1 text-xs text-muted" dir="rtl">UR: {a.textUr}</p>}
                    {a.error && <p className="mt-1 text-xs text-clay">{a.error}</p>}
                  </div>
                ))}
              </div>
            )}
          </div>

          <div>
            <p className="section-label mb-3">Steps</p>
            <ol className="flex flex-col gap-3 border-l border-line pl-4">
              {d.steps.map((s) => (
                <li key={s.seq}>
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="font-mono text-xs text-muted">#{s.seq}</span>
                    <b className="text-ink">{s.kind === 'model' ? `Model round ${s.arguments?.round ?? ''}${s.arguments?.final ? ' (final)' : ''}` : s.tool}</b>
                    {!s.ok && <Badge variant="red">failed</Badge>}
                    <span className="text-xs text-muted ml-auto">{s.latencyMs != null ? `${s.latencyMs} ms` : ''}</span>
                  </div>
                  {s.error && <p className="text-xs text-clay mt-0.5">{s.error}</p>}
                  <details className="mt-1">
                    <summary className="text-xs text-muted cursor-pointer">Arguments and result</summary>
                    <pre className="mt-1 text-[11px] leading-snug bg-ink/[0.03] rounded p-2 overflow-x-auto whitespace-pre-wrap break-words">
                      {JSON.stringify({ arguments: s.arguments, result: s.result }, null, 2)}
                    </pre>
                  </details>
                </li>
              ))}
              {d.steps.length === 0 && <li className="text-muted">No steps yet.</li>}
            </ol>
          </div>
        </div>
      )}
    </Modal>
  );
}

function SimulateForm({ open, parcels, onClose, onQueued }) {
  const [parcelId, setParcelId] = useState('');
  const [trigger, setTrigger] = useState('heavy_rain');
  const [values, setValues] = useState({});
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    setValues(Object.fromEntries((SIM_FIELDS[trigger] || []).map(([k, , v]) => [k, v])));
  }, [trigger]);

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true);
    try {
      // Numbers go as numbers, so the reason the agent reads says "18 mm", not "\"18\" mm".
      const clean = Object.fromEntries(Object.entries(values)
        .filter(([, v]) => v !== '' && v != null)
        .map(([k, v]) => [k, typeof v === 'string' && v.trim() !== '' && !Number.isNaN(Number(v)) ? Number(v) : v]));
      const res = await adminApi.simulateAgentTrigger({ parcelId: parcelId.trim(), trigger, values: clean,
                                                         reason: reason.trim() || undefined });
      toast.success(res.live ? 'Run queued (live: it may change tasks)' : 'Run queued in shadow mode');
      onQueued(res.runId);
    } catch (err) {
      toast.error(errorOf(err));
    } finally {
      setBusy(false);
    }
  };

  return (
    <Modal open={open} onClose={onClose} title="Simulate a trigger" size="md">
      <form onSubmit={submit} className="flex flex-col gap-4 text-sm">
        <p className="text-muted">The run is marked simulated and starts within a minute. In shadow mode it only records what
          the agent would do; in live mode it acts through the same policy as a real trigger.</p>
        <div>
          <label className="label" htmlFor="sim-parcel">Parcel id</label>
          <input id="sim-parcel" className="input font-mono" list="sim-parcels" value={parcelId} required
            placeholder="00000000-0000-0000-0000-000000000000" onChange={(e) => setParcelId(e.target.value)} />
          <datalist id="sim-parcels">
            {parcels.map(([id, name]) => <option key={id} value={id}>{name}</option>)}
          </datalist>
        </div>
        <div>
          <label className="label" htmlFor="sim-trigger">Trigger</label>
          <select id="sim-trigger" className="input" value={trigger} onChange={(e) => setTrigger(e.target.value)}>
            {Object.entries(TRIGGER).map(([k, label]) => <option key={k} value={k}>{label}</option>)}
          </select>
        </div>
        {(SIM_FIELDS[trigger] || []).length > 0 && (
          <div className="grid grid-cols-2 gap-3">
            {SIM_FIELDS[trigger].map(([k, label]) => (
              <div key={k}>
                <label className="label" htmlFor={`sim-${k}`}>{label}</label>
                <input id={`sim-${k}`} className="input" value={values[k] ?? ''}
                  onChange={(e) => setValues((v) => ({ ...v, [k]: e.target.value }))} />
              </div>
            ))}
          </div>
        )}
        <div>
          <label className="label" htmlFor="sim-reason">Reason (optional; written from the values otherwise)</label>
          <textarea id="sim-reason" className="input" rows={2} value={reason} maxLength={480}
            onChange={(e) => setReason(e.target.value)} />
        </div>
        <div className="flex gap-2.5">
          <button className="btn-primary" type="submit" disabled={busy || !parcelId.trim()}>{busy ? 'Queuing…' : 'Queue run'}</button>
          <button className="btn-ghost" type="button" onClick={onClose} disabled={busy}>Cancel</button>
        </div>
      </form>
    </Modal>
  );
}
