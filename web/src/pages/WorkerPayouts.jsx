import { useCallback, useEffect, useState } from 'react';
import toast from 'react-hot-toast';
import { format } from 'date-fns';
import { adminApi } from '../api/adminApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import Panel from '../components/ui/Panel';
import Pagination from '../components/ui/Pagination';
import StatStrip from '../components/ui/StatStrip';
import Tabs from '../components/ui/Tabs';
import { PageLoader } from '../components/ui/Spinner';

const LIMIT = 25;
const pkr = (v) => `PKR ${Number(v || 0).toLocaleString(undefined, { maximumFractionDigits: 2 })}`;
const when = (d) => (d ? format(new Date(d), 'd MMM yyyy, HH:mm') : '—');
const day = (d) => (d ? format(new Date(d), 'd MMM') : '');
const errorOf = (err) => err.response?.data?.errors?.[0]?.message || err.response?.data?.message || err.message;

// A worker line's one status, from the server (wages.present.js lineStatus).
const STATUS = {
  awaiting_approval: ['Awaiting approval', 'gray'],
  awaiting_payment:  ['Awaiting payment', 'gray'],
  sending:           ['Sending', 'blue'],
  needs_account:     ['Needs account', 'amber'],
  held:              ['Held for review', 'amber'],
  on_hold:           ['On hold', 'amber'],
  needs_attention:   ['Payout failed', 'red'],
  sent:              ['Sent', 'green'],
  received:          ['Received', 'green'],
  disputed:          ['Disputed', 'red'],
  cash_due:          ['Cash due', 'gray'],
  cash_paid:         ['Paid in cash', 'green'],
  cancelled:         ['Cancelled', 'gray'],
};

const REQUEST_ISSUES = {
  late_payment: 'Money arrived for a checkout that had already been replaced',
};

const ACTOR = { system: 'System', landowner: 'Landowner', manager: 'Manager', worker: 'Worker', admin: 'Support', safepay: 'Safepay', payout: 'Payout network' };

function StatusBadge({ status }) {
  const [label, variant] = STATUS[status] || [status, 'gray'];
  return <Badge variant={variant} dot>{label}</Badge>;
}

/**
 * Worker wage payouts, one row per worker on a wage request. The landowner
 * (or the manager, for a direct payment) pays Cropsify through Safepay and
 * Cropsify sends each worker their share. Anything that could not finish by
 * itself — no payout account, a failed send, an account flagged for review,
 * a worker saying the money never came — lands in "Needs attention".
 */
