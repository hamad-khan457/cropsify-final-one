import { useCallback, useEffect, useState } from 'react';
import { formatDistanceToNow, format } from 'date-fns';
import toast from 'react-hot-toast';
import { supportApi } from '../api/supportApi';
import Badge, { roleBadge } from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import Spinner, { PageLoader } from '../components/ui/Spinner';
import Announcements from '../components/Announcements';

/**
 * Help & support (SRS Module 10 FE-8, FR10.11–FR10.13).
 *
 * Requests from landowners, managers and workers, urgent first and then
 * whoever has waited longest. Priority is set by the server from the topic the
 * user picked (raised by what they wrote) — not by keyword alone. Each request
 * carries what the phone reported about itself, so the first reply can be an
 * answer rather than "which phone, which version?".
 *
 * The FAQ tab edits the help centre the app shows before anyone writes in.
 */

const TABS = [
  { key: 'active',   label: 'Open' },
  { key: 'resolved', label: 'Resolved' },
  { key: 'faq',      label: 'FAQ' },
  { key: 'announcements', label: 'Announcements' },
];

const PRIORITY = { urgent: 'red', medium: 'amber', low: 'gray' };
const STATUS = {
  open:     { label: 'Waiting on us', variant: 'blue' },
  answered: { label: 'Waiting on user', variant: 'yellow' },
  resolved: { label: 'Resolved', variant: 'green' },
};
const TOPICS = {
  app_problem: 'App not working', account: 'Login & account', sync: 'Data not syncing',
  tasks: 'Tasks & jobs', attendance_wages: 'Attendance & wages', finance: 'Expenses & budgets',
  billing: 'Payment & plan', farm: 'Crops, map & weather', feedback: 'Idea or feedback', other: 'Something else',
};
const DIAGNOSTIC_LABELS = {
  device: 'Phone', os: 'System', appVersion: 'App version', role: 'Role', lang: 'Language',
  online: 'Online', lastSyncedAt: 'Last synced', pendingSync: 'Waiting to sync',
  failedSync: 'Refused by server', pushEnabled: 'Push on',
};

export default function Support() {
  const [tab, setTab] = useState('active');
  const [summary, setSummary] = useState(null);

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-xl font-bold text-gray-900">Help & support</h1>
        <p className="text-sm text-gray-500 mt-0.5">
          Requests from the app, and the help centre users see before they write in.
        </p>
      </header>

      {summary && (
        <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
          <Stat label="Waiting on us" value={summary.open} tone={summary.open > 0 ? 'blue' : 'gray'} />
          <Stat label="Urgent" value={summary.urgentOpen} tone={summary.urgentOpen > 0 ? 'red' : 'gray'} />
          <Stat label="Waiting on user" value={summary.answered} />
          <Stat
            label="Satisfaction (30 days)"
            value={summary.avgRating === null ? '—' : `${summary.avgRating} ★`}
            hint={`${summary.rated} rating${summary.rated === 1 ? '' : 's'}`}
          />
        </div>
      )}

      <div className="flex gap-1 border-b border-gray-200">
        {TABS.map((t) => (
          <button
            key={t.key}
            onClick={() => setTab(t.key)}
            className={`px-4 py-2 text-sm font-medium border-b-2 -mb-px transition ${
              tab === t.key ? 'border-primary-600 text-primary-700' : 'border-transparent text-gray-500 hover:text-gray-700'
            }`}
          >
            {t.label}
          </button>
        ))}
      </div>

      {tab === 'faq' ? <FaqEditor />
        : tab === 'announcements' ? <Announcements />
          : <Queue key={tab} status={tab} onSummary={setSummary} />}
    </div>
  );
}

// ── The queue ────────────────────────────────────────────────────────────────

