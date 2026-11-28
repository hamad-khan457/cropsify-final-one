import { useCallback, useEffect, useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { format } from 'date-fns';
import { agroApi, PROVINCES } from '../api/agroApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import { PageLoader } from '../components/ui/Spinner';
import { Pager } from './TrainingData';

const TABS = [
  { id: 'crops', label: 'Crops' },
  { id: 'calendar', label: 'Crop calendar' },
  { id: 'rotation', label: 'Rotation rules' },
  { id: 'coverage', label: 'Zone coverage' },
  { id: 'audit', label: 'Audit log' },
];

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const CALENDAR_FIELDS = [
  'crop_id', 'province', 'season', 'variant',
  'sowing_start_month', 'sowing_start_fortnight', 'sowing_end_month', 'sowing_end_fortnight',
  'growth_start_month', 'growth_end_month',
  'harvest_start_month', 'harvest_start_fortnight', 'harvest_end_month', 'harvest_end_fortnight',
  'sowing_label', 'harvest_label', 'source', 'confidence',
];
const AUDIT_PAGE = 50;

export default function KnowledgeBase() {
  const [tab, setTab] = useState('crops');
  const [reloading, setReloading] = useState(false);

  const reload = async () => {
    setReloading(true);
    try {
      const res = await agroApi.reloadKnowledgeBase();
      toast.success(`Knowledge base reloaded — ${res.datasets.crops} crops, ${res.datasets.calendar_entries} calendar entries`);
    } catch (err) {
      toast.error(err.message);
    } finally {
      setReloading(false);
    }
  };

  return (
    <div className="space-y-4">
      <div className="card p-4 flex flex-wrap items-center gap-3">
        <p className="text-sm text-gray-600 flex-1 min-w-60">
          The <b>feasibility screen</b>'s reference data. Edits are versioned and audited, and are served to landowners
          after a reload (or automatically within 10 minutes).
        </p>
        <button className="btn-secondary" onClick={reload} disabled={reloading}>
          {reloading ? 'Reloading…' : 'Reload knowledge base'}
        </button>
      </div>

      <div className="flex gap-1 border-b border-gray-200">
        {TABS.map((t) => (
          <button
            key={t.id}
            onClick={() => setTab(t.id)}
            className={`px-4 py-2 text-sm font-medium border-b-2 -mb-px transition-colors ${
              tab === t.id ? 'border-primary-700 text-primary-800' : 'border-transparent text-gray-500 hover:text-gray-800'
            }`}
          >
            {t.label}
          </button>
        ))}
      </div>

      {tab === 'crops' && <CropsTab />}
      {tab === 'calendar' && <CalendarTab />}
      {tab === 'rotation' && <RotationTab />}
      {tab === 'coverage' && <CoverageTab />}
      {tab === 'audit' && <AuditTab />}
    </div>
  );
}

// ── Crops ─────────────────────────────────────────────────────────────────────

function CropsTab() {
  const [crops, setCrops] = useState(null);
  const [editing, setEditing] = useState(null);

  const load = useCallback(() => {
    agroApi.listCrops().then(setCrops).catch((err) => { toast.error(err.message); setCrops([]); });
  }, []);
  useEffect(() => { load(); }, [load]);

  const open = async (id) => {
    try {
      setEditing(await agroApi.getCrop(id));
    } catch (err) {
      toast.error(err.message);
    }
  };

  if (!crops) return <PageLoader />;

  return (
    <div className="card overflow-hidden">
      <div className="overflow-x-auto">
        <table className="w-full text-sm">
          <thead>
            <tr className="bg-gray-50 border-b border-gray-200 text-left text-xs font-semibold text-gray-500 uppercase tracking-wider">
              <th className="px-4 py-3">Crop</th>
              <th className="px-4 py-3">Season</th>
              <th className="px-4 py-3 text-right">Cycle</th>
              <th className="px-4 py-3 text-right">Water (mm)</th>
              <th className="px-4 py-3 text-right">Soil pH</th>
              <th className="px-4 py-3 text-right">Salinity limit</th>
              <th className="px-4 py-3 text-right">Actions</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-gray-100">
            {crops.map((c) => (
              <tr key={c.id} className="hover:bg-gray-50">
                <td className="px-4 py-3">
                  <p className="font-medium text-gray-900">{c.name_en}</p>
                  <p className="text-xs text-gray-400">{c.id} · {c.category}</p>
                </td>
                <td className="px-4 py-3"><Badge variant={c.season === 'rabi' ? 'blue' : c.season === 'kharif' ? 'amber' : 'purple'}>{c.season}</Badge></td>
                <td className="px-4 py-3 text-right">{c.total_growing_period_days.typical} d</td>
                <td className="px-4 py-3 text-right">{c.water_requirement_mm.min}–{c.water_requirement_mm.max}</td>
                <td className="px-4 py-3 text-right">{c.soil_ph.min}–{c.soil_ph.max}</td>
                <td className="px-4 py-3 text-right">{c.salinity_threshold_ec_ds_m ?? '—'} {c.salinity_threshold_ec_ds_m != null && 'dS/m'}</td>
                <td className="px-4 py-3 text-right">
                  <button className="btn-secondary text-xs py-1 px-3" onClick={() => open(c.id)}>Edit</button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <Modal open={!!editing} onClose={() => setEditing(null)} title={editing ? `Edit ${editing.name_en}` : ''} size="lg">
        {editing && <CropForm crop={editing} onCancel={() => setEditing(null)} onSaved={() => { setEditing(null); load(); }} />}
      </Modal>
    </div>
  );
}

function CropForm({ crop, onSaved, onCancel }) {
  const [form, setForm] = useState({
    name_en: crop.name_en,
    name_ur: crop.name_ur ?? '',
    water_min: crop.water_requirement_mm.min,
    water_max: crop.water_requirement_mm.max,
    ph_min: crop.soil_ph.min,
    ph_max: crop.soil_ph.max,
    salinity: crop.salinity_threshold_ec_ds_m ?? '',
    ky: crop.yield_response_factor_ky ?? '',
    notes: crop.notes ?? '',
    active: true,
  });
  const [busy, setBusy] = useState(false);
  const set = (key) => (e) => setForm((f) => ({ ...f, [key]: e.target.type === 'checkbox' ? e.target.checked : e.target.value }));
  const num = (v) => (v === '' ? null : Number(v));

  const submit = async (e) => {
    e.preventDefault();
    if (!form.active && !window.confirm(`Retire ${crop.name_en}? It disappears from recommendations; its history is kept.`)) return;
    setBusy(true);
    try {
      await agroApi.updateCrop(crop.id, {
        ...crop,
        name_en: form.name_en.trim(),
        name_ur: form.name_ur.trim() || null,
        water_requirement_mm: { min: Number(form.water_min), max: Number(form.water_max) },
        soil_ph: { min: Number(form.ph_min), max: Number(form.ph_max) },
        salinity_threshold_ec_ds_m: num(form.salinity),
        yield_response_factor_ky: num(form.ky),
        notes: form.notes.trim() || null,
        active: form.active,
      });
      toast.success('Crop saved — reload the knowledge base to serve it');
      onSaved();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <form onSubmit={submit} className="space-y-4">
      <div className="grid grid-cols-2 gap-3">
        <Field label="Name (English)"><input className="input" required value={form.name_en} onChange={set('name_en')} /></Field>
        <Field label="Name (Urdu)"><input className="input" dir="rtl" value={form.name_ur} onChange={set('name_ur')} /></Field>
        <Field label="Water need min (mm)"><input className="input" type="number" min={0} required value={form.water_min} onChange={set('water_min')} /></Field>
        <Field label="Water need max (mm)"><input className="input" type="number" min={0} required value={form.water_max} onChange={set('water_max')} /></Field>
        <Field label="Soil pH min"><input className="input" type="number" step="0.1" min={0} max={14} required value={form.ph_min} onChange={set('ph_min')} /></Field>
        <Field label="Soil pH max"><input className="input" type="number" step="0.1" min={0} max={14} required value={form.ph_max} onChange={set('ph_max')} /></Field>
        <Field label="Salinity threshold (dS/m)"><input className="input" type="number" step="0.1" min={0} value={form.salinity} onChange={set('salinity')} /></Field>
        <Field label="Yield response factor Ky (FAO-33)"><input className="input" type="number" step="0.05" min={0} value={form.ky} onChange={set('ky')} /></Field>
        <div className="col-span-2">
          <Field label="Notes"><textarea className="input" rows={2} value={form.notes} onChange={set('notes')} /></Field>
        </div>
      </div>
      <p className="text-xs text-gray-400">
        Growth stages, crop coefficients and temperatures are kept as they are. The crop id <code>{crop.id}</code> is permanent.
      </p>
      <label className="flex items-center gap-2 text-sm text-gray-700">
        <input type="checkbox" checked={form.active} onChange={set('active')} />
        Active (untick to retire the crop)
      </label>
      <div className="flex justify-end gap-2 pt-2">
        <button type="button" className="btn-secondary" onClick={onCancel}>Cancel</button>
        <button type="submit" className="btn-primary" disabled={busy}>{busy ? 'Saving…' : 'Save'}</button>
      </div>
    </form>
  );
}

// ── Calendar ──────────────────────────────────────────────────────────────────

const windowLabel = (sm, sf, em, ef) => `${sf === 2 ? 'late ' : ''}${MONTHS[sm - 1]} – ${ef === 1 ? 'early ' : ''}${MONTHS[em - 1]}`;

function CalendarTab() {
  const [crops, setCrops] = useState([]);
  const [rows, setRows] = useState(null);
  const [filters, setFilters] = useState({ crop_id: '', province: '' });
  const [editing, setEditing] = useState(null);

  const cropName = useMemo(() => Object.fromEntries(crops.map((c) => [c.id, c.name_en])), [crops]);

  useEffect(() => {
    agroApi.listCrops().then(setCrops).catch((err) => toast.error(err.message));
  }, []);

  const load = useCallback(async (f) => {
    setRows(null);
    try {
      const params = Object.fromEntries(Object.entries(f).filter(([, v]) => v));
      setRows(await agroApi.listCalendar(params));
    } catch (err) {
      toast.error(err.message);
      setRows([]);
    }
  }, []);
  useEffect(() => { load(filters); }, [filters, load]);

  return (
    <div className="space-y-4">
      <div className="card p-4 flex flex-wrap gap-3">
        <select className="input w-auto" value={filters.crop_id} onChange={(e) => setFilters((f) => ({ ...f, crop_id: e.target.value }))}>
          <option value="">All crops</option>
          {crops.map((c) => <option key={c.id} value={c.id}>{c.name_en}</option>)}
        </select>
        <select className="input w-auto" value={filters.province} onChange={(e) => setFilters((f) => ({ ...f, province: e.target.value }))}>
          <option value="">All provinces</option>
          {PROVINCES.slice(0, 4).map((p) => <option key={p} value={p}>{p}</option>)}
        </select>
      </div>
      <div className="card overflow-hidden">
        {!rows ? <PageLoader /> : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="bg-gray-50 border-b border-gray-200 text-left text-xs font-semibold text-gray-500 uppercase tracking-wider">
                  <th className="px-4 py-3">Crop</th>
                  <th className="px-4 py-3">Province</th>
                  <th className="px-4 py-3">Sowing</th>
                  <th className="px-4 py-3">Harvest</th>
                  <th className="px-4 py-3">Confidence</th>
                  <th className="px-4 py-3 text-right">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-gray-100">
                {rows.length === 0 ? (
                  <tr><td colSpan={6} className="py-10 text-center text-gray-400">No entries</td></tr>
                ) : rows.map((r) => (
                  <tr key={r.id} className="hover:bg-gray-50">
                    <td className="px-4 py-3">
                      <p className="font-medium text-gray-900">{cropName[r.crop_id] ?? r.crop_id}</p>
                      {r.variant && <p className="text-xs text-gray-400">{r.variant}</p>}
                    </td>
                    <td className="px-4 py-3 text-gray-600">{r.province}</td>
                    <td className="px-4 py-3">
                      {r.sowing_label}
                      <p className="text-xs text-gray-400">{windowLabel(r.sowing_start_month, r.sowing_start_fortnight, r.sowing_end_month, r.sowing_end_fortnight)}</p>
                    </td>
                    <td className="px-4 py-3">
                      {r.harvest_label}
                      <p className="text-xs text-gray-400">{windowLabel(r.harvest_start_month, r.harvest_start_fortnight, r.harvest_end_month, r.harvest_end_fortnight)}</p>
                    </td>
                    <td className="px-4 py-3"><Badge variant={r.confidence === 'high' ? 'green' : 'yellow'}>{r.confidence}</Badge></td>
                    <td className="px-4 py-3 text-right">
                      <button className="btn-secondary text-xs py-1 px-3" onClick={() => setEditing(r)}>Edit</button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      <Modal open={!!editing} onClose={() => setEditing(null)} title="Edit calendar entry" size="lg">
        {editing && (
          <CalendarForm
            row={editing}
            cropName={cropName[editing.crop_id] ?? editing.crop_id}
            onCancel={() => setEditing(null)}
            onSaved={() => { setEditing(null); load(filters); }}
          />
        )}
      </Modal>
    </div>
  );
}

function CalendarForm({ row, cropName, onSaved, onCancel }) {
  const [form, setForm] = useState(Object.fromEntries(CALENDAR_FIELDS.map((f) => [f, row[f] ?? ''])));
  const [busy, setBusy] = useState(false);
  const set = (key) => (e) => setForm((f) => ({ ...f, [key]: e.target.value }));

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true);
    try {
      const entry = { ...form, variant: form.variant || null };
      for (const key of CALENDAR_FIELDS) {
        if (key.endsWith('_month') || key.endsWith('_fortnight')) entry[key] = Number(entry[key]);
      }
      await agroApi.updateCalendar(row.id, entry);
      toast.success('Saved as a new version — reload the knowledge base to serve it');
      onSaved();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  };

  const monthSelect = (key) => (
    <select className="input" value={form[key]} onChange={set(key)}>
      {MONTHS.map((m, i) => <option key={m} value={i + 1}>{m}</option>)}
    </select>
  );
  const halfSelect = (key) => (
    <select className="input" value={form[key]} onChange={set(key)}>
      <option value={1}>1st half</option>
      <option value={2}>2nd half</option>
    </select>
  );

  return (
    <form onSubmit={submit} className="space-y-4 text-sm">
      <p className="text-gray-600"><b>{cropName}</b> · {row.province} · {row.season}{row.variant ? ` · ${row.variant}` : ''}</p>
      {[['Sowing', 'sowing'], ['Harvest', 'harvest']].map(([title, phase]) => (
        <fieldset key={phase} className="border border-gray-200 rounded-lg p-3">
          <legend className="px-1 text-xs font-semibold text-gray-500 uppercase">{title} window</legend>
          <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
            <Field label="Starts">{monthSelect(`${phase}_start_month`)}</Field>
            <Field label={' '}>{halfSelect(`${phase}_start_fortnight`)}</Field>
            <Field label="Ends">{monthSelect(`${phase}_end_month`)}</Field>
            <Field label={' '}>{halfSelect(`${phase}_end_fortnight`)}</Field>
          </div>
          <div className="mt-2">
            <Field label="Label shown to farmers"><input className="input" required value={form[`${phase}_label`]} onChange={set(`${phase}_label`)} /></Field>
          </div>
        </fieldset>
      ))}
      <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
        <Field label="Growth starts">{monthSelect('growth_start_month')}</Field>
        <Field label="Growth ends">{monthSelect('growth_end_month')}</Field>
        <Field label="Confidence">
          <select className="input" value={form.confidence} onChange={set('confidence')}>
            <option value="high">high</option>
            <option value="medium">medium</option>
            <option value="low">low</option>
          </select>
        </Field>
        <Field label="Variant"><input className="input" value={form.variant} onChange={set('variant')} /></Field>
      </div>
      <Field label="Source"><input className="input" required value={form.source} onChange={set('source')} /></Field>
      <div className="flex justify-end gap-2 pt-2">
        <button type="button" className="btn-secondary" onClick={onCancel}>Cancel</button>
        <button type="submit" className="btn-primary" disabled={busy}>{busy ? 'Saving…' : 'Save new version'}</button>
      </div>
    </form>
  );
}

// ── Audit log ─────────────────────────────────────────────────────────────────

const ACTION_BADGE = {
  create: 'green', update: 'blue', delete: 'red', restore: 'purple', import: 'green', train: 'amber', activate: 'purple',
};
const TABLES = ['', 'yield_observations', 'market_prices', 'yield_models', 'crops', 'crop_calendar', 'zone_crops', 'districts'];

// Tables whose earlier versions the agro service can put back (admin.py RESTORABLE).
const RESTORABLE = ['crops', 'crop_calendar', 'rotation_rules'];

function AuditTab() {
  const [data, setData] = useState(null);
  const [table, setTable] = useState('');
  const [offset, setOffset] = useState(0);
  const [open, setOpen] = useState(null);
  const [restoring, setRestoring] = useState(false);
  const [reloadKey, setReloadKey] = useState(0);

  const restore = async (entry) => {
    if (!window.confirm(`Restore the version from before audit #${entry.id}? It becomes the current ${entry.table_name} record, and the restore is itself audited.`)) return;
    setRestoring(true);
    try {
      const res = await agroApi.restoreAudit(entry.id);
      toast.success(`Restored ${res.table} ${res.record_id} (audit #${res.audit_id})`);
      setOpen(null);
      setReloadKey((k) => k + 1);
    } catch (err) {
      toast.error(err.message);
    } finally {
      setRestoring(false);
    }
  };

  useEffect(() => {
    setData(null);
    agroApi.listAudit({ limit: AUDIT_PAGE, offset, ...(table ? { table_name: table } : {}) })
      .then(setData)
      .catch((err) => { toast.error(err.message); setData({ rows: [], total: 0 }); });
  }, [table, offset, reloadKey]);

  return (
    <div className="space-y-4">
      <div className="card p-4">
        <select className="input w-auto" value={table} onChange={(e) => { setTable(e.target.value); setOffset(0); }}>
          {TABLES.map((t) => <option key={t} value={t}>{t || 'All tables'}</option>)}
        </select>
      </div>
      <div className="card overflow-hidden">
        {!data ? <PageLoader /> : (
          <>
            <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead>
                  <tr className="bg-gray-50 border-b border-gray-200 text-left text-xs font-semibold text-gray-500 uppercase tracking-wider">
                    <th className="px-4 py-3">When</th>
                    <th className="px-4 py-3">Action</th>
                    <th className="px-4 py-3">Record</th>
                    <th className="px-4 py-3 hidden md:table-cell">Admin</th>
                    <th className="px-4 py-3 text-right" />
                  </tr>
                </thead>
                <tbody className="divide-y divide-gray-100">
                  {data.rows.length === 0 ? (
                    <tr><td colSpan={5} className="py-10 text-center text-gray-400">No audit entries</td></tr>
                  ) : data.rows.map((a) => (
                    <tr key={a.id} className="hover:bg-gray-50">
                      <td className="px-4 py-3 text-xs text-gray-500 whitespace-nowrap">{format(new Date(a.at), 'dd MMM yyyy HH:mm:ss')}</td>
                      <td className="px-4 py-3"><Badge variant={ACTION_BADGE[a.action] ?? 'gray'}>{a.action}</Badge></td>
                      <td className="px-4 py-3"><span className="text-gray-500">{a.table_name}</span> <span className="font-mono text-xs">{a.record_id}</span></td>
                      <td className="px-4 py-3 hidden md:table-cell font-mono text-xs text-gray-500">{String(a.admin_user_id).slice(0, 8)}</td>
                      <td className="px-4 py-3 text-right"><button className="btn-ghost text-xs py-1 px-2" onClick={() => setOpen(a)}>Details</button></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <Pager total={data.total} offset={offset} onChange={setOffset} pageSize={AUDIT_PAGE} />
          </>
        )}
      </div>

      <Modal open={!!open} onClose={() => setOpen(null)} title={open ? `Audit #${open.id} — ${open.action} ${open.table_name}` : ''} size="xl">
        {open && (
          <div className="grid md:grid-cols-2 gap-3">
            {['before', 'after'].map((side) => (
              <div key={side}>
                <p className="text-xs font-semibold text-gray-500 uppercase mb-1">{side}</p>
                <pre className="text-xs bg-gray-50 border border-gray-200 rounded-lg p-3 overflow-auto max-h-[60vh]">
                  {open[side] ? JSON.stringify(open[side], null, 2) : '—'}
                </pre>
              </div>
            ))}
            {open.before && RESTORABLE.includes(open.table_name) && (
              <div className="md:col-span-2 flex justify-end">
                <button className="btn-primary" disabled={restoring} onClick={() => restore(open)}>
                  {restoring ? 'Restoring…' : 'Restore this version'}
                </button>
              </div>
            )}
          </div>
        )}
      </Modal>
    </div>
  );
}

// ── Rotation rules ────────────────────────────────────────────────────────────

const VERDICTS = ['blocked', 'discouraged', 'beneficial'];
const VERDICT_BADGE = { blocked: 'red', discouraged: 'yellow', beneficial: 'green' };
const VERDICT_HELP = {
  blocked: 'removed from the plan when it follows this crop directly',
  discouraged: '−0.15 suitability (half for an older season)',
  beneficial: '+0.05 suitability (half for an older season)',
};

function RotationTab() {
  const [crops, setCrops] = useState([]);
  const [rules, setRules] = useState(null);
  const [cropFilter, setCropFilter] = useState('');
  const [editing, setEditing] = useState(null);   // null | { id?, form }

  const cropName = useMemo(() => Object.fromEntries(crops.map((c) => [c.id, c.name_en])), [crops]);

  useEffect(() => {
    agroApi.listCrops().then(setCrops).catch((err) => toast.error(err.message));
  }, []);

  const load = useCallback(async () => {
    setRules(null);
    try {
      setRules(await agroApi.listRotationRules());
    } catch (err) {
      toast.error(err.message);
      setRules([]);
    }
  }, []);
  useEffect(() => { load(); }, [load]);

  const remove = async (rule) => {
    if (!window.confirm(`Delete the ${rule.previous_crop_id} → ${rule.next_crop_id} rule?`)) return;
    try {
      await agroApi.deleteRotationRule(rule.id);
      toast.success('Rule deleted — reload the knowledge base to serve it');
      load();
    } catch (err) {
      toast.error(err.message);
    }
  };

  const shown = (rules ?? []).filter((r) => !cropFilter
    || r.previous_crop_id === cropFilter || r.next_crop_id === cropFilter);
  const blank = { previous_crop_id: '', next_crop_id: '', verdict: 'discouraged', reason: '', source: '' };

  return (
    <div className="space-y-4">
      <div className="card p-4 flex flex-wrap gap-3 items-center">
        <select className="input w-auto" value={cropFilter} onChange={(e) => setCropFilter(e.target.value)}>
          <option value="">All crops</option>
          {crops.map((c) => <option key={c.id} value={c.id}>{c.name_en}</option>)}
        </select>
        <p className="text-xs text-gray-500 flex-1 min-w-60">
          Checked against the parcel's previous crops, most recent first. The starter rules are not yet verified against PARC guidance.
        </p>
        <button className="btn-primary" onClick={() => setEditing({ form: blank })}>Add rule</button>
      </div>
      <div className="card overflow-hidden">
        {!rules ? <PageLoader /> : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="bg-gray-50 border-b border-gray-200 text-left text-xs font-semibold text-gray-500 uppercase tracking-wider">
                  <th className="px-4 py-3">After</th>
                  <th className="px-4 py-3">Growing</th>
                  <th className="px-4 py-3">Verdict</th>
                  <th className="px-4 py-3 hidden lg:table-cell">Reason</th>
                  <th className="px-4 py-3 text-right">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-gray-100">
                {shown.length === 0 ? (
                  <tr><td colSpan={5} className="py-10 text-center text-gray-400">No rules</td></tr>
                ) : shown.map((r) => (
                  <tr key={r.id} className="hover:bg-gray-50">
                    <td className="px-4 py-3 font-medium text-gray-900">{cropName[r.previous_crop_id] ?? r.previous_crop_id}</td>
                    <td className="px-4 py-3 font-medium text-gray-900">{cropName[r.next_crop_id] ?? r.next_crop_id}</td>
                    <td className="px-4 py-3"><Badge variant={VERDICT_BADGE[r.verdict]}>{r.verdict}</Badge></td>
                    <td className="px-4 py-3 hidden lg:table-cell text-xs text-gray-500 max-w-md">{r.reason}</td>
                    <td className="px-4 py-3 text-right whitespace-nowrap">
                      <button className="btn-secondary text-xs py-1 px-3" onClick={() => setEditing({ id: r.id, form: r })}>Edit</button>
                      <button className="btn-ghost text-xs py-1 px-2 ml-1 text-red-600" onClick={() => remove(r)}>Delete</button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      <Modal open={!!editing} onClose={() => setEditing(null)} title={editing?.id ? 'Edit rotation rule' : 'Add rotation rule'} size="md">
        {editing && (
          <RotationForm
            crops={crops}
            initial={editing.form}
            onCancel={() => setEditing(null)}
            onSave={async (rule) => {
              if (editing.id) await agroApi.updateRotationRule(editing.id, rule);
              else await agroApi.createRotationRule(rule);
              toast.success('Rule saved — reload the knowledge base to serve it');
              setEditing(null);
              load();
            }}
          />
        )}
      </Modal>
    </div>
  );
}

function RotationForm({ crops, initial, onSave, onCancel }) {
  const [form, setForm] = useState({
    previous_crop_id: initial.previous_crop_id, next_crop_id: initial.next_crop_id,
    verdict: initial.verdict, reason: initial.reason, source: initial.source,
  });
  const [busy, setBusy] = useState(false);
  const set = (key) => (e) => setForm((f) => ({ ...f, [key]: e.target.value }));

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true);
    try {
      await onSave({ ...form, reason: form.reason.trim(), source: form.source.trim() });
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  };

  const cropSelect = (key) => (
    <select className="input" required value={form[key]} onChange={set(key)}>
      <option value="">Choose a crop</option>
      {crops.map((c) => <option key={c.id} value={c.id}>{c.name_en}</option>)}
    </select>
  );

  return (
    <form onSubmit={submit} className="space-y-4">
      <div className="grid grid-cols-2 gap-3">
        <Field label="When this grew last">{cropSelect('previous_crop_id')}</Field>
        <Field label="…this crop is">{cropSelect('next_crop_id')}</Field>
      </div>
      <Field label="Verdict">
        <select className="input" value={form.verdict} onChange={set('verdict')}>
          {VERDICTS.map((v) => <option key={v} value={v}>{v} — {VERDICT_HELP[v]}</option>)}
        </select>
      </Field>
      <Field label="Reason shown to the farmer">
        <textarea className="input" rows={2} required value={form.reason} onChange={set('reason')} />
      </Field>
      <Field label="Source">
        <input className="input" required value={form.source} onChange={set('source')} placeholder="e.g. PARC crop rotation guidance, 2023" />
      </Field>
      <div className="flex justify-end gap-2 pt-2">
        <button type="button" className="btn-secondary" onClick={onCancel}>Cancel</button>
        <button type="submit" className="btn-primary" disabled={busy}>{busy ? 'Saving…' : 'Save'}</button>
      </div>
    </form>
  );
}

// ── Zone coverage ─────────────────────────────────────────────────────────────

function CoverageTab() {
  const [rows, setRows] = useState(null);
  const [crops, setCrops] = useState([]);

  useEffect(() => {
    Promise.all([agroApi.zoneCoverage(), agroApi.listCrops()])
      .then(([coverage, cropList]) => { setRows(coverage); setCrops(cropList); })
      .catch((err) => { toast.error(err.message); setRows([]); });
  }, []);

  const cropName = useMemo(() => Object.fromEntries(crops.map((c) => [c.id, c.name_en])), [crops]);

  if (!rows) return <PageLoader />;
  return (
    <div className="space-y-4">
      <div className="card p-4 text-sm text-gray-600">
        A crop is only ever recommended in a zone whose crop list names it. These are the active crops each zone leaves out —
        review them and add any that belong on the Zone crop lists.
      </div>
      <div className="card overflow-hidden">
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="bg-gray-50 border-b border-gray-200 text-left text-xs font-semibold text-gray-500 uppercase tracking-wider">
                <th className="px-4 py-3">Zone</th>
                <th className="px-4 py-3 text-right">Listed</th>
                <th className="px-4 py-3">Not listed</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100">
              {rows.map((z) => (
                <tr key={`${z.zone_layer}-${z.zone_id}`} className="hover:bg-gray-50 align-top">
                  <td className="px-4 py-3">
                    <p className="font-medium text-gray-900">{z.zone_id} · {z.zone_name}</p>
                    <p className="text-xs text-gray-400">{z.zone_layer === 'punjab' ? 'Punjab sub-zone' : 'National AEZ'}</p>
                  </td>
                  <td className="px-4 py-3 text-right whitespace-nowrap">{z.listed_crops} / {z.active_crops}</td>
                  <td className="px-4 py-3">
                    <div className="flex flex-wrap gap-1.5">
                      {z.missing_crops.map((id) => (
                        <span key={id} className="px-2 py-0.5 rounded-full text-xs bg-gray-50 border border-gray-200 text-gray-600">
                          {cropName[id] ?? id}
                        </span>
                      ))}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}

function Field({ label, children }) {
  return (
    <div>
      <label className="label">{label}</label>
      {children}
    </div>
  );
}