export default function WorkerPayouts({ onChanged }) {
  const [view, setView] = useState('attention');
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(1);
  const [data, setData] = useState(null);
  const [loading, setLoading] = useState(true);
  const [openId, setOpenId] = useState(null);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      setData(await adminApi.listWagePayouts({ view, search: search || undefined, page, limit: LIMIT }));
    } catch (err) {
      toast.error(errorOf(err));
    } finally {
      setLoading(false);
    }
  }, [view, search, page]);

  useEffect(() => { load(); }, [load]);

  const changed = () => { load(); onChanged?.(); };

  const c = data?.counts;
  const tabs = [
    { key: 'attention', label: 'Needs attention', count: c?.attention },
    { key: 'in_progress', label: 'In progress', count: c?.inProgress },
    { key: 'completed', label: 'Paid out', count: c?.completed },
    { key: 'awaiting', label: 'Awaiting payer', count: c?.awaiting },
    { key: 'cash', label: 'Cash', count: c?.cash },
    { key: 'all', label: 'All', count: c?.all },
  ];
  const requestIssues = view === 'attention' ? (data?.requestIssues ?? []) : [];

  return (
    <>
      {c && (
        <StatStrip
          items={[
            { label: 'Needs attention', value: c.attention, tone: c.attention ? 'clay' : 'sage' },
            { label: 'Collected for wages', value: pkr(c.collectedPkr) },
            { label: 'Paid out to workers', value: pkr(c.paidOutPkr), tone: 'sage' },
            { label: 'Held by Cropsify', value: pkr(c.heldPkr), tone: c.heldPkr > 0 ? 'ochre' : undefined,
              hint: 'Paid in, not yet with the worker' },
          ]}
        />
      )}

      {requestIssues.length > 0 && (
        <Panel title="Wage requests with an issue">
          <ul className="flex flex-col gap-3">
            {requestIssues.map((r) => <RequestIssue key={r.id} r={r} onChanged={changed} />)}
          </ul>
        </Panel>
      )}

      <Panel
        flush
        title="Worker wages"
        actions={(
          <form onSubmit={(e) => { e.preventDefault(); setPage(1); load(); }} className="flex gap-2">
            <input
              className="input w-64"
              placeholder="Reference, worker, manager, landowner"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
            <button className="btn-secondary" type="submit">Search</button>
          </form>
        )}
      >
        <div className="px-6">
          <Tabs tabs={tabs} value={view} onChange={(k) => { setView(k); setPage(1); }} label="Worker payout views" />
        </div>
        {loading && !data ? <PageLoader /> : (
          <div className="overflow-x-auto">
            <table className="w-full text-[1rem]">
              <thead>
                <tr className="border-b border-line">
                  <th className="th pl-6">Reference</th>
                  <th className="th">Worker</th>
                  <th className="th">Manager · landowner</th>
                  <th className="th text-right">Amount</th>
                  <th className="th">Status</th>
                  <th className="th">Issue</th>
                  <th className="th pr-6">Created</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line-soft">
                {(data?.items ?? []).map((l) => (
                  <tr key={l.id} className="hover:bg-ink/[0.03] cursor-pointer" onClick={() => setOpenId(l.id)}>
                    <td className="pl-6 pr-3 py-3">
                      <p className="font-mono text-xs">{l.ref}</p>
                      <p className="text-xs text-muted">{day(l.periodStart)} – {day(l.periodEnd)}</p>
                    </td>
                    <td className="px-3 py-3">
                      <p className="text-ink font-semibold">{l.workerName}</p>
                      <p className="text-xs text-muted">
                        {l.payMethod === 'cash' ? 'Cash'
                          : l.payout.account ? `${l.payout.account.methodLabel} ${l.payout.account.masked}`
                            : l.workerLinked ? 'No account used yet' : 'Not on the app'}
                      </p>
                    </td>
                    <td className="px-3 py-3">
                      <p>{l.managerName}</p>
                      <p className="text-xs text-muted">{l.ownerName} · {l.parcelName}</p>
                    </td>
                    <td className="px-3 py-3 text-right font-figure tabular-nums text-base">{pkr(l.amountPkr)}</td>
                    <td className="px-3 py-3"><StatusBadge status={l.status} /></td>
                    <td className="px-3 py-3">
                      {l.issue ? (
                        <Badge variant={l.issue.open ? 'red' : 'gray'}>{l.issue.open ? l.issue.label : 'Resolved'}</Badge>
                      ) : <span className="text-muted">—</span>}
                    </td>
                    <td className="pl-3 pr-6 py-3 text-xs text-muted whitespace-nowrap">{when(l.createdAt)}</td>
                  </tr>
                ))}
                {data && data.items.length === 0 && (
                  <tr><td colSpan={7} className="text-sm text-muted py-10 text-center">
                    {view === 'attention' ? 'Nothing needs attention — every worker payout is on track.' : 'No worker payouts here.'}
                  </td></tr>
                )}
              </tbody>
            </table>
          </div>
        )}
        <div className="px-6">
          <Pagination
            pagination={data && { page: data.page, pages: Math.max(1, Math.ceil(data.total / data.limit)), total: data.total, limit: data.limit }}
            onPageChange={setPage}
          />
        </div>
      </Panel>

      <WagePayoutDetail id={openId} onClose={() => setOpenId(null)} onChanged={changed} />
    </>
  );
}

