import { useCallback, useEffect, useState } from 'react';
import { format } from 'date-fns';
import toast from 'react-hot-toast';
import { adminApi } from '../api/adminApi';
import Badge, { ROLE_TONE } from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import Pagination from '../components/ui/Pagination';
import PageHeader from '../components/ui/PageHeader';
import StatStrip from '../components/ui/StatStrip';
import { PageLoader } from '../components/ui/Spinner';

/**
 * Content moderation (SRS M10 FE-2).
 *
 * Reports from users and flags from the word list, appeals first. An admin can
 * dismiss, warn the author, or hide the content — hiding sets hidden_at and
 * deletes nothing, so an overturned appeal restores it exactly. Every decision
 * needs a reason, which goes to the audit log and (for a warning or a hide) to
 * the author.
 *
 * Task proof, expense receipts, task history and the risk log are evidence and
 * never appear here: the server has no way to hide them.
 */
const TABS = [
  { key: 'queue',    label: 'To review' },
  { key: 'appealed', label: 'Appeals' },
  { key: 'closed',   label: 'Decided' },
];

const TYPES = {
  message: 'Message',
  profile_photo: 'Profile photo',
  worker_rating: 'Worker rating comment',
  manager_rating: 'Manager rating comment',
  support_message: 'Support message',
  task_comment: 'Task comment',
};

const STATUS = {
  open:       { label: 'Open', variant: 'amber' },
  appealed:   { label: 'Appealed', variant: 'purple' },
  dismissed:  { label: 'Dismissed', variant: 'gray' },
  actioned:   { label: 'Actioned', variant: 'amber' },
  upheld:     { label: 'Appeal upheld', variant: 'red' },
  overturned: { label: 'Appeal overturned', variant: 'green' },
};

const CONTEXT = {
  landowner_manager: 'Landowner ↔ manager chat',
  manager_worker: 'Manager ↔ worker chat',
  profile: 'Profile',
  worker_rating: 'Rating of worker',
  manager_rating: 'Rating on parcel',
  support: 'Support request',
  task: 'Comment on a task',
};

export default function Moderation() {
  const [tab, setTab] = useState('queue');
  const [source, setSource] = useState('');
  const [page, setPage] = useState(1);
  const [data, setData] = useState(null);
  const [acting, setActing] = useState(null);

  const load = useCallback(() => {
    adminApi.moderationQueue({ status: tab, source: source || undefined, page, limit: 20 })
      .then(setData)
      .catch((err) => toast.error(err.message));
  }, [tab, source, page]);

  useEffect(() => { load(); }, [load]);

  const summary = data?.summary;

  // Count beside each tab, from the same summary the figures use.
  const tabCount = { queue: summary?.open, appealed: summary?.appealed };

  return (
    <div className="flex flex-col gap-8">
      <PageHeader
        title="Content moderation"
        description="Reported messages, profile photos and comments. Hiding never deletes anything."
      >
        <select
          aria-label="Filter by source"
          className="input h-11 w-auto pr-9"
          value={source}
          onChange={(e) => { setSource(e.target.value); setPage(1); }}
        >
          <option value="">All sources</option>
          <option value="user">Reported by a user</option>
          <option value="word_list">Flagged by word list</option>
        </select>
      </PageHeader>

      {summary && (
        <StatStrip
          compact
          items={[
            { label: 'Open reports', value: summary.open },
            { label: 'Of which word list', value: summary.open_word_list },
            { label: 'Appeals waiting', value: summary.appealed, tone: Number(summary.appealed) ? 'ochre' : undefined },
          ]}
        />
      )}

      <div role="tablist" aria-label="Report queue" className="flex flex-wrap gap-7 border-b border-line">
        {TABS.map((t) => (
          <button
            key={t.key}
            role="tab"
            aria-selected={tab === t.key}
            onClick={() => { setTab(t.key); setPage(1); }}
            className={`h-11 -mb-px border-b-2 text-[0.6875rem] uppercase tracking-[0.18em] transition-colors ${
              tab === t.key ? 'border-forest text-ink font-bold' : 'border-transparent text-muted font-semibold hover:text-ink'
            }`}
          >
            {t.label}{tabCount[t.key] != null && ` · ${tabCount[t.key]}`}
          </button>
        ))}
      </div>

      {!data ? <PageLoader /> : data.reports.length === 0 ? (
        <div className="card p-10 text-center text-muted text-sm">Nothing here.</div>
      ) : (
        <div className="flex flex-col gap-5">
          {data.reports.map((r) => <ReportCard key={r.id} report={r} onAct={setActing} />)}
          <Pagination pagination={data.pagination} onPageChange={setPage} />
        </div>
      )}

      {acting && (
        <DecisionModal
          report={acting.report}
          mode={acting.mode}
          onClose={() => setActing(null)}
          onDone={() => { setActing(null); load(); }}
        />
      )}
    </div>
  );
}

