import { useCallback, useEffect, useState } from 'react';
import { format } from 'date-fns';
import toast from 'react-hot-toast';
import { adminApi } from '../api/adminApi';
import Badge from './ui/Badge';
import Modal from './ui/Modal';
import { PageLoader } from './ui/Spinner';

/**
 * Announcements (FR10.14), the Announcements tab of Help & support.
 *
 * A notice to one or more roles for a window of time: pushed when the window
 * opens, and shown as a banner in the app until it ends or the user dismisses
 * it. Workers see the Urdu text when one is written. Nothing is deleted —
 * ending one early is recorded with a reason.
 */
const STATUS = { active: 'green', scheduled: 'blue', ended: 'gray' };
const ROLES = [['landowner', 'Landowners'], ['manager', 'Managers'], ['worker', 'Workers']];

export default function Announcements() {
  const [rows, setRows] = useState(null);
  const [creating, setCreating] = useState(false);
  const [ending, setEnding] = useState(null);

  const load = useCallback(() => {
    adminApi.announcements().then(setRows).catch((err) => toast.error(err.message));
  }, []);
  useEffect(() => { load(); }, [load]);

  return (
    <div className="space-y-4">
      <div className="flex justify-end">
        <button className="btn-primary" onClick={() => setCreating(true)}>New announcement</button>
      </div>
      {!rows ? <PageLoader /> : rows.length === 0 ? (
        <div className="card p-10 text-center text-sm text-gray-400">No announcements yet.</div>
      ) : (
        <div className="space-y-3">
          {rows.map((a) => (
            <div key={a.id} className="card p-4">
              <div className="flex flex-wrap items-center gap-2 mb-2">
                <Badge variant={STATUS[a.status]} dot>{a.status}</Badge>
                {a.target_roles.map((r) => <Badge key={r}>{r}</Badge>)}
                <span className="text-xs text-gray-400 ml-auto">
                  {format(new Date(a.starts_at), 'dd MMM yyyy, HH:mm')}
                  {a.ends_at && ` → ${format(new Date(a.ends_at), 'dd MMM yyyy, HH:mm')}`}
                </span>
              </div>
              <p className="font-semibold text-gray-900">{a.title}</p>
              <p className="text-sm text-gray-700 whitespace-pre-wrap">{a.body}</p>
              {a.body_ur && <p dir="rtl" className="text-sm text-gray-700 mt-1 whitespace-pre-wrap">{a.body_ur}</p>}
              <div className="flex items-center justify-between mt-3 text-xs text-gray-500">
                <span>Notified {a.notified} · dismissed by {a.dismissed}{a.created_by_email && ` · ${a.created_by_email}`}</span>
                {a.status !== 'ended' && (
                  <button className="btn-ghost text-sm" onClick={() => setEnding(a)}>End now</button>
                )}
              </div>
            </div>
          ))}
        </div>
      )}
      {creating && <CreateModal onClose={() => setCreating(false)} onSaved={() => { setCreating(false); load(); }} />}
      {ending && <EndModal announcement={ending} onClose={() => setEnding(null)} onSaved={() => { setEnding(null); load(); }} />}
    </div>
  );
}

function CreateModal({ onClose, onSaved }) {
  const [form, setForm] = useState({ title: '', body: '', bodyUr: '', roles: ['landowner', 'manager', 'worker'], startsAt: '', endsAt: '' });
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setForm((f) => ({ ...f, [k]: e.target.value }));
  const toggle = (r) => setForm((f) => ({ ...f, roles: f.roles.includes(r) ? f.roles.filter((x) => x !== r) : [...f.roles, r] }));

  async function submit(e) {
    e.preventDefault();
    if (!form.roles.length) return toast.error('Choose who it is for');
    const startsLater = form.startsAt && new Date(form.startsAt) > new Date();
    if (!startsLater && !window.confirm(`This is pushed now to every ${form.roles.join(', ')} account. Publish?`)) return;
    setBusy(true);
    try {
      const res = await adminApi.publishAnnouncement({
        title: form.title, body: form.body, bodyUr: form.bodyUr || undefined, targetRoles: form.roles,
        startsAt: form.startsAt ? new Date(form.startsAt).toISOString() : undefined,
        endsAt: form.endsAt ? new Date(form.endsAt).toISOString() : undefined,
      });
      toast.success(res.message);
      onSaved();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open onClose={onClose} title="New announcement" size="lg">
      <form onSubmit={submit} className="space-y-4 text-sm">
        <label className="block">
          <span className="block text-gray-600 mb-1">Title</span>
          <input className="input" value={form.title} onChange={set('title')} maxLength={140} required />
        </label>
        <label className="block">
          <span className="block text-gray-600 mb-1">Message (English)</span>
          <textarea className="input min-h-[90px]" value={form.body} onChange={set('body')} maxLength={2000} required />
        </label>
        <label className="block">
          <span className="block text-gray-600 mb-1">Message (Urdu) — what workers see; English is shown if empty</span>
          <textarea dir="rtl" className="input min-h-[90px]" value={form.bodyUr} onChange={set('bodyUr')} maxLength={2000} />
        </label>
        <div className="flex gap-4">
          {ROLES.map(([r, l]) => (
            <label key={r} className="flex items-center gap-2">
              <input type="checkbox" checked={form.roles.includes(r)} onChange={() => toggle(r)} /> {l}
            </label>
          ))}
        </div>
        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="block text-gray-600 mb-1">Starts (empty = now)</span>
            <input type="datetime-local" className="input" value={form.startsAt} onChange={set('startsAt')} />
          </label>
          <label className="block">
            <span className="block text-gray-600 mb-1">Ends (empty = until ended)</span>
            <input type="datetime-local" className="input" value={form.endsAt} onChange={set('endsAt')} />
          </label>
        </div>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          <button type="submit" className="btn-primary" disabled={busy}>{busy ? 'Publishing…' : 'Publish'}</button>
        </div>
      </form>
    </Modal>
  );
}

function EndModal({ announcement, onClose, onSaved }) {
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);

  async function submit(e) {
    e.preventDefault();
    if (reason.trim().length < 5) return toast.error('Give a reason of at least 5 characters');
    setBusy(true);
    try {
      await adminApi.endAnnouncement(announcement.id, reason.trim());
      toast.success('Announcement ended');
      onSaved();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open onClose={onClose} title="End this announcement?" size="sm">
      <form onSubmit={submit} className="space-y-4 text-sm">
        <p className="text-gray-600">&ldquo;{announcement.title}&rdquo; stops showing in the app at once. It stays in this list.</p>
        <label className="block">
          <span className="block text-gray-600 mb-1">Reason (goes to the audit log)</span>
          <textarea className="input min-h-[70px]" value={reason} onChange={(e) => setReason(e.target.value)} maxLength={500} />
        </label>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          <button type="submit" className="btn-danger" disabled={busy}>{busy ? 'Ending…' : 'End now'}</button>
        </div>
      </form>
    </Modal>
  );
}
