import { useCallback, useEffect, useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { agroApi, PROVINCES } from '../api/agroApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import { PageLoader } from '../components/ui/Spinner';
import PageHeader from '../components/ui/PageHeader';

const PAGE_SIZE = 50;
const CSV_COLUMNS = ['crop_id', 'province', 'district_name', 'year', 'yield_kg_per_acre', 'source', 'notes', 'active'];
const REQUIRED_COLUMNS = ['crop_id', 'year', 'yield_kg_per_acre', 'source'];

const emptyForm = () => ({
  crop_id: '', province: '', district_name: '', year: new Date().getFullYear() - 1,
  yield_kg_per_acre: '', source: '', notes: '', active: true,
});

function toObservation(form) {
  return {
    crop_id: form.crop_id,
    province: form.province || null,
    district_name: String(form.district_name || '').trim() || null,
    year: Number(form.year),
    yield_kg_per_acre: Number(form.yield_kg_per_acre),
    source: String(form.source || '').trim(),
    notes: String(form.notes || '').trim() || null,
    active: form.active !== false,
  };
}

/** Minimal RFC-4180 CSV: quoted fields, doubled quotes, CRLF or LF line ends. */
function parseCsv(text) {
  const rows = [];
  let row = [];
  let field = '';
  let quoted = false;
  for (let i = 0; i < text.length; i += 1) {
    const ch = text[i];
    if (quoted) {
      if (ch === '"' && text[i + 1] === '"') { field += '"'; i += 1; }
      else if (ch === '"') quoted = false;
      else field += ch;
    } else if (ch === '"') {
      quoted = true;
    } else if (ch === ',') {
      row.push(field); field = '';
    } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && text[i + 1] === '\n') i += 1;
      row.push(field); rows.push(row); row = []; field = '';
    } else {
      field += ch;
    }
  }
  if (field !== '' || row.length) { row.push(field); rows.push(row); }
  return rows.filter((r) => r.some((c) => c.trim() !== ''));
}

function csvToObservations(text) {
  const [header, ...lines] = parseCsv(text.replace(/^﻿/, ''));
  if (!header) throw new Error('The file is empty');
  const columns = header.map((h) => h.trim().toLowerCase());
  const missing = REQUIRED_COLUMNS.filter((c) => !columns.includes(c));
  if (missing.length) throw new Error(`Missing column(s): ${missing.join(', ')}`);
  return lines.map((cells) => {
    const raw = Object.fromEntries(columns.map((c, i) => [c, (cells[i] ?? '').trim()]));
    return toObservation({ ...raw, active: !['false', '0', 'no'].includes((raw.active || '').toLowerCase()) });
  });
}