function Queue({ status, onSummary }) {
  const [rows, setRows] = useState(null);
  const [q, setQ] = useState('');
  const [priority, setPriority] = useState('');
  const [openId, setOpenId] = useState(null);

  const load = useCallback(() => {
    supportApi.queue({ status, q: q || undefined, priority: priority || undefined })
      .then((d) => { setRows(d.tickets); onSummary(d.summary); })
      .catch((err) => toast.error(err.message));
  }, [status, q, priority, onSummary]);

  useEffect(() => {
    const t = setTimeout(load, 250); // typing in the search box
    return () => clearTimeout(t);
  }, [load]);

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap gap-3">
        <input
          value={q}
          onChange={(e) => setQ(e.target.value)}
          placeholder="Search subject, name, email or #number"
          className="flex-1 min-w-[220px] px-3 py-2 text-sm border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-primary-500"
        />
        <select
          value={priority}
          onChange={(e) => setPriority(e.target.value)}
          className="px-3 py-2 text-sm border border-gray-300 rounded-lg bg-white"
        >
          <option value="">All priorities</option>
          <option value="urgent">Urgent</option>
          <option value="medium">Medium</option>
          <option value="low">Low</option>
        </select>
      </div>

      {rows === null ? (
        <PageLoader />
      ) : rows.length === 0 ? (
        <Empty>{status === 'resolved' ? 'Nothing resolved yet.' : 'No requests waiting. 🎉'}</Empty>
      ) : (
        <div className="bg-white rounded-xl border border-gray-200 divide-y divide-gray-100">
          {rows.map((t) => (
            <button
              key={t.id}
              onClick={() => setOpenId(t.id)}
              className="w-full text-left px-5 py-4 hover:bg-gray-50 flex items-start gap-4"
            >
              <div className="flex-1 min-w-0">
                <div className="flex items-center gap-2 flex-wrap">
                  <span className="text-xs font-mono text-gray-400">#{t.ref}</span>
                  <Badge variant={PRIORITY[t.priority]} dot>{t.priority}</Badge>
                  <Badge variant={STATUS[t.status].variant}>{STATUS[t.status].label}</Badge>
                  <span className="text-xs text-gray-400">{TOPICS[t.topic] ?? t.topic}</span>
                </div>
                <p className="mt-1 text-sm font-semibold text-gray-900 truncate">{t.subject}</p>
                <p className="text-xs text-gray-500 mt-0.5">
                  {t.user_name} · <span className="capitalize">{t.user_role}</span>
                  {t.diagnostics?.appVersion ? ` · app ${t.diagnostics.appVersion}` : ''}
                </p>
              </div>
              <span className="text-xs text-gray-400 whitespace-nowrap">
                {formatDistanceToNow(new Date(t.last_message_at), { addSuffix: true })}
              </span>
            </button>
          ))}
        </div>
      )}

      {openId && (
        <TicketModal id={openId} onClose={() => setOpenId(null)} onChanged={load} />
      )}
    </div>
  );
}

