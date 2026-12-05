import { useCallback, useEffect, useState } from 'react';
import { format } from 'date-fns';
import toast from 'react-hot-toast';
import { adminApi } from '../api/adminApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import ExportButton from '../components/ExportButton';
import { PageLoader } from '../components/ui/Spinner';
import PageHeader from '../components/ui/PageHeader';
import Panel from '../components/ui/Panel';

/**
 * Data export and scheduled reports (FE-9, FR10.5).
 *
 * A schedule emails a dataset weekly (Monday 08:00 PKT, covering the previous
 * seven days) or monthly (the 1st, covering the previous month). The job that
 * sends them shows on the dashboard's System health like every other job, so a
 * report that silently stopped would show as stale there.
 */
const DATASETS = { users: 'Users', finance: 'Finance', tasks: 'Tasks', kpis: 'Platform KPIs' };
const DATASET_HINTS = {
  users:   'Every account with its role and status. CNIC numbers are masked.',
  finance: 'Expense claims across all accounts, with their review status.',
  tasks:   'Tasks across all farms, with where they came from and how they ended.',
  kpis:    'The headline platform figures for the chosen dates.',
};

export default function ReportSchedules() {
  const [rows, setRows] = useState(null);
  const [creating, setCreating] = useState(false);
  const [disabling, setDisabling] = useState(null);

  const load = useCallback(() => {
    adminApi.reportSchedules().then(setRows).catch((err) => toast.error(err.message));
  }, []);
  useEffect(() => { load(); }, [load]);

  return (
    <div className="flex flex-col gap-10">
      <PageHeader
        title="Reports & export"
        description="Download a dataset now, or have it emailed on a schedule. CNIC numbers are always masked."
      >
        <button className="btn-primary h-11 px-5" onClick={() => setCreating(true)}>Schedule a report</button>
      </PageHeader>

      <section>
        <div className="heading-pill mb-4">
          <span className="heading-pill-icon"><DownloadNowIcon className="w-5 h-5" /></span>
          <h2 className="heading-pill-text">Download now</h2>
        </div>
        <div className="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-5">
          {Object.entries(DATASETS).map(([k, label]) => (
            <div key={k} className="card p-6 flex flex-col transition hover:-translate-y-0.5 hover:border-forest/30">
              <span className="w-12 h-12 inline-flex items-center justify-center rounded-[15px] bg-sage-soft border border-forest/15 text-forest-deep">
                <SheetIcon className="w-6 h-6" />
              </span>
              <h3 className="mt-4 font-serif text-[1.25rem] leading-tight text-forest-deep">{label}</h3>
              <p className="mt-2 flex-1 text-[0.96rem] leading-relaxed text-muted">{DATASET_HINTS[k]}</p>
              <div className="mt-5">
                <ExportButton dataset={k} label="Download" />
              </div>
            </div>
          ))}
        </div>
      </section>

      <Panel
        eyebrow="Emailed automatically"
        title="Schedules"
        subtitle={rows ? `${rows.filter((s) => s.is_active).length} active` : undefined}
        flush
      >
        {!rows ? <PageLoader /> : rows.length === 0 ? (
          <p className="px-6 py-10 text-sm text-muted text-center">
            No reports are scheduled. Use <b className="text-ink font-semibold">Schedule a report</b> to have one emailed daily, weekly or monthly.
          </p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-[1rem]">
              <thead>
                <tr className="border-b border-line">
                  <th className="th pl-6">Report</th><th className="th">Recipients</th>
                  <th className="th">Next</th><th className="th">Last sent</th><th className="th pr-6" />
                </tr>
              </thead>
              <tbody className="divide-y divide-line-soft">
                {rows.map((s) => (
                  <tr key={s.id} className={s.is_active ? '' : 'opacity-50'}>
                    <td className="pl-6 pr-3 py-3.5">
                      <p className="font-medium">{DATASETS[s.dataset]} · {s.format.toUpperCase()}</p>
                      <p className="text-xs text-muted capitalize">{s.frequency}</p>
                    </td>
                    <td className="px-3 py-3.5 text-xs text-muted">{s.recipients.join(', ')}</td>
                    <td className="px-3 py-3.5 text-xs text-muted">
                      {s.is_active ? format(new Date(s.next_due_at), 'dd MMM, HH:mm') : <Badge>Off</Badge>}
                    </td>
                    <td className="px-3 py-3.5 text-xs">
                      {s.last_error
                        ? <span className="text-clay" title={s.last_error}>Failed — {s.last_error.slice(0, 60)}</span>
                        : s.last_sent_at ? format(new Date(s.last_sent_at), 'dd MMM, HH:mm') : <span className="text-gray-400">Not yet</span>}
                    </td>
                    <td className="pl-3 pr-6 py-3.5 text-right">
                      {s.is_active && <button className="btn-ghost" onClick={() => setDisabling(s)}>Switch off</button>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Panel>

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

function DownloadNowIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round">
      <path d="M12 4v11m0 0l-4-4m4 4l4-4M4 17v1a2 2 0 002 2h12a2 2 0 002-2v-1" />
    </svg>
  );
}
function SheetIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.9} strokeLinecap="round" strokeLinejoin="round">
      <path d="M14 3H7a2 2 0 00-2 2v14a2 2 0 002 2h10a2 2 0 002-2V8l-5-5z" /><path d="M14 3v5h5M9 13h6M9 17h6" />
    </svg>
  );
}
