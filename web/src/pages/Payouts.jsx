import { useCallback, useEffect, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import toast from 'react-hot-toast';
import { format } from 'date-fns';
import { adminApi } from '../api/adminApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import PageHeader from '../components/ui/PageHeader';
import Panel from '../components/ui/Panel';
import Pagination from '../components/ui/Pagination';
import StatStrip from '../components/ui/StatStrip';
import Tabs from '../components/ui/Tabs';
import { PageLoader } from '../components/ui/Spinner';
import WorkerPayouts from './WorkerPayouts';

const LIMIT = 25;
const pkr = (v) => `PKR ${Number(v || 0).toLocaleString(undefined, { maximumFractionDigits: 2 })}`;
const when = (d) => (d ? format(new Date(d), 'd MMM yyyy, HH:mm') : '—');

// The one status a person reads, from the server.
const STATUS = {
  awaiting_payment: ['Awaiting payment', 'gray'],
  payment_failed:   ['Not paid', 'gray'],
  sending:          ['Sending', 'blue'],
  needs_account:    ['Needs account', 'amber'],
  on_hold:          ['On hold', 'amber'],
  needs_attention:  ['Payout failed', 'red'],
  sent:             ['Sent', 'green'],
  received:         ['Received', 'green'],
  disputed:         ['Disputed', 'red'],
};

const ACTOR = { system: 'System', landowner: 'Landowner', manager: 'Manager', admin: 'Support', safepay: 'Safepay', payout: 'Payout network' };

function StatusBadge({ status }) {
  const [label, variant] = STATUS[status] || [status, 'gray'];
  return <Badge variant={variant} dot>{label}</Badge>;
}

/**
 * Payouts: everything Cropsify collects and sends on. Two kinds, one page —
 * managers (salary and expenses, from the landowner) and workers (wages, from
 * the landowner or the manager). Each tab carries its own "Needs attention"
 * count, so an issue on the other side is never out of sight.
 */
export default function Payouts() {
  const [params, setParams] = useSearchParams();
  const who = params.get('who') === 'workers' ? 'workers' : 'managers';
  const [attention, setAttention] = useState({});

  const loadAttention = useCallback(async () => {
    const [m, w] = await Promise.allSettled([
      adminApi.listPayouts({ view: 'attention', limit: 1 }),
      adminApi.listWagePayouts({ view: 'attention', limit: 1 }),
    ]);
    setAttention({
      managers: m.status === 'fulfilled' ? m.value.counts.attention : undefined,
      workers: w.status === 'fulfilled' ? w.value.counts.attention : undefined,
    });
  }, []);

  useEffect(() => { loadAttention(); }, [loadAttention]);

  return (
    <div className="flex flex-col gap-10">
      <PageHeader
        title="Payouts"
        description={(
          <>
            The payer settles with Cropsify through <b className="text-ink font-semibold">Safepay</b>, and Cropsify sends the
            money on to the manager&apos;s or worker&apos;s Easypaisa, JazzCash, Raast ID or bank account. Failed payouts,
            people with no payout details, flagged accounts and payments someone says never arrived come
            to <b className="text-ink font-semibold">Needs attention</b>. Sandbox money: nothing real moves.
          </>
        )}
      />

      <Tabs
        tabs={[
          { key: 'managers', label: 'Manager salaries', count: attention.managers || undefined },
          { key: 'workers', label: 'Worker wages', count: attention.workers || undefined },
        ]}
        value={who}
        onChange={(k) => setParams(k === 'workers' ? { who: 'workers' } : {}, { replace: true })}
        label="Who is paid"
      />

      {who === 'workers'
        ? <WorkerPayouts onChanged={loadAttention} />
        : <ManagerPayouts onChanged={loadAttention} />}
    </div>
  );
}

/**
 * Manager payouts. A landowner pays Cropsify through Safepay; Cropsify pays
 * the manager out to their wallet or bank. Everything that could not finish by
 * itself lands in "Needs attention", and the admin acts on it here: retry
 * through the payout network, or email the manager (or the landowner) to get
 * it moving — "add your payout details", "check your number".
 */
function ManagerPayouts({ onChanged }) {
  const [view, setView] = useState('attention');
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(1);
  const [data, setData] = useState(null);
  const [loading, setLoading] = useState(true);
  const [openId, setOpenId] = useState(null);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      setData(await adminApi.listPayouts({ view, search: search || undefined, page, limit: LIMIT }));
    } catch (err) {
      toast.error(err.response?.data?.message || err.message);
    } finally {
      setLoading(false);
    }
  }, [view, search, page]);

  useEffect(() => { load(); }, [load]);

  const c = data?.counts;
  const tabs = [
    { key: 'attention', label: 'Needs attention', count: c?.attention },
    { key: 'in_progress', label: 'In progress', count: c?.inProgress },
    { key: 'completed', label: 'Paid out', count: c?.completed },
    { key: 'awaiting', label: 'Awaiting landowner', count: c?.awaiting },
    { key: 'failed', label: 'Not paid', count: c?.failed },
    { key: 'all', label: 'All', count: c?.all },
  ];

  const changed = () => { load(); onChanged?.(); };

  return (
    <>
      {c && (
        <StatStrip
          items={[
            { label: 'Needs attention', value: c.attention, tone: c.attention ? 'clay' : 'sage' },
            { label: 'Collected from landowners', value: pkr(c.collectedPkr) },
            { label: 'Paid out to managers', value: pkr(c.paidOutPkr), tone: 'sage' },
            { label: 'Held by Cropsify', value: pkr(c.heldPkr), tone: c.heldPkr > 0 ? 'ochre' : undefined,
              hint: 'Paid in, not yet with the manager' },
          ]}
        />
      )}

      <Panel
        flush
        title="Manager salaries"
        actions={(
          <form onSubmit={(e) => { e.preventDefault(); setPage(1); load(); }} className="flex gap-2">
            <input
              className="input w-64"
              placeholder="Reference, manager, landowner, parcel"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
            <button className="btn-secondary" type="submit">Search</button>
          </form>
        )}
      >
        <div className="px-6">
          <Tabs tabs={tabs} value={view} onChange={(k) => { setView(k); setPage(1); }} label="Payout views" />
        </div>
        {loading && !data ? <PageLoader /> : (
          <div className="overflow-x-auto">
            <table className="w-full text-[1rem]">
              <thead>
                <tr className="border-b border-line">
                  <th className="th pl-6">Reference</th>
                  <th className="th">Manager</th>
                  <th className="th">Landowner · parcel</th>
                  <th className="th text-right">Amount</th>
                  <th className="th">Status</th>
                  <th className="th">Issue</th>
                  <th className="th pr-6">Created</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line-soft">
                {(data?.items ?? []).map((t) => (
                  <tr key={t.id} className="hover:bg-ink/[0.03] cursor-pointer" onClick={() => setOpenId(t.id)}>
                    <td className="pl-6 pr-3 py-3 font-mono text-xs">{t.ref}</td>
                    <td className="px-3 py-3">
                      <p className="text-ink font-semibold">{t.managerName}</p>
                      <p className="text-xs text-muted">{t.payout.account ? `${t.payout.account.methodLabel} ${t.payout.account.masked}` : 'No account used yet'}</p>
                    </td>
                    <td className="px-3 py-3">
                      <p>{t.ownerName}</p>
                      <p className="text-xs text-muted">{t.parcelName}{t.kind === 'settlement' ? ' · final settlement' : ''}</p>
                    </td>
                    <td className="px-3 py-3 text-right font-figure tabular-nums text-base">{pkr(t.amountPkr)}</td>
                    <td className="px-3 py-3"><StatusBadge status={t.status} /></td>
                    <td className="px-3 py-3">
                      {t.issue ? (
                        <Badge variant={t.issue.open ? 'red' : 'gray'}>{t.issue.open ? t.issue.label : 'Resolved'}</Badge>
                      ) : <span className="text-muted">—</span>}
                    </td>
                    <td className="pl-3 pr-6 py-3 text-xs text-muted whitespace-nowrap">{when(t.createdAt)}</td>
                  </tr>
                ))}
                {data && data.items.length === 0 && (
                  <tr><td colSpan={7} className="text-sm text-muted py-10 text-center">
                    {view === 'attention' ? 'Nothing needs attention — every payout is on track.' : 'No payments here.'}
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

      <PayoutDetail id={openId} onClose={() => setOpenId(null)} onChanged={changed} />
    </>
  );
}

function PayoutDetail({ id, onClose, onChanged }) {
  const [d, setD] = useState(null);
  const [busy, setBusy] = useState(false);
  const [mode, setMode] = useState(null); // 'retry' | 'email'
  const [note, setNote] = useState('');
  const [to, setTo] = useState('manager');
  const [message, setMessage] = useState('');

  useEffect(() => {
    if (!id) { setD(null); return; }
    setMode(null); setNote(''); setTo('manager'); setMessage('');
    adminApi.getPayout(id).then(setD).catch((err) => toast.error(err.response?.data?.message || err.message));
  }, [id]);

  // A ready message for who it goes to and what is wrong; the admin edits it.
  const startEmail = (recipient) => {
    setMode('email');
    setTo(recipient);
    setMessage(emailDraft(d.transfer, recipient));
  };

  const errorOf = (err) => err.response?.data?.errors?.[0]?.message || err.response?.data?.message || err.message;

  const act = async () => {
    setBusy(true);
    try {
      let next;
      if (mode === 'retry') {
        next = await adminApi.retryPayout(id, note.trim());
        toast.success('Payout sent to the network again');
      } else if (mode === 'email') {
        next = await adminApi.emailPayout(id, { to, message: message.trim() });
        toast.success(`Email sent to the ${to}`);
      }
      setD(next);
      setMode(null); setNote(''); setMessage('');
      onChanged();
    } catch (err) {
      toast.error(errorOf(err));
    } finally {
      setBusy(false);
    }
  };

  const copy = (text) => navigator.clipboard?.writeText(text).then(() => toast.success('Copied'));
  const t = d?.transfer;
  const acct = d?.accountUsed || d?.currentAccount;

  return (
    <Modal open={Boolean(id)} onClose={onClose} title={t ? `${pkr(t.amountPkr)} to ${t.managerName}` : 'Payout'} size="xl">
      {!d ? <PageLoader /> : (
        <div className="flex flex-col gap-6 text-sm">
          <div className="flex flex-wrap items-center gap-3">
            <StatusBadge status={t.status} />
            <span className="text-muted">{t.statusLabel}</span>
            <span className="font-mono text-xs text-muted ml-auto">{t.ref}</span>
          </div>

          {t.issue?.open && (
            <div className="soft-box rounded border border-clay/40 bg-clay-soft/40 p-4">
              <p className="kicker text-clay">Open issue · since {when(t.issue.openedAt)}</p>
              <p className="mt-1.5 text-ink font-semibold">{t.issue.label}</p>
              {t.payout.message && <p className="text-muted mt-1">{t.payout.message}</p>}
              {t.dispute?.note && <p className="text-muted mt-1">Manager: “{t.dispute.note}”</p>}
            </div>
          )}

          <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
            <Fact label="Landowner paid" value={pkr(t.amountPkr)}
              hint={`Salary ${pkr(t.salaryPkr)} · expenses ${pkr(t.reimbursementPkr)}`} />
            <Fact label="Landowner" value={d.owner?.full_name} hint={[d.owner?.phone, d.owner?.email].filter(Boolean).join(' · ')} />
            <Fact label="Manager" value={d.manager?.full_name} hint={[d.manager?.phone, d.manager?.email].filter(Boolean).join(' · ')} />
          </div>

          <div className="soft-box rounded border border-line p-4">
            <p className="kicker">{d.accountUsed ? 'Payout account used' : 'Manager’s current payout account'}</p>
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
            ) : <p className="mt-2 text-muted">The manager has not added payout details yet.</p>}
            {d.accountUsed && d.currentAccount && d.currentAccount.id !== d.accountUsed.id && (
              <p className="mt-2 text-xs text-ochre">The manager has since changed their account to {d.currentAccount.methodLabel} {d.currentAccount.masked}.</p>
            )}
          </div>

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

          {(d.actions.retry || d.actions.email) && (
            <div className="border-t border-line pt-5 flex flex-col gap-4">
              <div className="flex flex-wrap gap-2.5">
                {d.actions.retry && <button className={mode === 'retry' ? 'btn-primary' : 'btn-secondary'} onClick={() => setMode('retry')}>Retry payout</button>}
                {d.actions.email && <button className={mode === 'email' ? 'btn-primary' : 'btn-secondary'} onClick={() => startEmail('manager')}>Send email</button>}
              </div>

              {mode === 'retry' && (
                <p className="text-muted">Sends it through the payout network again, to the manager&apos;s <b>current</b> account. Use it
                  once the manager has fixed their details or the network is back.</p>
              )}
              {mode === 'retry' && (
                <div>
                  <label className="label" htmlFor="note">Note (optional)</label>
                  <textarea id="note" className="input" rows={2} value={note} onChange={(e) => setNote(e.target.value)} />
                </div>
              )}
              {mode === 'email' && (
                <>
                  <p className="text-muted">Emails them from Cropsify support. The payout itself does not change; the email
                    is added to the timeline.</p>
                  <div className="flex flex-wrap gap-2.5">
                    {[['manager', d.manager], ['landowner', d.owner]].map(([key, person]) => (
                      <button key={key} type="button" disabled={!person?.email}
                        className={to === key ? 'btn-primary' : 'btn-secondary'} onClick={() => startEmail(key)}>
                        To the {key}{person?.email ? ` · ${person.email}` : ' · no email'}
                      </button>
                    ))}
                  </div>
                  <div>
                    <label className="label" htmlFor="message">Message</label>
                    <textarea id="message" className="input" rows={6} value={message}
                      onChange={(e) => setMessage(e.target.value)} />
                  </div>
                </>
              )}
              {mode && (
                <>
                  <div className="flex gap-2.5">
                    <button className="btn-primary" disabled={busy || (mode === 'email' && message.trim().length < 10)} onClick={act}>
                      {busy ? 'Working…' : { retry: 'Retry now', email: 'Send email' }[mode]}
                    </button>
                    <button className="btn-ghost" disabled={busy} onClick={() => setMode(null)}>Cancel</button>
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

/**
 * The first draft of an email about this payout, for the person it goes to and
 * the issue that is open. Plain words: the admin reads it and edits it first.
 */
function emailDraft(t, to) {
  const amount = pkr(t.amountPkr);
  if (to === 'landowner') {
    return `Your payment of ${amount} for ${t.managerName} reached Cropsify and is safe with us. `
      + (t.issue?.type === 'no_account'
        ? `We cannot send it on yet because ${t.managerName} has not added payout details in the app. We have asked them to, and the money goes out as soon as they do.`
        : 'We are sorting out a problem with sending it to the manager and will tell you as soon as it has gone through.');
  }
  switch (t.issue?.type) {
    case 'no_account':
      return `The landowner has paid your ${amount} through Cropsify, but we cannot send it because your payout details are missing.\n\n`
        + 'Please open the Cropsify app → Menu → Payout details and add your Easypaisa, JazzCash, Raast ID or bank account. '
        + 'We send the money as soon as it is added.';
    case 'payout_failed':
      return `We tried to send your ${amount}, but the payment did not go through — the account details may be wrong.\n\n`
        + 'Please check your payout details in the Cropsify app (Menu → Payout details) and correct them. We will send it again once they are fixed.';
    case 'not_received':
      return `Thank you for telling us that your ${amount} has not arrived. We are checking it with the payout network now `
        + 'and will write again as soon as we know more.';
    default:
      return `This is about your payment of ${amount}. `;
  }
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