function TicketModal({ id, onClose, onChanged }) {
  const [t, setT] = useState(null);
  const [reply, setReply] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    supportApi.ticket(id).then(setT).catch((err) => { toast.error(err.message); onClose(); });
  }, [id, onClose]);

  const act = async (fn, done) => {
    setBusy(true);
    try {
      setT(await fn());
      setReply('');
      toast.success(done);
      onChanged();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <Modal open onClose={onClose} size="xl" title={t ? `#${t.ref} — ${t.subject}` : 'Request'}>
      {!t ? (
        <div className="flex justify-center py-10"><Spinner /></div>
      ) : (
        <div className="grid lg:grid-cols-3 gap-6">
          <div className="lg:col-span-2 space-y-4">
            <div className="space-y-3 max-h-[46vh] overflow-y-auto pr-1">
              {t.messages.map((m) => (
                <div key={m.id} className={`flex ${m.from_staff ? 'justify-end' : 'justify-start'}`}>
                  <div className={`max-w-[85%] rounded-xl px-4 py-2.5 text-sm ${
                    m.from_staff ? 'bg-primary-600 text-white' : 'bg-gray-100 text-gray-900'}`}
                  >
                    <p className="whitespace-pre-wrap">{m.body}</p>
                    {m.attachment_id && <Photo attachmentId={m.attachment_id} />}
                    <p className={`mt-1 text-[11px] ${m.from_staff ? 'text-primary-100' : 'text-gray-400'}`}>
                      {m.from_staff ? 'Support' : m.author_name} · {format(new Date(m.created_at), 'd MMM, HH:mm')}
                    </p>
                  </div>
                </div>
              ))}
            </div>

            {t.status === 'resolved' && (
              <p className="text-sm text-gray-500">
                Resolved {format(new Date(t.resolved_at), 'd MMM yyyy')}
                {t.rating ? ` · rated ${t.rating}★${t.rating_note ? ` — “${t.rating_note}”` : ''}` : ' · not rated yet'}
              </p>
            )}

            <textarea
              value={reply}
              onChange={(e) => setReply(e.target.value)}
              rows={4}
              placeholder={t.status === 'resolved' ? 'Write to the user again…' : 'Write a reply — the user gets a notification and an email copy'}
              className="w-full px-3 py-2 text-sm border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-primary-500"
            />
            <div className="flex flex-wrap gap-3 justify-end">
              {t.status !== 'resolved' && (
                <button
                  disabled={busy}
                  onClick={() => act(() => supportApi.resolve(id, reply.trim() || undefined), 'Resolved — the user is asked to rate it')}
                  className="px-4 py-2 text-sm font-medium rounded-lg border border-gray-300 hover:bg-gray-50 disabled:opacity-50"
                >
                  {reply.trim() ? 'Send & resolve' : 'Resolve'}
                </button>
              )}
              <button
                disabled={busy || !reply.trim()}
                onClick={() => act(() => supportApi.reply(id, reply.trim()), 'Reply sent')}
                className="px-4 py-2 text-sm font-medium rounded-lg bg-primary-600 text-white hover:bg-primary-700 disabled:opacity-50"
              >
                Send reply
              </button>
            </div>
          </div>

          <aside className="space-y-4 text-sm">
            <Panel title="From">
              <p className="font-medium text-gray-900">{t.user_name}</p>
              <p className="text-gray-500">{t.user_email}</p>
              {t.user_phone && <p className="text-gray-500">{t.user_phone}</p>}
              <div className="mt-2"><Badge variant={roleBadge(t.user_role)}>{t.user_role}</Badge></div>
            </Panel>
            <Panel title="Request">
              <Row k="Topic" v={TOPICS[t.topic] ?? t.topic} />
              <Row k="Priority" v={<Badge variant={PRIORITY[t.priority]} dot>{t.priority}</Badge>} />
              <Row k="Status" v={STATUS[t.status].label} />
              <Row k="Opened" v={format(new Date(t.created_at), 'd MMM yyyy, HH:mm')} />
            </Panel>
            <Panel title="Phone details">
              {Object.keys(t.diagnostics ?? {}).length === 0 ? (
                <p className="text-gray-400">None sent.</p>
              ) : (
                Object.entries(t.diagnostics).map(([k, v]) => (
                  <Row key={k} k={DIAGNOSTIC_LABELS[k] ?? k} v={diagnosticValue(k, v)} />
                ))
              )}
            </Panel>
          </aside>
        </div>
      )}
    </Modal>
  );
}

function diagnosticValue(key, v) {
  if (typeof v === 'boolean') return v ? 'Yes' : 'No';
  if (key === 'lastSyncedAt') {
    const d = new Date(v);
    return Number.isNaN(d.getTime()) ? String(v) : formatDistanceToNow(d, { addSuffix: true });
  }
  return String(v);
}

function Photo({ attachmentId }) {
  const [url, setUrl] = useState(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    let made;
    supportApi.photoUrl(attachmentId)
      .then((u) => { made = u; setUrl(u); })
      .catch(() => setFailed(true));
    return () => made && URL.revokeObjectURL(made);
  }, [attachmentId]);
  if (failed) return <p className="mt-2 text-xs opacity-70">Photo could not be loaded.</p>;
  if (!url) return <div className="mt-2"><Spinner size="sm" /></div>;
  return (
    <a href={url} target="_blank" rel="noreferrer">
      <img src={url} alt="Sent with the request" className="mt-2 max-h-56 rounded-lg" />
    </a>
  );
}

