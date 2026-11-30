import { useState } from 'react';
import toast from 'react-hot-toast';
import { format, subDays } from 'date-fns';
import { adminApi } from '../api/adminApi';
import Modal from './ui/Modal';

/**
 * Download a dataset as CSV or PDF (FE-9, FR10.5).
 *
 * The date range is applied by the server in SQL, in Pakistan time, and every
 * download is written to the audit log with what was taken. CNIC is masked in
 * every format.
 */
const LABELS = { users: 'Users', finance: 'Finance', tasks: 'Tasks', kpis: 'Platform KPIs' };

export default function ExportButton({ dataset, label = 'Export', className = 'btn-secondary' }) {
  const today = format(new Date(), 'yyyy-MM-dd');
  const [open, setOpen] = useState(false);
  const [from, setFrom] = useState(format(subDays(new Date(), 29), 'yyyy-MM-dd'));
  const [to, setTo] = useState(today);
  const [fmt, setFmt] = useState('csv');
  const [busy, setBusy] = useState(false);

  async function download() {
    if (from > to) return toast.error('The start date must be on or before the end date');
    setBusy(true);
    try {
      const { rows } = await adminApi.exportData({ dataset, from, to, format: fmt });
      toast.success(`${LABELS[dataset]} exported — ${rows} row${rows === 1 ? '' : 's'}`);
      setOpen(false);
    } catch (err) {
      toast.error(err.message.includes('422')
        ? 'Choose a range of at most one year'
        : err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <button type="button" className={`${className} h-11 px-5`} onClick={() => setOpen(true)}>
        <DownloadIcon className="w-[15px] h-[15px]" />
        {label}
      </button>
      <Modal open={open} onClose={() => setOpen(false)} title={`Export ${LABELS[dataset]}`} size="sm">
        <div className="space-y-4">
          <div className="grid grid-cols-2 gap-3">
            <label className="text-sm">
              <span className="label">From</span>
              <input type="date" className="input" value={from} max={to} onChange={(e) => setFrom(e.target.value)} />
            </label>
            <label className="text-sm">
              <span className="label">To</span>
              <input type="date" className="input" value={to} max={today} onChange={(e) => setTo(e.target.value)} />
            </label>
          </div>
          <div className="flex gap-4 text-sm">
            {['csv', 'pdf'].map((f) => (
              <label key={f} className="flex items-center gap-2">
                <input type="radio" name="format" checked={fmt === f} onChange={() => setFmt(f)} />
                {f.toUpperCase()}
              </label>
            ))}
          </div>
          <p className="text-xs text-gray-500">
            Dates are Pakistan time. CNIC numbers are masked. This download is recorded in the audit log.
            {fmt === 'pdf' && ' Long text is shortened in the PDF — the CSV has every cell in full.'}
          </p>
          <div className="flex justify-end gap-2">
            <button type="button" className="btn-secondary" onClick={() => setOpen(false)}>Cancel</button>
            <button type="button" className="btn-primary" onClick={download} disabled={busy}>
              {busy ? 'Preparing…' : 'Download'}
            </button>
          </div>
        </div>
      </Modal>
    </>
  );
}

function DownloadIcon({ className }) {
  return (
    <svg aria-hidden="true" className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.7}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M4 16v2a2 2 0 002 2h12a2 2 0 002-2v-2M7 10l5 5m0 0l5-5m-5 5V4" />
    </svg>
  );
}