function ReportCard({ report: r, onAct }) {
  const status = STATUS[r.status] ?? { label: r.status, variant: 'gray' };
  return (
    <article className="card">
      <div className="flex flex-wrap items-center gap-2 px-6 py-4 border-b border-line">
        <Badge variant={status.variant}>{status.label}</Badge>
        <Badge variant={r.source === 'word_list' ? 'red' : 'blue'}>{r.flagged_by}</Badge>
        <span className="text-[0.8125rem] font-semibold">{TYPES[r.entity_type]}</span>
        {r.report_count > 1 && <span className="text-[0.7813rem] text-muted">· reported by {r.report_count} people</span>}
        <span className="ml-auto text-xs text-muted">{format(new Date(r.created_at), 'dd MMM yyyy, HH:mm')}</span>
      </div>

      <div className="flex flex-col gap-4 px-6 py-[22px]">
        <Content content={r.content} />

        <div className="grid grid-cols-[repeat(auto-fit,minmax(min(100%,260px),1fr))] gap-3 text-[0.8438rem]">
          <p>
            <span className="text-muted">Author</span>&nbsp;{' '}
            <strong className="font-semibold">{r.owner_name ?? 'Removed account'}</strong>
            {r.owner_role && (
              <span className={`ml-1.5 text-[0.5625rem] font-semibold uppercase tracking-[0.16em] ${ROLE_TONE[r.owner_role]?.text ?? 'text-muted'}`}>
                {r.owner_role}
              </span>
            )}
          </p>
          <p>
            <span className="text-muted">Reason given</span>&nbsp;{' '}
            {r.source === 'word_list'
              ? <>matched <strong className="font-semibold">{(r.matched_terms || []).join(', ')}</strong></>
              : <>{r.reason}{r.reporter_name && ` — ${r.reporter_name}`}</>}
          </p>
          {r.resolution_note && (
            <p className="col-span-full">
              <span className="text-muted">Decision ({r.action})</span>&nbsp; {r.resolution_note}
              {r.resolved_by_email && <span className="text-muted"> · {r.resolved_by_email}</span>}
            </p>
          )}
          {r.appeal_text && (
            <p className="soft-box col-span-full rounded border border-brass/40 bg-brass-soft px-4 py-3">
              <span className="text-brass-dark font-semibold">Appeal</span>&nbsp; {r.appeal_text}
            </p>
          )}
          {r.appeal_note && (
            <p className="col-span-full">
              <span className="text-muted">Appeal decision</span>&nbsp; {r.appeal_note}
            </p>
          )}
        </div>
      </div>

      {r.status === 'open' && (
        <div className="flex flex-wrap gap-2 justify-end px-6 py-3.5 border-t border-line">
          <button className="btn-ghost h-10" onClick={() => onAct({ report: r, mode: 'dismiss' })}>Dismiss</button>
          <button className="btn-secondary h-10" onClick={() => onAct({ report: r, mode: 'warn' })}>Warn author</button>
          <button className="btn-danger h-10 px-[18px]" onClick={() => onAct({ report: r, mode: 'hide' })}>Hide</button>
        </div>
      )}
      {r.status === 'appealed' && (
        <div className="flex flex-wrap gap-2 justify-end px-6 py-3.5 border-t border-line">
          <button className="btn-secondary h-10" onClick={() => onAct({ report: r, mode: 'uphold' })}>Uphold decision</button>
          <button className="btn-primary h-10" onClick={() => onAct({ report: r, mode: 'overturn' })}>
            Overturn{r.action === 'hide' ? ' and restore' : ''}
          </button>
        </div>
      )}
    </article>
  );
}