// ── FAQ editor ───────────────────────────────────────────────────────────────

const CATEGORIES = {
  getting_started: 'Getting started', account: 'Login & account', tasks: 'Tasks & jobs',
  attendance_wages: 'Attendance & wages', finance: 'Expenses & budgets', billing: 'Payment & plan',
  farm: 'Crops, map & weather', app: 'Using the app',
};
const ROLES = ['landowner', 'manager', 'worker'];
const BLANK = {
  category: 'app', roles: [...ROLES], question: '', answer: '', questionUr: '', answerUr: '',
  sortOrder: 100, isPublished: true,
};

function FaqEditor() {
  const [faqs, setFaqs] = useState(null);
  const [editing, setEditing] = useState(null); // a FAQ row, or BLANK for a new one

  const load = useCallback(() => {
    supportApi.faqs().then(setFaqs).catch((err) => toast.error(err.message));
  }, []);
  useEffect(load, [load]);

  if (!faqs) return <PageLoader />;

  return (
    <div className="space-y-4">
      <div className="flex justify-between items-center">
        <p className="text-sm text-gray-500">
          {faqs.filter((f) => f.is_published).length} published · tagged by role, so workers never read about budgets.
        </p>
        <button
          onClick={() => setEditing(BLANK)}
          className="px-4 py-2 text-sm font-medium rounded-lg bg-primary-600 text-white hover:bg-primary-700"
        >
          Add FAQ
        </button>
      </div>

      <div className="bg-white rounded-xl border border-gray-200 divide-y divide-gray-100">
        {faqs.map((f) => (
          <button
            key={f.id}
            onClick={() => setEditing(f)}
            className={`w-full text-left px-5 py-3.5 hover:bg-gray-50 ${f.is_published ? '' : 'opacity-50'}`}
          >
            <div className="flex items-center gap-2 flex-wrap">
              <span className="text-xs text-gray-400">{CATEGORIES[f.category] ?? f.category}</span>
              {f.roles.map((r) => <Badge key={r} variant={roleBadge(r)}>{r}</Badge>)}
              {f.question_ur && <Badge variant="purple">اردو</Badge>}
              {!f.is_published && <Badge>hidden</Badge>}
            </div>
            <p className="mt-1 text-sm font-medium text-gray-900">{f.question}</p>
          </button>
        ))}
      </div>

      {editing && (
        <FaqModal faq={editing} onClose={() => setEditing(null)} onSaved={() => { setEditing(null); load(); }} />
      )}
    </div>
  );
}