/** A request-level issue: support refunds or pays it out by hand, then closes it with a note. */
function RequestIssue({ r, onChanged }) {
  const [closing, setClosing] = useState(false);
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);

  const close = async () => {
    setBusy(true);
    try {
      await adminApi.resolveWageRequest(r.id, note.trim());
      toast.success('Issue closed');
      onChanged();
    } catch (err) {
      toast.error(errorOf(err));
    } finally {
      setBusy(false);
    }
  };

  return (
    <li className="soft-box rounded border border-clay/40 bg-clay-soft/40 p-4 text-sm">
      <div className="flex flex-wrap items-center gap-3">
        <span className="font-mono text-xs">{r.ref}</span>
        <span className="text-ink font-semibold">{REQUEST_ISSUES[r.issue?.type] || r.issue?.type}</span>
        <span className="text-muted">{r.ownerName} · {r.parcelName} · {pkr(r.totalPkr)} · since {when(r.issue?.openedAt)}</span>
        {!closing && <button className="btn-secondary ml-auto" onClick={() => setClosing(true)}>Close issue</button>}
      </div>
      {closing && (
        <div className="mt-3 flex flex-col gap-2">
          <p className="text-muted">Refund the payer through Safepay, or pay the money out by hand, first. Then say what you did — it goes on the request&apos;s timeline and the audit log.</p>
          <textarea className="input" rows={2} value={note} onChange={(e) => setNote(e.target.value)} aria-label="How it was resolved" />
          <div className="flex gap-2.5">
            <button className="btn-primary" disabled={busy || note.trim().length < 3} onClick={close}>{busy ? 'Working…' : 'Close issue'}</button>
            <button className="btn-ghost" disabled={busy} onClick={() => setClosing(false)}>Cancel</button>
          </div>
        </div>
      )}
    </li>
  );
}

