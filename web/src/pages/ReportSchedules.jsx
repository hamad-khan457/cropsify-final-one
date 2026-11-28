import { useCallback, useEffect, useState } from 'react';
import { format } from 'date-fns';
import toast from 'react-hot-toast';
import { adminApi } from '../api/adminApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import ExportButton from '../components/ExportButton';
import { PageLoader } from '../components/ui/Spinner';

/**
 * Data export and scheduled reports (FE-9, FR10.5).
 *
 * A schedule emails a dataset weekly (Monday 08:00 PKT, covering the previous
 * seven days) or monthly (the 1st, covering the previous month). The job that
 * sends them shows on the dashboard's System health like every other job, so a
 * report that silently stopped would show as stale there.
 */
const DATASETS = { users: 'Users', finance: 'Finance', tasks: 'Tasks', kpis: 'Platform KPIs' };

export default function ReportSchedules() {
  const [rows, setRows] = useState(null);
  const [creating, setCreating] = useState(false);
  const [disabling, setDisabling] = useState(null);

  const load = useCallback(() => {
    adminApi.reportSchedules().then(setRows).catch((err) => toast.error(err.message));
  }, []);
  useEffect(() => { load(); }, [load]);

  return (
    <div className="space-y-6">
      <header className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h1 className="text-xl font-bold text-gray-900">Reports & export</h1>
          <p className="text-sm text-gray-500 mt-0.5">
            Download a dataset now, or have it emailed on a schedule. CNIC numbers are always masked.
          </p>
        </div>
        <button className="btn-primary" onClick={() => setCreating(true)}>Schedule a report</button>
      </header>

      <section className="card p-5">
        <h2 className="font-semibold text-gray-900 mb-3">Download now</h2>
        <div className="flex flex-wrap gap-2">
          {Object.entries(DATASETS).map(([k, label]) => <ExportButton key={k} dataset={k} label={label} />)}
        </div>
      </section>

      <section className="card overflow-hidden">
        <h2 className="px-5 py-3 border-b border-gray-200 font-semibold text-gray-900">Schedules</h2>
        {!rows ? <PageLoader /> : rows.length === 0 ? (
          <p className="px-5 py-6 text-sm text-gray-400">No reports are scheduled.</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="bg-gray-50 border-b border-gray-200 text-left text-xs font-semibold text-gray-500 uppercase">
                  <th className="px-5 py-2">Report</th><th className="px-2 py-2">Recipients</th>
                  <th className="px-2 py-2">Next</th><th className="px-2 py-2">Last sent</th><th className="px-5 py-2" />
                </tr>
              </thead>
              <tbody className="divide-y divide-gray-100">
                {rows.map((s) => (
                  <tr key={s.id} className={s.is_active ? '' : 'opacity-50'}>
                    <td className="px-5 py-3">
                      <p className="font-medium text-gray-900">{DATASETS[s.dataset]} · {s.format.toUpperCase()}</p>
                      <p className="text-xs text-gray-500 capitalize">{s.frequency}</p>
                    </td>
                    <td className="px-2 py-3 text-xs text-gray-600">{s.recipients.join(', ')}</td>
                    <td className="px-2 py-3 text-xs text-gray-600">
                      {s.is_active ? format(new Date(s.next_due_at), 'dd MMM, HH:mm') : <Badge>Off</Badge>}
                    </td>
                    <td className="px-2 py-3 text-xs">
                      {s.last_error
                        ? <span className="text-red-600" title={s.last_error}>Failed — {s.last_error.slice(0, 60)}</span>
                        : s.last_sent_at ? format(new Date(s.last_sent_at), 'dd MMM, HH:mm') : <span className="text-gray-400">Not yet</span>}
                    </td>
                    <td className="px-5 py-3 text-right">
                      {s.is_active && <button className="btn-ghost text-sm" onClick={() => setDisabling(s)}>Switch off</button>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {creating && <CreateModal onClose={() => setCreating(false)} onSaved={() => { setCreating(false); load(); }} />}
      {disabling && <DisableModal schedule={disabling} onClose={() => setDisabling(null)} onSaved={() => { setDisabling(null); load(); }} />}
    </div>
  );
}

function CreateModal({ onClose, onSaved }) {
  const [form, setForm] = useState({ dataset: 'kpis', format: 'csv', frequency: 'weekly', recipients: '' });
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setForm((f) => ({ ...f, [k]: e.target.value }));

  async function submit(e) {
    e.preventDefault();
    const recipients = form.recipients.split(/[,\s]+/).map((r) => r.trim()).filter(Boolean);
    if (!recipients.length) return toast.error('Add at least one email address');
    setBusy(true);
    try {
      await adminApi.createReportSchedule({ ...form, recipients });
      toast.success('Report scheduled');
      onSaved();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open onClose={onClose} title="Schedule a report" size="sm">
      <form onSubmit={submit} className="space-y-4 text-sm">
        <label className="block">
          <span className="block text-gray-600 mb-1">Dataset</span>
          <select className="input" value={form.dataset} onChange={set('dataset')}>
            {Object.entries(DATASETS).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
          </select>
        </label>
        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="block text-gray-600 mb-1">Every</span>
            <select className="input" value={form.frequency} onChange={set('frequency')}>
              <option value="weekly">Week (Monday)</option>
              <option value="monthly">Month (1st)</option>
            </select>
          </label>
          <label className="block">
            <span className="block text-gray-600 mb-1">Format</span>
            <select className="input" value={form.format} onChange={set('format')}>
              <option value="csv">CSV</option>
              <option value="pdf">PDF</option>
            </select>
          </label>
        </div>
        <label className="block">
          <span className="block text-gray-600 mb-1">Send to (up to 10 addresses)</span>
          <textarea className="input min-h-[70px]" value={form.recipients} onChange={set('recipients')} placeholder="ops@example.com, owner@example.com" />
        </label>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          <button type="submit" className="btn-primary" disabled={busy}>{busy ? 'Saving…' : 'Schedule'}</button>
        </div>
      </form>
    </Modal>
  );
}

function DisableModal({ schedule, onClose, onSaved }) {
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);

  async function submit(e) {
    e.preventDefault();
    if (reason.trim().length < 5) return toast.error('Give a reason of at least 5 characters');
    setBusy(true);
    try {
      await adminApi.disableReportSchedule(schedule.id, reason.trim());
      toast.success('Schedule switched off');
      onSaved();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open onClose={onClose} title="Switch off this schedule?" size="sm">
      <form onSubmit={submit} className="space-y-4 text-sm">
        <p className="text-gray-600">{DATASETS[schedule.dataset]} ({schedule.frequency}) to {schedule.recipients.join(', ')} will stop being sent.</p>
        <label className="block">
          <span className="block text-gray-600 mb-1">Reason (goes to the audit log)</span>
          <textarea className="input min-h-[70px]" value={reason} onChange={(e) => setReason(e.target.value)} maxLength={500} />
        </label>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          <button type="submit" className="btn-danger" disabled={busy}>{busy ? 'Saving…' : 'Switch off'}</button>
        </div>
      </form>
    </Modal>
  );
}