export default function TrainingData() {
  const [crops, setCrops]     = useState([]);
  const [data, setData]       = useState({ rows: [], total: 0 });
  const [loading, setLoading] = useState(true);
  const [filters, setFilters] = useState({ crop_id: '', province: '', active: '', offset: 0 });
  const [editing, setEditing] = useState(null);   // null | { id?, form }
  const [importing, setImporting] = useState(false);

  const cropName = useMemo(() => Object.fromEntries(crops.map((c) => [c.id, c.name_en])), [crops]);

  useEffect(() => {
    agroApi.listCrops().then(setCrops).catch((err) => toast.error(err.message));
  }, []);

  const load = useCallback(async (f) => {
    setLoading(true);
    try {
      const params = { limit: PAGE_SIZE, offset: f.offset };
      if (f.crop_id) params.crop_id = f.crop_id;
      if (f.province) params.province = f.province;
      if (f.active) params.active = f.active;
      setData(await agroApi.listYields(params));
    } catch (err) {
      toast.error(err.message);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { load(filters); }, [filters, load]);

  const setFilter = (key, value) => setFilters((f) => ({ ...f, [key]: value, offset: 0 }));

  const remove = async (row) => {
    if (!window.confirm(`Delete the ${cropName[row.crop_id] ?? row.crop_id} ${row.year} observation? The audit log keeps a copy.`)) return;
    try {
      await agroApi.deleteYield(row.id);
      toast.success('Observation deleted — retrain the model to use the change');
      load(filters);
    } catch (err) {
      toast.error(err.message);
    }
  };

  const toggleActive = async (row) => {
    try {
      await agroApi.updateYield(row.id, toObservation({ ...row, active: !row.active }));
      toast.success(row.active ? 'Excluded from training' : 'Included in training');
      load(filters);
    } catch (err) {
      toast.error(err.message);
    }
  };

  return (
    <div className="flex flex-col gap-8">
      <PageHeader
        title="Yield training data"
        description={(
          <>
            Reported yields the <b className="text-ink font-semibold">yield model</b> learns from — national, provincial or district figures per crop
            and year. Changes reach landowners after you <b className="text-ink font-semibold">train a new model</b> on the pipeline page.
          </>
        )}
      >
        <button className="btn-secondary h-11 px-5" onClick={() => setImporting(true)}>Import CSV</button>
        <button className="btn-primary h-11 px-5" onClick={() => setEditing({ form: emptyForm() })}>Add observation</button>
      </PageHeader>

      <div className="flex flex-wrap gap-3 items-center">
        <select className="input w-auto min-w-[12rem]" aria-label="Crop" value={filters.crop_id} onChange={(e) => setFilter('crop_id', e.target.value)}>
          <option value="">All crops</option>
          {crops.map((c) => <option key={c.id} value={c.id}>{c.name_en}</option>)}
        </select>
        <select className="input w-auto min-w-[12rem]" aria-label="Level" value={filters.province} onChange={(e) => setFilter('province', e.target.value)}>
          <option value="">All levels</option>
          <option value="national">National only</option>
          {PROVINCES.map((p) => <option key={p} value={p}>{p}</option>)}
        </select>
        <select className="input w-auto min-w-[12rem]" aria-label="Training" value={filters.active} onChange={(e) => setFilter('active', e.target.value)}>
          <option value="">Included & excluded</option>
          <option value="true">Included in training</option>
          <option value="false">Excluded from training</option>
        </select>
      </div>

      <div className="card overflow-hidden">
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-line text-left text-[0.5938rem] font-semibold text-muted uppercase tracking-[0.2em] whitespace-nowrap">
                <th className="px-4 py-3">Crop</th>
                <th className="px-4 py-3">Place</th>
                <th className="px-4 py-3 text-right">Year</th>
                <th className="px-4 py-3 text-right">Yield</th>
                <th className="px-4 py-3 hidden lg:table-cell">Source</th>
                <th className="px-4 py-3">Training</th>
                <th className="px-4 py-3 text-right">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100">
              {loading ? (
                <tr><td colSpan={7} className="py-16"><PageLoader /></td></tr>
              ) : data.rows.length === 0 ? (
                <tr><td colSpan={7} className="py-16 text-center text-gray-400">No observations match</td></tr>
              ) : data.rows.map((row) => (
                <tr key={row.id} className="hover:bg-gray-50">
                  <td className="px-4 py-3 font-medium text-gray-900">{cropName[row.crop_id] ?? row.crop_id}</td>
                  <td className="px-4 py-3 text-gray-600">
                    {row.district_name ? `${row.district_name}, ${row.province}` : row.province ?? <span className="text-gray-400">National</span>}
                  </td>
                  <td className="px-4 py-3 text-right font-data tabular-nums">{row.year}</td>
                  <td className="px-4 py-3 text-right whitespace-nowrap font-data tabular-nums">
                    {Number(row.yield_kg_per_acre).toLocaleString()} kg/ac
                    <p className="text-xs text-gray-400">{(row.yield_kg_per_acre / 40).toFixed(1)} mds/ac</p>
                  </td>
                  <td className="px-4 py-3 hidden lg:table-cell text-xs text-gray-500 max-w-56 truncate" title={row.source}>{row.source}</td>
                  <td className="px-4 py-3">
                    <button onClick={() => toggleActive(row)} title="Toggle">
                      <Badge variant={row.active ? 'green' : 'gray'} dot>{row.active ? 'Included' : 'Excluded'}</Badge>
                    </button>
                  </td>
                  <td className="px-4 py-3 text-right whitespace-nowrap">
                    <button className="btn-secondary text-xs py-1 px-3" onClick={() => setEditing({ id: row.id, form: { ...emptyForm(), ...row, province: row.province ?? '', district_name: row.district_name ?? '', notes: row.notes ?? '' } })}>Edit</button>
                    <button className="btn-ghost text-xs py-1 px-2 ml-1 text-clay" onClick={() => remove(row)}>Delete</button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <Pager total={data.total} offset={filters.offset} onChange={(offset) => setFilters((f) => ({ ...f, offset }))} />
      </div>

      <Modal open={!!editing} onClose={() => setEditing(null)} title={editing?.id ? 'Edit observation' : 'Add observation'} size="md">
        {editing && (
          <ObservationForm
            crops={crops}
            initial={editing.form}
            onCancel={() => setEditing(null)}
            onSave={async (form) => {
              const observation = toObservation(form);
              if (editing.id) await agroApi.updateYield(editing.id, observation);
              else await agroApi.createYield(observation);
              toast.success('Saved — retrain the model to use the change');
              setEditing(null);
              load(filters);
            }}
          />
        )}
      </Modal>

      <Modal open={importing} onClose={() => setImporting(false)} title="Import yield observations" size="lg">
        {importing && (
          <ImportForm
            onCancel={() => setImporting(false)}
            onImported={() => { setImporting(false); load(filters); }}
          />
        )}
      </Modal>
    </div>
  );
}

export function Pager({ total, offset, onChange, pageSize = PAGE_SIZE }) {
  if (total <= pageSize) return null;
  const from = offset + 1;
  const to = Math.min(offset + pageSize, total);
  return (
    <div className="px-4 py-3 border-t border-gray-200 flex items-center gap-2 text-sm text-gray-500">
      <span>{from}–{to} of {total}</span>
      <button className="btn-secondary text-xs py-1 px-3 ml-auto" disabled={offset === 0} onClick={() => onChange(Math.max(0, offset - pageSize))}>Previous</button>
      <button className="btn-secondary text-xs py-1 px-3" disabled={to >= total} onClick={() => onChange(offset + pageSize)}>Next</button>
    </div>
  );
}

function ObservationForm({ crops, initial, onSave, onCancel }) {
  const [form, setForm] = useState(initial);
  const [busy, setBusy] = useState(false);
  const set = (key) => (e) => setForm((f) => ({ ...f, [key]: e.target.type === 'checkbox' ? e.target.checked : e.target.value }));

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true);
    try {
      await onSave(form);
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <form onSubmit={submit} className="space-y-4">
      <div className="grid grid-cols-2 gap-3">
        <div className="col-span-2">
          <label className="label">Crop</label>
          <select className="input" required value={form.crop_id} onChange={set('crop_id')}>
            <option value="">Choose a crop</option>
            {crops.map((c) => <option key={c.id} value={c.id}>{c.name_en}</option>)}
          </select>
        </div>
        <div>
          <label className="label">Province</label>
          <select className="input" value={form.province} onChange={set('province')}>
            <option value="">National figure</option>
            {PROVINCES.map((p) => <option key={p} value={p}>{p}</option>)}
          </select>
        </div>
        <div>
          <label className="label">District <span className="text-gray-400 font-normal">(optional)</span></label>
          <input className="input" value={form.district_name} onChange={set('district_name')} disabled={!form.province} placeholder="e.g. Okara" />
        </div>
        <div>
          <label className="label">Year</label>
          <input className="input" type="number" min={1950} max={2100} required value={form.year} onChange={set('year')} />
        </div>
        <div>
          <label className="label">Yield (kg/acre)</label>
          <input className="input" type="number" min={0.1} step="any" required value={form.yield_kg_per_acre} onChange={set('yield_kg_per_acre')} />
          {form.yield_kg_per_acre && <p className="text-xs text-gray-400 mt-1">= {(form.yield_kg_per_acre / 40).toFixed(1)} maunds/acre</p>}
        </div>
        <div className="col-span-2">
          <label className="label">Source</label>
          <input className="input" required value={form.source} onChange={set('source')} placeholder="e.g. Crop Reporting Service Punjab, 2023-24" />
        </div>
        <div className="col-span-2">
          <label className="label">Notes</label>
          <input className="input" value={form.notes} onChange={set('notes')} />
        </div>
      </div>
      <label className="flex items-center gap-2 text-sm text-gray-700">
        <input type="checkbox" checked={form.active} onChange={set('active')} />
        Include in training
      </label>
      <div className="flex justify-end gap-2 pt-2">
        <button type="button" className="btn-secondary" onClick={onCancel}>Cancel</button>
        <button type="submit" className="btn-primary" disabled={busy}>{busy ? 'Saving…' : 'Save'}</button>
      </div>
    </form>
  );
}

function ImportForm({ onImported, onCancel }) {
  const [rows, setRows]   = useState(null);
  const [problem, setProblem] = useState(null);
  const [busy, setBusy]   = useState(false);

  const readFile = async (file) => {
    setRows(null);
    setProblem(null);
    if (!file) return;
    try {
      setRows(csvToObservations(await file.text()));
    } catch (err) {
      setProblem(err.message);
    }
  };

  const submit = async () => {
    setBusy(true);
    try {
      const res = await agroApi.importYields(rows);
      toast.success(`Imported ${res.count} observations — retrain the model to use them`);
      onImported();
    } catch (err) {
      setProblem(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-4 text-sm">
      <p className="text-gray-600">
        A CSV with a header row. Columns: <code className="text-xs bg-gray-100 px-1 rounded">{CSV_COLUMNS.join(', ')}</code>.
        Required: {REQUIRED_COLUMNS.join(', ')}. Leave <i>province</i> empty for a national figure. The import is all or nothing:
        one bad row rejects the file and nothing is saved.
      </p>
      <input type="file" accept=".csv,text/csv" onChange={(e) => readFile(e.target.files?.[0])} className="block text-sm" />
      {problem && <p className="text-clay bg-clay-soft rounded px-3 py-2 whitespace-pre-wrap">{problem}</p>}
      {rows && (
        <div className="soft-box border border-gray-200 rounded overflow-hidden">
          <p className="px-3 py-2 bg-gray-50 text-xs text-gray-500">{rows.length} rows — first {Math.min(rows.length, 5)} shown</p>
          <table className="w-full text-xs">
            <tbody className="divide-y divide-gray-100">
              {rows.slice(0, 5).map((r, i) => (
                <tr key={i}>
                  <td className="px-3 py-1.5">{r.crop_id}</td>
                  <td className="px-3 py-1.5">{r.district_name ? `${r.district_name}, ${r.province}` : r.province ?? 'National'}</td>
                  <td className="px-3 py-1.5">{r.year}</td>
                  <td className="px-3 py-1.5 text-right">{r.yield_kg_per_acre} kg/ac</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <div className="flex justify-end gap-2 pt-2">
        <button type="button" className="btn-secondary" onClick={onCancel}>Cancel</button>
        <button type="button" className="btn-primary" disabled={!rows?.length || busy} onClick={submit}>
          {busy ? 'Importing…' : `Import ${rows?.length ?? ''} rows`}
        </button>
      </div>
    </div>
  );
}