function WagePayoutDetail({ id, onClose, onChanged }) {
  const [d, setD] = useState(null);
  const [busy, setBusy] = useState(false);
  const [mode, setMode] = useState(null); // 'retry' | 'manual' | 'resolve'
  const [note, setNote] = useState('');
  const [reference, setReference] = useState('');
  const [slip, setSlip] = useState(null);

  const reset = () => { setMode(null); setNote(''); setReference(''); setSlip(null); };

  useEffect(() => {
    if (!id) { setD(null); return; }
    reset();
    adminApi.getWagePayout(id).then(setD).catch((err) => toast.error(errorOf(err)));
  }, [id]);

  const l = d?.line;
  const release = Boolean(d?.actions.release);

  // Every action is recorded with who did it and why; the note is that "why".
  const ready = {
    retry: !release || note.trim().length >= 3,
    manual: reference.trim().length >= 4,
    resolve: note.trim().length >= 3,
  }[mode];

  const act = async () => {
    setBusy(true);
    try {
      let next;
      if (mode === 'retry') {
        next = await adminApi.retryWagePayout(id, note.trim());
        toast.success(release ? 'Account released — payout sent' : 'Payout sent to the network again');
      } else if (mode === 'manual') {
        const slipAttachmentId = slip ? await adminApi.uploadPayoutSlip(slip) : undefined;
        next = await adminApi.payWagePayoutManually(id, { reference: reference.trim(), note: note.trim(), slipAttachmentId });
        toast.success('Recorded as paid by hand');
      } else if (mode === 'resolve') {
        next = await adminApi.resolveWagePayout(id, note.trim());
        toast.success('Issue closed');
      }
      setD(next);
      reset();
      onChanged();
    } catch (err) {
      toast.error(errorOf(err));
    } finally {
      setBusy(false);
    }
  };

  const copy = (text) => navigator.clipboard?.writeText(text).then(() => toast.success('Copied'));
  const acct = d?.accountUsed || d?.currentAccount;
  const anyAction = d && (d.actions.retry || d.actions.manual || d.actions.resolve);

  return (
    <Modal open={Boolean(id)} onClose={onClose} title={l ? `${pkr(l.amountPkr)} to ${l.workerName}` : 'Worker payout'} size="xl">
      {!d ? <PageLoader /> : (
        <div className="flex flex-col gap-6 text-sm">
          <div className="flex flex-wrap items-center gap-3">
            <StatusBadge status={l.status} />
            <span className="text-muted">{l.statusLabel}</span>
            <span className="font-mono text-xs text-muted ml-auto">{l.ref}</span>
          </div>

          {l.issue?.open && (
            <div className="soft-box rounded border border-clay/40 bg-clay-soft/40 p-4">
              <p className="kicker text-clay">Open issue · since {when(l.issue.openedAt)}</p>
              <p className="mt-1.5 text-ink font-semibold">{l.issue.label}</p>
              {l.payout.message && <p className="text-muted mt-1">{l.payout.message}</p>}
              {l.dispute?.note && <p className="text-muted mt-1">Worker: “{l.dispute.note}”</p>}
              {l.issue.type === 'no_account' && !l.workerLinked && (
                <p className="text-muted mt-1">This worker has no Cropsify login, so they cannot add an account in the app — pay by hand.</p>
              )}
            </div>
          )}
          {l.issue && !l.issue.open && (
            <p className="text-muted">Issue “{l.issue.label}” closed {when(l.issue.resolvedAt)}{l.issue.note ? ` — ${l.issue.note}` : ''}.</p>
          )}

          <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
            <Fact label="Wage" value={pkr(l.amountPkr)}
              hint={`${l.days.present} present · ${l.days.late} late · ${l.days.absent} absent at ${pkr(l.dailyWagePkr)}/day`
                + (l.adjustmentPkr ? ` · adjusted ${pkr(l.adjustmentPkr)}` : '')} />
            <Fact label="Worker" value={d.worker?.full_name || l.workerName}
              hint={d.worker ? [d.worker.phone, d.worker.email].filter(Boolean).join(' · ') : 'Not on the app'} />
            <Fact label={d.request.paidBy === 'manager' ? 'Paid by the manager' : 'Paid by the landowner'}
              value={d.request.paidBy === 'manager' ? d.manager?.full_name : d.owner?.full_name}
              hint={`${d.request.parcelName} · request ${d.request.statusLabel.toLowerCase()}`} />
          </div>

          {l.payMethod !== 'cash' && (
            <div className="soft-box rounded border border-line p-4">
              <p className="kicker">{d.accountUsed ? 'Payout account used' : 'Worker’s current payout account'}</p>
              {acct ? (
                <div className="mt-2 flex flex-wrap items-center gap-x-6 gap-y-2">
                  <div>
                    <p className="text-ink font-semibold">{acct.methodLabel}{acct.bankName ? ` · ${acct.bankName}` : ''}</p>
                    <p className="text-muted">{acct.accountTitle}</p>
                  </div>
                  <button type="button" className="font-mono text-base text-ink hover:text-forest" onClick={() => copy(acct.accountNumber)}
                    title="Copy the number to pay by hand">
                    {acct.accountNumber} <span className="kicker ml-1">Copy</span>
                  </button>
                  {acct.onHold && <Badge variant="amber">Safety hold until {when(acct.usableFrom)}</Badge>}
                </div>
              ) : <p className="mt-2 text-muted">The worker has not added payout details yet.</p>}
              {d.currentFlags?.length > 0 && (
                <div className="mt-3 flex flex-wrap gap-2">
                  {d.currentFlags.map((f) => <Badge key={f.code} variant={f.holds ? 'red' : 'amber'}>{f.label}</Badge>)}
                </div>
              )}
              {d.accountUsed && d.currentAccount && d.currentAccount.id !== d.accountUsed.id && (
                <p className="mt-2 text-xs text-ochre">The worker has since changed their account to {d.currentAccount.methodLabel} {d.currentAccount.masked}.</p>
              )}
            </div>
          )}

          <div>
            <p className="section-label mb-3">Timeline</p>
            <ol className="flex flex-col gap-3 border-l border-line pl-4">
              {d.events.map((e) => (
                <li key={e.id}>
                  <p className="text-ink">{e.message || e.event}</p>
                  <p className="text-xs text-muted">{ACTOR[e.actor] || e.actor}{e.actor_name ? ` (${e.actor_name})` : ''} · {when(e.created_at)}</p>
                </li>
              ))}
            </ol>
          </div>

          {anyAction && (
            <div className="border-t border-line pt-5 flex flex-col gap-4">
              <div className="flex flex-wrap gap-2.5">
                {d.actions.retry && (
                  <button className={mode === 'retry' ? 'btn-primary' : 'btn-secondary'} onClick={() => setMode('retry')}>
                    {release ? 'Release payout' : 'Retry payout'}
                  </button>
                )}
                {d.actions.manual && <button className={mode === 'manual' ? 'btn-primary' : 'btn-secondary'} onClick={() => setMode('manual')}>Paid by hand</button>}
                {d.actions.resolve && <button className={mode === 'resolve' ? 'btn-primary' : 'btn-secondary'} onClick={() => setMode('resolve')}>Close issue</button>}
              </div>

              {mode === 'retry' && (
                <p className="text-muted">
                  {release
                    ? <>The account was flagged and the payout held. Release it only after checking the account belongs to this worker — say how you checked.</>
                    : <>Sends it through the payout network again, to the worker&apos;s <b>current</b> account. Use it once the details are fixed or the network is back.</>}
                </p>
              )}
              {mode === 'manual' && (
                <>
                  <p className="text-muted">You sent the money yourself. The worker and the landowner are told, and the worker is asked to confirm it arrived.</p>
                  <div>
                    <label className="label" htmlFor="wref">Transaction ID</label>
                    <input id="wref" className="input" value={reference} onChange={(e) => setReference(e.target.value)} maxLength={80} />
                  </div>
                  <div>
                    <label className="label" htmlFor="wslip">Slip (optional)</label>
                    <input id="wslip" type="file" accept="image/*,application/pdf" onChange={(e) => setSlip(e.target.files?.[0] || null)} />
                  </div>
                </>
              )}
              {mode === 'resolve' && (
                <p className="text-muted">Closes the issue without paying — for example you checked it did arrive. The worker and the landowner see your note.</p>
              )}
              {mode && (
                <>
                  <div>
                    <label className="label" htmlFor="wnote">
                      {mode === 'resolve' || (mode === 'retry' && release) ? 'Reason (required)' : 'Note (optional)'}
                    </label>
                    <textarea id="wnote" className="input" rows={2} value={note} maxLength={500} onChange={(e) => setNote(e.target.value)} />
                  </div>
                  <div className="flex gap-2.5">
                    <button className="btn-primary" disabled={busy || !ready} onClick={act}>
                      {busy ? 'Working…' : { retry: release ? 'Release now' : 'Retry now', manual: 'Record payment', resolve: 'Close issue' }[mode]}
                    </button>
                    <button className="btn-ghost" disabled={busy} onClick={reset}>Cancel</button>
                  </div>
                </>
              )}
            </div>
          )}
        </div>
      )}
    </Modal>
  );
}

function Fact({ label, value, hint }) {
  return (
    <div className="soft-box rounded border border-line p-4">
      <p className="kicker">{label}</p>
      <p className="mt-1.5 text-ink font-semibold">{value || '—'}</p>
      {hint && <p className="text-xs text-muted mt-1">{hint}</p>}
    </div>
  );
}
