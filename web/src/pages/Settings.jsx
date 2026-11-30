import { useCallback, useEffect, useState } from 'react';
import { format } from 'date-fns';
import toast from 'react-hot-toast';
import { adminApi } from '../api/adminApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import PageHeader from '../components/ui/PageHeader';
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
  missing:   { label: 'Not configured', variant: 'amber' },
  not_used:  { label: 'Not in use', variant: 'gray' },
};

export default function Settings() {
  const [settings, setSettings] = useState(null);
  const [editing, setEditing] = useState(null);
  const [history, setHistory] = useState(null);
  const [showAllHistory, setShowAllHistory] = useState(false);

  const load = useCallback(() => {
    adminApi.getSettings().then(setSettings).catch((err) => toast.error(err.message));
    adminApi.settingHistory().then(setHistory).catch(() => setHistory([]));
  }, []);

  useEffect(() => { load(); }, [load]);

  if (!settings) return <PageLoader />;
  const groups = [...new Set(settings.map((s) => s.group))];

  // Sections are numbered in page order: the setting groups, then
  // integrations, then the history.
  const numeral = (i) => ROMAN[i] ?? String(i + 1);

  return (
    <div className="flex flex-col gap-12">
      <PageHeader
        title="System settings"
        description="Feature flags and parameters. Changes take effect within 30 seconds and are recorded with your reason."
      />

      {groups.map((g, i) => {
        const rows = settings.filter((s) => s.group === g);
        const allFlags = rows.every((s) => s.kind === 'flag');
        return (
          <section key={g}>
            <SectionHead numeral={numeral(i)} title={g} />
            {allFlags ? (
              <div className="mt-5 grid gap-5 md:grid-cols-2 2xl:grid-cols-3">
                {rows.map((s) => (
                  <div key={s.key} className="card p-6 flex flex-col">
                    <div className="flex items-start justify-between gap-4">
                      <p className="text-[0.9375rem] font-semibold">{s.label}</p>
                      <Switch setting={s} onClick={() => setEditing(s)} />
                    </div>
                    <p className="mt-2 flex-1 text-[0.8125rem] leading-[1.55] text-muted">{s.description}</p>
                    <div className="mt-4 pt-3.5 border-t border-line-soft flex items-center justify-between gap-3">
                      <Meta setting={s} className="" />
                      <span className={`text-[0.6875rem] font-semibold ${s.value ? 'text-sage' : 'text-muted'}`}>
                        {s.value ? 'Running' : 'Switched off'}
                      </span>
                    </div>
                  </div>
                ))}
              </div>
            ) : (
              <div className="mt-5 grid gap-5 md:grid-cols-2">
                {rows.map((s) => (
                  <div key={s.key} className="card p-6 flex flex-col gap-4">
                    <div>
                      <p className="text-[0.9375rem] font-semibold">{s.label}</p>
                      <p className="mt-[5px] text-[0.8125rem] leading-[1.55] text-muted">{s.description}</p>
                    </div>
                    <div className="mt-auto flex items-end justify-between gap-3">
                      <div>
                        <Value setting={s} />
                        <Meta setting={s} />
                      </div>
                      <button className="btn-secondary h-10" onClick={() => setEditing(s)}>Change</button>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </section>
        );
      })}

      <Integrations numeral={numeral(groups.length)} />

      <section>
        <SectionHead numeral={numeral(groups.length + 1)} title="Change history" />
        {!history ? <PageLoader /> : history.length === 0 ? (
          <p className="mt-5 card px-6 py-8 text-sm text-muted text-center">No setting has been changed yet.</p>
        ) : (
          <div className="mt-5 card overflow-x-auto">
            <table className="w-full min-w-[720px] text-[0.8438rem]">
              <thead>
                <tr className="border-b border-line">
                  <th className="th pl-6">When</th>
                  <th className="th">Setting</th>
                  <th className="th">Change</th>
                  <th className="th">Reason</th>
                  <th className="th pr-6">By</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line-soft">
                {(showAllHistory ? history : history.slice(0, HISTORY_PREVIEW)).map((h) => (
                  <tr key={h.id} className="align-top">
                    <td className="pl-6 pr-3 py-3.5 text-muted whitespace-nowrap font-data tabular-nums">{format(new Date(h.changed_at), 'dd MMM yyyy, HH:mm')}</td>
                    <td className="px-3 py-3.5 font-mono text-xs">{h.key}</td>
                    <td className="px-3 py-3.5 whitespace-nowrap">{show(h.old_value)} → <strong className="font-semibold">{show(h.new_value)}</strong></td>
                    <td className="px-3 py-3.5 font-serif italic text-base">{h.reason}</td>
                    <td className="pl-3 pr-6 py-3.5 text-muted">{h.changed_by_email}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            {history.length > HISTORY_PREVIEW && (
              <div className="px-6 py-3 border-t border-line">
                <button className="btn-ghost -ml-4" onClick={() => setShowAllHistory((v) => !v)}>
                  {showAllHistory ? 'Show fewer' : `Show all ${history.length} changes`}
                </button>
              </div>
            )}
          </div>
        )}
      </section>

      {editing && <EditModal setting={editing} onClose={() => setEditing(null)} onSaved={() => { setEditing(null); load(); }} />}
    </div>
  );
}

// Recent changes shown before 'Show all'.
const HISTORY_PREVIEW = 10;

const ROMAN = ['I.', 'II.', 'III.', 'IV.', 'V.', 'VI.', 'VII.', 'VIII.', 'IX.', 'X.'];

function SectionHead({ numeral, title, children }) {
  return (
    <div className="flex flex-wrap items-center gap-3.5">
      <span className="rounded inline-flex items-center justify-center min-w-9 h-9 px-2 bg-brass-soft font-serif text-base text-brass-dark">{numeral.replace('.', '')}</span>
      <h2 className="font-serif font-normal text-[1.875rem] leading-tight">{title}</h2>
      {children}
    </div>
  );
}

function Meta({ setting: s, className = 'mt-2' }) {
  return (
    <p className={`${className} text-[0.5938rem] font-semibold uppercase tracking-[0.16em] ${s.isDefault ? 'text-muted' : 'text-ochre'}`}>
      {s.isDefault ? 'Default' : `Changed ${format(new Date(s.updatedAt), 'dd MMM yyyy')}${s.updatedBy ? ` by ${s.updatedBy}` : ''}`}
    </p>
  );
}

const show = (v) => (v === null || v === undefined ? 'default' : typeof v === 'boolean' ? (v ? 'on' : 'off') : String(v));

function Switch({ setting: s, onClick }) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={!!s.value}
      aria-label={`${s.label}: ${s.value ? 'on' : 'off'}. Change`}
      title="Change (asks for a reason)"
      onClick={onClick}
      className={`relative shrink-0 w-12 h-7 rounded-full transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brass ${
        s.value ? 'bg-forest' : 'bg-line-strong'
      }`}
    >
      <span className={`absolute top-1 left-1 w-5 h-5 rounded-full bg-cream shadow transition-transform ${s.value ? 'translate-x-5' : ''}`} />
    </button>
  );
}

function Value({ setting: s }) {
  if (s.kind === 'flag') {
    return (
      <span className={`min-w-11 px-2.5 py-[5px] rounded text-center text-[0.625rem] font-bold uppercase tracking-[0.16em] ${
        s.value ? 'bg-forest text-cream' : 'bg-line text-ink'
      }`}>
        {s.value ? 'On' : 'Off'}
      </span>
    );
  }
  return (
    <p className="font-figure tabular-nums text-4xl leading-none text-forest">
      {s.value} <span className="font-sans text-[0.8125rem] text-muted">{s.unit}</span>
    </p>
  );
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
        <p className="text-sm text-muted">{s.description}</p>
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
            <span className="label">Value ({s.min}–{s.max} {s.unit}) · default {s.default}</span>
            <input type="number" className="input" min={s.min} max={s.max} value={value} onChange={(e) => setValue(e.target.value)} />
          </label>
        )}
        <label className="block text-sm">
          <span className="label">Reason (goes to the audit log)</span>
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

function Integrations({ numeral }) {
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
    <section>
      <SectionHead numeral={numeral} title="Integrations">
        <button className="btn-secondary h-10 ml-auto self-center" onClick={check} disabled={checking}>
          <RefreshIcon className="w-3.5 h-3.5" />
          {checking ? 'Checking…' : 'Check again'}
        </button>
      </SectionHead>
      <p className="mt-3 text-[0.8125rem] text-muted">Keys are set only in the server&apos;s .env file and are never shown here.</p>
      {!rows ? <PageLoader /> : (
        <div className="mt-5 grid gap-5 md:grid-cols-2 2xl:grid-cols-3">
          {rows.map((i) => {
            const st = STATUS[i.status] ?? { label: i.status, variant: 'gray' };
            return (
              <div key={i.key} className="card flex gap-4 p-6">
                <div className="flex-1 min-w-0">
                  <p className="text-[0.9063rem] font-semibold">{i.label}</p>
                  <p className="mt-[5px] text-[0.8125rem] text-muted">{i.detail}{i.ms !== undefined && ` · ${i.ms} ms`}</p>
                  <p className="mt-2.5 font-mono text-[0.6875rem] leading-relaxed text-muted [overflow-wrap:anywhere]">{i.envVars.join(' · ')}</p>
                </div>
                <span className="self-start"><Badge variant={st.variant}>{st.label}</Badge></span>
              </div>
            );
          })}
        </div>
      )}
    </section>
  );
}

function RefreshIcon({ className }) {
  return (
    <svg aria-hidden="true" className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M4 4v6h6M20 20v-6h-6M5 15a7 7 0 0012 3M19 9A7 7 0 007 6" />
    </svg>
  );
}
