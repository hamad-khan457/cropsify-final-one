import { useCallback, useEffect, useState } from 'react';
import { format } from 'date-fns';
import toast from 'react-hot-toast';
import { adminApi } from '../api/adminApi';
import Badge, { roleBadge } from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import Pagination from '../components/ui/Pagination';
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
  open:       { label: 'Open', variant: 'blue' },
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

  return (
    <div className="space-y-6">
      <header className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h1 className="text-xl font-bold text-gray-900">Content moderation</h1>
          <p className="text-sm text-gray-500 mt-0.5">
            Reported messages, profile photos and comments. Hiding never deletes anything.
          </p>
        </div>
        <select className="input w-auto" value={source} onChange={(e) => { setSource(e.target.value); setPage(1); }}>
          <option value="">All sources</option>
          <option value="user">Reported by a user</option>
          <option value="word_list">Flagged by word list</option>
        </select>
      </header>

      {summary && (
        <div className="grid grid-cols-3 gap-4">
          <Stat label="Open reports" value={summary.open} />
          <Stat label="Of which word list" value={summary.open_word_list} />
          <Stat label="Appeals waiting" value={summary.appealed} tone={summary.appealed ? 'purple' : 'gray'} />
        </div>
      )}

      <div className="flex gap-1 border-b border-gray-200">
        {TABS.map((t) => (
          <button
            key={t.key}
            onClick={() => { setTab(t.key); setPage(1); }}
            className={`px-4 py-2 text-sm font-medium border-b-2 -mb-px transition ${
              tab === t.key ? 'border-primary-600 text-primary-700' : 'border-transparent text-gray-500 hover:text-gray-700'
            }`}
          >
            {t.label}
          </button>
        ))}
      </div>

      {!data ? <PageLoader /> : data.reports.length === 0 ? (
        <div className="card p-10 text-center text-gray-400 text-sm">Nothing here.</div>
      ) : (
        <div className="space-y-3">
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
    <div className="card p-4 space-y-3">
      <div className="flex flex-wrap items-center gap-2 text-xs">
        <Badge variant={status.variant}>{status.label}</Badge>
        <Badge variant={r.source === 'word_list' ? 'amber' : 'blue'}>{r.flagged_by}</Badge>
        <span className="font-medium text-gray-700">{TYPES[r.entity_type]}</span>
        {r.report_count > 1 && <span className="text-gray-500">· reported by {r.report_count} people</span>}
        <span className="text-gray-400 ml-auto">{format(new Date(r.created_at), 'dd MMM yyyy, HH:mm')}</span>
      </div>

      <Content content={r.content} />

      <div className="grid sm:grid-cols-2 gap-2 text-xs text-gray-600">
        <p>
          <span className="text-gray-400">Author: </span>
          {r.owner_name ?? 'Removed account'}{' '}
          {r.owner_role && <Badge variant={roleBadge(r.owner_role)}>{r.owner_role}</Badge>}
        </p>
        <p>
          <span className="text-gray-400">Reason given: </span>
          {r.source === 'word_list'
            ? <>matched <strong>{(r.matched_terms || []).join(', ')}</strong></>
            : <>{r.reason}{r.reporter_name && ` — ${r.reporter_name}`}</>}
        </p>
        {r.resolution_note && (
          <p className="sm:col-span-2">
            <span className="text-gray-400">Decision ({r.action}): </span>{r.resolution_note}
            {r.resolved_by_email && <span className="text-gray-400"> · {r.resolved_by_email}</span>}
          </p>
        )}
        {r.appeal_text && (
          <p className="sm:col-span-2 bg-purple-50 rounded-lg p-2">
            <span className="text-purple-700 font-medium">Appeal: </span>{r.appeal_text}
          </p>
        )}
        {r.appeal_note && (
          <p className="sm:col-span-2">
            <span className="text-gray-400">Appeal decision: </span>{r.appeal_note}
          </p>
        )}
      </div>

      {r.status === 'open' && (
        <div className="flex flex-wrap gap-2 justify-end">
          <button className="btn-secondary text-sm" onClick={() => onAct({ report: r, mode: 'dismiss' })}>Dismiss</button>
          <button className="btn-secondary text-sm" onClick={() => onAct({ report: r, mode: 'warn' })}>Warn author</button>
          <button className="btn-danger text-sm" onClick={() => onAct({ report: r, mode: 'hide' })}>Hide</button>
        </div>
      )}
      {r.status === 'appealed' && (
        <div className="flex flex-wrap gap-2 justify-end">
          <button className="btn-secondary text-sm" onClick={() => onAct({ report: r, mode: 'uphold' })}>Uphold decision</button>
          <button className="btn-primary text-sm" onClick={() => onAct({ report: r, mode: 'overturn' })}>
            Overturn{r.action === 'hide' ? ' and restore' : ''}
          </button>
        </div>
      )}
    </div>
  );
}

function Content({ content }) {
  const [src, setSrc] = useState(null);
  const [failed, setFailed] = useState(false);
  if (!content) return <p className="text-sm text-gray-400 italic">The content no longer exists.</p>;

  const reveal = () => adminApi.attachmentUrl(content.attachmentId).then(setSrc).catch(() => setFailed(true));

  return (
    <div className={`rounded-lg border p-3 text-sm ${content.hidden ? 'border-red-200 bg-red-50/40' : 'border-gray-200 bg-gray-50'}`}>
      <p className="text-xs text-gray-400 mb-1">
        {CONTEXT[content.contextKind] ?? content.contextKind}
        {content.contextName && ` · ${content.contextName}`}
        {content.stars && ` · ${content.stars}★`}
        {content.hidden && <span className="text-red-600 font-medium"> · hidden from users</span>}
      </p>
      {content.kind === 'photo' || (content.kind === 'voice' && content.attachmentId) ? (
        src ? (content.kind === 'photo'
          ? <img src={src} alt="Reported profile" className="max-h-48 rounded" />
          : <audio controls src={src} />)
          : failed ? <p className="text-gray-400">The file could not be opened.</p>
            : <button className="btn-ghost text-sm" onClick={reveal}>
              {content.kind === 'photo' ? 'Show photo' : `Play voice message (${Math.round((content.durationMs || 0) / 1000)}s)`}
            </button>
      ) : (
        <p className="whitespace-pre-wrap text-gray-800">{content.text || <span className="text-gray-400">(empty)</span>}</p>
      )}
    </div>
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
        <p className="text-sm text-gray-600">{m.hint}</p>
        <label className="block text-sm">
          <span className="block text-gray-600 mb-1">Reason (goes to the audit log)</span>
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

function Stat({ label, value, tone = 'gray' }) {
  const color = tone === 'purple' ? 'text-purple-700' : 'text-gray-900';
  return (
    <div className="card p-4">
      <p className="text-xs text-gray-500">{label}</p>
      <p className={`text-2xl font-bold ${color}`}>{value}</p>
    </div>
  );
}