function Content({ content }) {
  const [src, setSrc] = useState(null);
  const [failed, setFailed] = useState(false);
  if (!content) return <p className="font-serif italic text-lg text-muted">The content no longer exists.</p>;

  const reveal = () => adminApi.attachmentUrl(content.attachmentId).then(setSrc).catch(() => setFailed(true));
  const isMedia = content.kind === 'photo' || (content.kind === 'voice' && content.attachmentId);

  return (
    <div className="flex flex-col gap-4">
      <p className="kicker">
        {CONTEXT[content.contextKind] ?? content.contextKind}
        {content.contextName && ` · ${content.contextName}`}
        {content.stars && ` · ${content.stars}★`}
        {content.hidden && <span className="text-clay"> · hidden from users</span>}
      </p>
      {isMedia ? (
        src ? (content.kind === 'photo'
          ? <img src={src} alt="Reported profile" className="max-h-48 w-fit rounded border border-line" />
          : <audio controls src={src} />)
          : (
            <div className="flex flex-wrap items-center gap-[18px]">
              {content.kind === 'photo' && (
                <div className="w-24 h-24 flex items-center justify-center rounded border border-dashed border-line-strong text-muted bg-[repeating-linear-gradient(135deg,#F2EFE8_0_8px,#ECE6DA_8px_16px)]">
                  <EyeOffIcon className="w-[22px] h-[22px]" />
                </div>
              )}
              {failed ? <p className="text-sm text-muted">The file could not be opened.</p>
                : <button className="btn-secondary h-10" onClick={reveal}>
                  {content.kind === 'photo' ? 'Show photo' : `Play voice message (${Math.round((content.durationMs || 0) / 1000)}s)`}
                </button>}
            </div>
          )
      ) : (
        <blockquote className={`m-0 px-5 py-[18px] rounded border font-serif italic text-xl leading-[1.45] whitespace-pre-wrap ${
          content.hidden ? 'border-clay/30 bg-clay-soft/60' : 'border-line bg-sand'
        }`}>
          {content.text || <span className="text-muted">(empty)</span>}
        </blockquote>
      )}
    </div>
  );
}

function EyeOffIcon({ className }) {
  return (
    <svg aria-hidden="true" className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.6}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 3l18 18M10.6 10.6a2 2 0 002.8 2.8M9.9 5.1A9.8 9.8 0 0112 5c5 0 9 4.5 10 7-.4 1-1.2 2.3-2.4 3.5M6.6 6.6C4.4 8 3 10.1 2 12c1 2.5 5 7 10 7 1.8 0 3.4-.5 4.8-1.3" />
    </svg>
  );
}

const MODES = {
  dismiss:  { title: 'Dismiss report', button: 'Dismiss', hint: 'Nothing happens to the content or its author.' },
  warn:     { title: 'Warn the author', button: 'Send warning', hint: 'The author is notified with your reason and may appeal once.' },
  hide:     { title: 'Hide content', button: 'Hide', hint: 'Hidden from everyone, not deleted. The author is told why and may appeal once.' },
  uphold:   { title: 'Uphold the decision', button: 'Uphold', hint: 'The decision stands. The author is told your reason.' },
  overturn: { title: 'Overturn the decision', button: 'Overturn', hint: 'Hidden content becomes visible again. The author is told your reason.' },
};

function DecisionModal({ report, mode, onClose, onDone }) {
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const m = MODES[mode];

  async function submit(e) {
    e.preventDefault();
    if (reason.trim().length < 5) return toast.error('Give a reason of at least 5 characters');
    setBusy(true);
    try {
      if (mode === 'uphold' || mode === 'overturn') await adminApi.decideAppeal(report.id, mode, reason.trim());
      else await adminApi.resolveReport(report.id, mode, reason.trim());
      toast.success('Decision recorded');
      onDone();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open onClose={onClose} title={m.title} size="sm">
      <form onSubmit={submit} className="space-y-4">
        <p className="text-sm text-muted">{m.hint}</p>
        <label className="block text-sm">
          <span className="label">Reason (goes to the audit log)</span>
          <textarea className="input min-h-[90px]" value={reason} onChange={(e) => setReason(e.target.value)} maxLength={500} />
        </label>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          <button type="submit" className={mode === 'hide' ? 'btn-danger' : 'btn-primary'} disabled={busy}>
            {busy ? 'Saving…' : m.button}
          </button>
        </div>
      </form>
    </Modal>
  );
}