function FaqModal({ faq, onClose, onSaved }) {
  const isNew = !faq.id;
  const [f, setF] = useState(isNew ? BLANK : {
    category: faq.category, roles: faq.roles, question: faq.question, answer: faq.answer,
    questionUr: faq.question_ur ?? '', answerUr: faq.answer_ur ?? '',
    sortOrder: faq.sort_order, isPublished: faq.is_published,
  });
  const [errors, setErrors] = useState({});
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value });

  const save = async () => {
    // Checked here: the API client keeps only the message of a 422, not its fields.
    const found = {
      ...(f.roles.length === 0 && { roles: 'Choose at least one role' }),
      ...(f.question.trim().length < 3 && { question: 'Write the question (3+ characters)' }),
      ...(f.answer.trim().length < 3 && { answer: 'Write the answer (3+ characters)' }),
    };
    setErrors(found);
    if (Object.keys(found).length) return;
    setBusy(true);
    const body = { ...f, sortOrder: Number(f.sortOrder) || 0, questionUr: f.questionUr || null, answerUr: f.answerUr || null };
    try {
      if (isNew) await supportApi.createFaq(body);
      else await supportApi.updateFaq(faq.id, body);
      toast.success(isNew ? 'FAQ added' : 'FAQ saved');
      onSaved();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  };

  const toggleRole = (r) => setF({ ...f, roles: f.roles.includes(r) ? f.roles.filter((x) => x !== r) : [...f.roles, r] });

  return (
    <Modal open onClose={onClose} size="lg" title={isNew ? 'Add FAQ' : 'Edit FAQ'}>
      <div className="space-y-4 text-sm">
        <div className="grid grid-cols-2 gap-4">
          <Field label="Category" error={errors.category}>
            <select value={f.category} onChange={set('category')} className={input}>
              {Object.entries(CATEGORIES).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
            </select>
          </Field>
          <Field label="Order (lower shows first)">
            <input type="number" value={f.sortOrder} onChange={set('sortOrder')} className={input} />
          </Field>
        </div>
        <Field label="Shown to" error={errors.roles}>
          <div className="flex gap-4">
            {ROLES.map((r) => (
              <label key={r} className="flex items-center gap-2 capitalize">
                <input type="checkbox" checked={f.roles.includes(r)} onChange={() => toggleRole(r)} />
                {r}
              </label>
            ))}
          </div>
        </Field>
        <Field label="Question" error={errors.question}>
          <input value={f.question} onChange={set('question')} className={input} />
        </Field>
        <Field label="Answer" error={errors.answer}>
          <textarea value={f.answer} onChange={set('answer')} rows={4} className={input} />
        </Field>
        <Field label="Question in Urdu (shown in the worker app)">
          <input dir="rtl" value={f.questionUr} onChange={set('questionUr')} className={input} />
        </Field>
        <Field label="Answer in Urdu">
          <textarea dir="rtl" value={f.answerUr} onChange={set('answerUr')} rows={3} className={input} />
        </Field>
        <label className="flex items-center gap-2">
          <input type="checkbox" checked={f.isPublished} onChange={(e) => setF({ ...f, isPublished: e.target.checked })} />
          Published — untick to hide it from the app without losing it
        </label>
        <div className="flex justify-end gap-3 pt-2">
          <button onClick={onClose} className="px-4 py-2 rounded-lg border border-gray-300 hover:bg-gray-50">Cancel</button>
          <button
            disabled={busy}
            onClick={save}
            className="px-4 py-2 font-medium rounded-lg bg-primary-600 text-white hover:bg-primary-700 disabled:opacity-50"
          >
            {busy ? 'Saving…' : 'Save'}
          </button>
        </div>
      </div>
    </Modal>
  );
}

// ── Small pieces ─────────────────────────────────────────────────────────────

const input = 'w-full px-3 py-2 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-primary-500';

function Field({ label, error, children }) {
  return (
    <div>
      <p className="mb-1 text-xs font-medium text-gray-600">{label}</p>
      {children}
      {error && <p className="mt-1 text-xs text-red-600">{error}</p>}
    </div>
  );
}

function Stat({ label, value, hint, tone = 'gray' }) {
  const tones = { gray: 'text-gray-900', blue: 'text-blue-700', red: 'text-red-700' };
  return (
    <div className="bg-white rounded-xl border border-gray-200 px-5 py-4">
      <p className="text-xs font-medium text-gray-500">{label}</p>
      <p className={`mt-1 text-2xl font-bold ${tones[tone]}`}>{value}</p>
      {hint && <p className="text-xs text-gray-400 mt-0.5">{hint}</p>}
    </div>
  );
}

function Panel({ title, children }) {
  return (
    <div className="rounded-xl border border-gray-200 p-4">
      <p className="text-xs font-semibold uppercase tracking-wide text-gray-400 mb-2">{title}</p>
      {children}
    </div>
  );
}

function Row({ k, v }) {
  return (
    <div className="flex justify-between gap-3 py-0.5">
      <span className="text-gray-500">{k}</span>
      <span className="text-gray-900 text-right">{v}</span>
    </div>
  );
}

function Empty({ children }) {
  return <p className="text-sm text-gray-400 py-10 text-center">{children}</p>;
}
