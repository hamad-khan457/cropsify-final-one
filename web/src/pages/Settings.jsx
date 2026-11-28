import { useCallback, useEffect, useState } from 'react';
import { format } from 'date-fns';
import toast from 'react-hot-toast';
import { adminApi } from '../api/adminApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import { PageLoader } from '../components/ui/Spinner';

/**
 * System configuration (SRS M10 FE-3).
 *
 * Feature flags and parameters the platform reads at run time. Each has a
 * default in the server's code, so "default" here means nobody has changed it.
 * Every change needs a reason and is kept in an append-only history.
 *
 * API keys are deliberately not editable here. They live only in the server's
 * .env; this page shows whether each integration is configured and answers a
 * live check, and never shows or accepts a key.
 */
const STATUS = {
  ok:        { label: 'Working', variant: 'green' },
  failed:    { label: 'Check failed', variant: 'red' },
  missing:   { label: 'Not configured', variant: 'gray' },
  not_used:  { label: 'Not in use', variant: 'gray' },
};

export default function Settings() {
  const [settings, setSettings] = useState(null);
  const [editing, setEditing] = useState(null);
  const [history, setHistory] = useState(null);

  const load = useCallback(() => {
    adminApi.getSettings().then(setSettings).catch((err) => toast.error(err.message));
    adminApi.settingHistory().then(setHistory).catch(() => setHistory([]));
  }, []);

  useEffect(() => { load(); }, [load]);

  if (!settings) return <PageLoader />;
  const groups = [...new Set(settings.map((s) => s.group))];

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-xl font-bold text-gray-900">System settings</h1>
        <p className="text-sm text-gray-500 mt-0.5">
          Feature flags and parameters. Changes take effect within 30 seconds and are recorded with your reason.
        </p>
      </header>

      {groups.map((g) => (
        <section key={g} className="card overflow-hidden">
          <h2 className="px-5 py-3 border-b border-gray-200 font-semibold text-gray-900">{g}</h2>
          <div className="divide-y divide-gray-100">
            {settings.filter((s) => s.group === g).map((s) => (
              <div key={s.key} className="px-5 py-3 flex flex-wrap items-center gap-4">
                <div className="flex-1 min-w-[220px]">
                  <p className="text-sm font-medium text-gray-900">{s.label}</p>
                  <p className="text-xs text-gray-500">{s.description}</p>
                  <p className="text-[11px] text-gray-400 mt-0.5">
                    {s.isDefault ? 'Default' : `Changed ${format(new Date(s.updatedAt), 'dd MMM yyyy')}${s.updatedBy ? ` by ${s.updatedBy}` : ''}`}
                  </p>
                </div>
                <Value setting={s} />
                <button className="btn-secondary text-sm" onClick={() => setEditing(s)}>Change</button>
              </div>
            ))}
          </div>
        </section>
      ))}

      <Integrations />

      <section className="card overflow-hidden">
        <h2 className="px-5 py-3 border-b border-gray-200 font-semibold text-gray-900">Change history</h2>
        {!history ? <PageLoader /> : history.length === 0 ? (
          <p className="px-5 py-6 text-sm text-gray-400">No setting has been changed yet.</p>
        ) : (
          <table className="w-full text-sm">
            <tbody className="divide-y divide-gray-100">
              {history.map((h) => (
                <tr key={h.id} className="align-top">
                  <td className="px-5 py-2 text-xs text-gray-500 whitespace-nowrap">{format(new Date(h.changed_at), 'dd MMM yyyy, HH:mm')}</td>
                  <td className="px-2 py-2 font-mono text-xs">{h.key}</td>
                  <td className="px-2 py-2 text-xs">{show(h.old_value)} → <strong>{show(h.new_value)}</strong></td>
                  <td className="px-2 py-2 text-gray-700">{h.reason}</td>
                  <td className="px-5 py-2 text-xs text-gray-400">{h.changed_by_email}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>

      {editing && <EditModal setting={editing} onClose={() => setEditing(null)} onSaved={() => { setEditing(null); load(); }} />}
    </div>
  );
}

const show = (v) => (v === null || v === undefined ? 'default' : typeof v === 'boolean' ? (v ? 'on' : 'off') : String(v));

function Value({ setting: s }) {
  if (s.kind === 'flag') return <Badge variant={s.value ? 'green' : 'gray'} dot>{s.value ? 'On' : 'Off'}</Badge>;
  return <span className="text-sm font-semibold text-gray-900">{s.value} <span className="font-normal text-gray-500">{s.unit}</span></span>;
}

function EditModal({ setting: s, onClose, onSaved }) {
  const [value, setValue] = useState(s.value);
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);

  async function submit(e) {
    e.preventDefault();
    if (reason.trim().length < 5) return toast.error('Give a reason of at least 5 characters');
    const v = s.kind === 'flag' ? value : Number(value);
    if (s.kind !== 'flag' && (!Number.isInteger(v) || v < s.min || v > s.max)) {
      return toast.error(`Enter a whole number from ${s.min} to ${s.max}`);
    }
    setBusy(true);
    try {
      await adminApi.updateSetting(s.key, v, reason.trim());
      toast.success(`${s.label} saved`);
      onSaved();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open onClose={onClose} title={s.label} size="sm">
      <form onSubmit={submit} className="space-y-4">
        <p className="text-sm text-gray-600">{s.description}</p>
        {s.kind === 'flag' ? (
          <div className="flex gap-4 text-sm">
            {[true, false].map((v) => (
              <label key={String(v)} className="flex items-center gap-2">
                <input type="radio" checked={value === v} onChange={() => setValue(v)} /> {v ? 'On' : 'Off'}
              </label>
            ))}
          </div>
        ) : (
          <label className="block text-sm">
            <span className="block text-gray-600 mb-1">Value ({s.min}–{s.max} {s.unit}) · default {s.default}</span>
            <input type="number" className="input" min={s.min} max={s.max} value={value} onChange={(e) => setValue(e.target.value)} />
          </label>
        )}
        <label className="block text-sm">
          <span className="block text-gray-600 mb-1">Reason (goes to the audit log)</span>
          <textarea className="input min-h-[80px]" value={reason} onChange={(e) => setReason(e.target.value)} maxLength={500} />
        </label>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          <button type="submit" className="btn-primary" disabled={busy}>{busy ? 'Saving…' : 'Save'}</button>
        </div>
      </form>
    </Modal>
  );
}

function Integrations() {
  const [rows, setRows] = useState(null);
  const [checking, setChecking] = useState(false);

  const check = useCallback(() => {
    setChecking(true);
    adminApi.integrations()
      .then(setRows)
      .catch((err) => toast.error(err.message))
      .finally(() => setChecking(false));
  }, []);

  useEffect(() => { check(); }, [check]);

  return (
    <section className="card overflow-hidden">
      <div className="px-5 py-3 border-b border-gray-200 flex items-center justify-between">
        <div>
          <h2 className="font-semibold text-gray-900">Integrations</h2>
          <p className="text-xs text-gray-500">Keys are set only in the server&apos;s .env file and are never shown here.</p>
        </div>
        <button className="btn-secondary text-sm" onClick={check} disabled={checking}>{checking ? 'Checking…' : 'Check again'}</button>
      </div>
      {!rows ? <PageLoader /> : (
        <div className="divide-y divide-gray-100">
          {rows.map((i) => {
            const st = STATUS[i.status] ?? { label: i.status, variant: 'gray' };
            return (
              <div key={i.key} className="px-5 py-3 flex flex-wrap items-center gap-3">
                <div className="flex-1 min-w-[220px]">
                  <p className="text-sm font-medium text-gray-900">{i.label}</p>
                  <p className="text-xs text-gray-500">{i.detail}{i.ms !== undefined && ` · ${i.ms} ms`}</p>
                  <p className="text-[11px] text-gray-400 font-mono">{i.envVars.join(' · ')}</p>
                </div>
                <Badge variant={st.variant} dot>{st.label}</Badge>
              </div>
            );
          })}
        </div>
      )}
    </section>
  );
}
