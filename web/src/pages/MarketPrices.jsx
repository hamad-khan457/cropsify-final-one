import { useCallback, useEffect, useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { format } from 'date-fns';
import { agroApi, PROVINCES } from '../api/agroApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import { PageLoader } from '../components/ui/Spinner';
import PageHeader from '../components/ui/PageHeader';

const today = () => format(new Date(), 'yyyy-MM-dd');

const emptyForm = () => ({
  crop_id: '', province: '', price_pkr_per_40kg: '', input_cost_pkr_per_acre: '',
  effective_from: today(), source: '', notes: '',
});

function toPrice(form) {
  return {
    crop_id: form.crop_id,
    province: form.province || null,
    price_pkr_per_40kg: Number(form.price_pkr_per_40kg),
    input_cost_pkr_per_acre: Number(form.input_cost_pkr_per_acre),
    effective_from: form.effective_from,
    source: form.source.trim(),
    notes: form.notes?.trim() || null,
  };
}

/** Ids of the rows /recommend uses today: the latest effective_from on or before today per crop + province. */
function inForceIds(rows) {
  const now = today();
  const best = new Map();
  for (const r of rows) {
    if (r.effective_from > now) continue;
    const key = `${r.crop_id}|${r.province ?? ''}`;
    const current = best.get(key);
    if (!current || r.effective_from > current.effective_from) best.set(key, r);
  }
  return new Set([...best.values()].map((r) => r.id));
}

const pkr = (v) => `PKR ${Number(v).toLocaleString()}`;

export default function MarketPrices() {
  const [crops, setCrops]     = useState([]);
  const [rows, setRows]       = useState([]);
  const [loading, setLoading] = useState(true);
  const [cropFilter, setCropFilter] = useState('');
  const [editing, setEditing] = useState(null);
  const [importing, setImporting] = useState(false);

  const cropName = useMemo(() => Object.fromEntries(crops.map((c) => [c.id, c.name_en])), [crops]);
  const inForce = useMemo(() => inForceIds(rows), [rows]);

  useEffect(() => {
    agroApi.listCrops().then(setCrops).catch((err) => toast.error(err.message));
  }, []);

  const load = useCallback(async (crop) => {
    setLoading(true);
    try {
      const res = await agroApi.listPrices({ limit: 1000, ...(crop ? { crop_id: crop } : {}) });
      setRows(res.rows);
    } catch (err) {
      toast.error(err.message);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { load(cropFilter); }, [cropFilter, load]);

  const remove = async (row) => {
    if (!window.confirm(`Delete this ${cropName[row.crop_id] ?? row.crop_id} price?`)) return;
    try {
      await agroApi.deletePrice(row.id);
      toast.success('Price deleted');
      load(cropFilter);
    } catch (err) {
      toast.error(err.message);
    }
  };

  const importAmis = async () => {
    if (!window.confirm("Fetch today's Punjab mandi prices from AMIS.pk now? This can take a few minutes.")) return;
    setImporting(true);
    try {
      const r = await agroApi.importAmisPrices();
      const failed = Object.keys(r.commodities_failed).length;
      toast.success(`AMIS ${r.price_dates.join(', ')}: ${r.prices_created.length} new, ${r.prices_updated.length} corrected, `
        + `${r.prices_unchanged.length} unchanged${failed ? `; ${failed} commodity page(s) failed` : ''}`);
      load(cropFilter);
    } catch (err) {
      toast.error(err.message);
    } finally {
      setImporting(false);
    }
  };

  return (
    <div className="flex flex-col gap-8">
      <PageHeader
        title="Market prices"
        description={(
          <>
            The <b className="text-ink font-semibold">economics</b> stage: farm-gate price per 40 kg and input cost per acre. A provincial price beats
            the national one, and the latest price in force today is used; changes reach landowners immediately. Punjab
            prices are imported from <b className="text-ink font-semibold">AMIS.pk</b> every six hours (the median fair-quality mandi price, with the
            input cost carried over from the latest price entered here). A price you enter for the same day is never
            overwritten.
          </>
        )}
      >
        <button className="btn-secondary h-11 px-5" disabled={importing} onClick={importAmis}>
          {importing ? 'Importing from AMIS…' : 'Import from AMIS now'}
        </button>
        <button className="btn-primary h-11 px-5" onClick={() => setEditing({ form: emptyForm() })}>Add price</button>
      </PageHeader>

      <div className="flex flex-wrap gap-3 items-center">
        <select className="input w-auto min-w-[12rem]" aria-label="Crop" value={cropFilter} onChange={(e) => setCropFilter(e.target.value)}>
          <option value="">All crops</option>
          {crops.map((c) => <option key={c.id} value={c.id}>{c.name_en}</option>)}
        </select>
      </div>

      <div className="card overflow-hidden">
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-line text-left text-[0.5938rem] font-semibold text-muted uppercase tracking-[0.2em] whitespace-nowrap">
                <th className="px-4 py-3">Crop</th>
                <th className="px-4 py-3">Scope</th>
                <th className="px-4 py-3 text-right">Price / 40 kg</th>
                <th className="px-4 py-3 text-right">Input cost / acre</th>
                <th className="px-4 py-3">From</th>
                <th className="px-4 py-3 hidden lg:table-cell">Source</th>
                <th className="px-4 py-3 text-right">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100">
              {loading ? (
                <tr><td colSpan={7} className="py-16"><PageLoader /></td></tr>
              ) : rows.length === 0 ? (
                <tr><td colSpan={7} className="py-16 text-center text-gray-400">No prices yet</td></tr>
              ) : rows.map((row) => (
                <tr key={row.id} className="hover:bg-gray-50">
                  <td className="px-4 py-3 font-medium text-gray-900">{cropName[row.crop_id] ?? row.crop_id}</td>
                  <td className="px-4 py-3 text-gray-600">{row.province ?? 'National'}</td>
                  <td className="px-4 py-3 text-right whitespace-nowrap font-data tabular-nums">{pkr(row.price_pkr_per_40kg)}</td>
                  <td className="px-4 py-3 text-right whitespace-nowrap font-data tabular-nums">{pkr(row.input_cost_pkr_per_acre)}</td>
                  <td className="px-4 py-3 whitespace-nowrap">
                    <span className="font-data tabular-nums">{row.effective_from}</span>
                    {inForce.has(row.id) && <span className="ml-2"><Badge variant="green">in force</Badge></span>}
                    {row.effective_from > today() && <span className="ml-2"><Badge variant="blue">scheduled</Badge></span>}
                  </td>
                  <td className="px-4 py-3 hidden lg:table-cell text-xs text-gray-500 max-w-56 truncate" title={row.source}>{row.source}</td>
                  <td className="px-4 py-3 text-right whitespace-nowrap">
                    <button className="btn-secondary text-xs py-1 px-3" onClick={() => setEditing({ id: row.id, form: { ...emptyForm(), ...row, province: row.province ?? '', notes: row.notes ?? '' } })}>Edit</button>
                    <button className="btn-ghost text-xs py-1 px-2 ml-1 text-clay" onClick={() => remove(row)}>Delete</button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>

      <Modal open={!!editing} onClose={() => setEditing(null)} title={editing?.id ? 'Edit price' : 'Add price'} size="md">
        {editing && (
          <PriceForm
            crops={crops}
            initial={editing.form}
            onCancel={() => setEditing(null)}
            onSave={async (form) => {
              const price = toPrice(form);
              if (editing.id) await agroApi.updatePrice(editing.id, price);
              else await agroApi.createPrice(price);
              toast.success('Price saved');
              setEditing(null);
              load(cropFilter);
            }}
          />
        )}
      </Modal>
    </div>
  );
}

function PriceForm({ crops, initial, onSave, onCancel }) {
  const [form, setForm] = useState(initial);
  const [busy, setBusy] = useState(false);
  const set = (key) => (e) => setForm((f) => ({ ...f, [key]: e.target.value }));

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
          <label className="label">Scope</label>
          <select className="input" value={form.province} onChange={set('province')}>
            <option value="">National</option>
            {PROVINCES.map((p) => <option key={p} value={p}>{p}</option>)}
          </select>
        </div>
        <div>
          <label className="label">Effective from</label>
          <input className="input" type="date" required value={form.effective_from} onChange={set('effective_from')} />
        </div>
        <div>
          <label className="label">Price (PKR / 40 kg)</label>
          <input className="input" type="number" min={1} step="any" required value={form.price_pkr_per_40kg} onChange={set('price_pkr_per_40kg')} />
        </div>
        <div>
          <label className="label">Input cost (PKR / acre)</label>
          <input className="input" type="number" min={0} step="any" required value={form.input_cost_pkr_per_acre} onChange={set('input_cost_pkr_per_acre')} />
        </div>
        <div className="col-span-2">
          <label className="label">Source</label>
          <input className="input" required value={form.source} onChange={set('source')} placeholder="e.g. AMIS Punjab, Okara market, week 37" />
        </div>
        <div className="col-span-2">
          <label className="label">Notes</label>
          <input className="input" value={form.notes} onChange={set('notes')} />
        </div>
      </div>
      <div className="flex justify-end gap-2 pt-2">
        <button type="button" className="btn-secondary" onClick={onCancel}>Cancel</button>
        <button type="submit" className="btn-primary" disabled={busy}>{busy ? 'Saving…' : 'Save'}</button>
      </div>
    </form>
  );
}
