import { useCallback, useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import toast from 'react-hot-toast';
import { format } from 'date-fns';
import { agroApi } from '../api/agroApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import { PageLoader } from '../components/ui/Spinner';

const STAGES = [
  { n: 1, title: 'Feasibility screen', text: 'Agro-ecological zone, soil, pH, salinity, water and sowing calendar shortlist the crops that can grow.', to: '/knowledge-base' },
  { n: 2, title: 'Yield model', text: 'Trained on the yield observations below; predicts kg/acre for the parcel\'s district and season.', to: '/training-data' },
  { n: 3, title: 'Economics', text: 'Expected yield × market price per 40 kg − input cost per acre.', to: '/market-prices' },
  { n: 4, title: 'Ranking', text: 'Suitability blended with projected profit. Landowners receive the top crops.', to: null },
];

const fmt = (v, digits = 0) => (v === null || v === undefined ? '—' : Number(v).toLocaleString(undefined, { maximumFractionDigits: digits }));

export default function CropPipeline() {
  const [summary, setSummary] = useState(null);
  const [models, setModels]   = useState([]);
  const [loading, setLoading] = useState(true);
  const [training, setTraining] = useState(false);
  const [detail, setDetail]   = useState(null);

  const load = useCallback(async () => {
    try {
      const [s, m] = await Promise.all([agroApi.summary(), agroApi.listModels()]);
      setSummary(s);
      setModels(m);
    } catch (err) {
      toast.error(err.message);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { load(); }, [load]);

  const activate = async (model) => {
    try {
      await agroApi.activateModel(model.id);
      toast.success(`Model #${model.id} is now serving recommendations`);
      load();
    } catch (err) {
      toast.error(err.message);
    }
  };

  if (loading) return <PageLoader />;
  if (!summary) return <p className="text-gray-500">Could not reach the crop recommendation service.</p>;

  const active = summary.active_model;
  const cv = active?.metrics?.cross_validation;
  const uncovered = summary.crops.filter((c) => !c.active_observations);
  const unpriced  = summary.crops.filter((c) => !c.has_current_price);

  return (
    <div className="space-y-6">
      {/* The pipeline */}
      <div className="grid sm:grid-cols-2 lg:grid-cols-4 gap-4">
        {STAGES.map((s) => (
          <div key={s.n} className="card p-4">
            <div className="flex items-center gap-2 mb-2">
              <span className="w-6 h-6 rounded-full bg-primary-700 text-white text-xs font-bold flex items-center justify-center">{s.n}</span>
              <p className="font-semibold text-gray-900 text-sm">{s.title}</p>
            </div>
            <p className="text-xs text-gray-500 leading-relaxed">{s.text}</p>
            {s.to && <Link to={s.to} className="inline-block mt-3 text-xs font-medium text-primary-700 hover:underline">Manage →</Link>}
          </div>
        ))}
      </div>

      {summary.training_data_changed_since_active_model && (
        <div className="card p-4 border-amber-300 bg-amber-50 flex flex-wrap items-center gap-3">
          <p className="text-sm text-amber-800 flex-1 min-w-60">
            The training data has changed since the active model was trained. Recommendations still use the old model until you retrain.
          </p>
          <button className="btn-primary" onClick={() => setTraining(true)}>Retrain now</button>
        </div>
      )}

      {/* KPIs */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        <Stat label="Active observations" value={fmt(summary.observations.active)} sub={`${fmt(summary.observations.total)} in total`} />
        <Stat label="Crops with training data" value={`${summary.crops.length - uncovered.length} / ${summary.crops.length}`} />
        <Stat label="Crops with a current price" value={`${summary.crops.length - unpriced.length} / ${summary.crops.length}`} />
        <Stat label="Active model" value={active ? `#${active.id}` : 'None'} sub={active ? `trained ${format(new Date(active.trained_at), 'dd MMM yyyy HH:mm')}` : 'train one to enable yields'} />
      </div>

      <div className="grid lg:grid-cols-3 gap-6">
        {/* Models */}
        <div className="card lg:col-span-2 overflow-hidden">
          <div className="px-4 py-3 border-b border-gray-200 flex items-center">
            <h2 className="font-semibold text-gray-900">Yield models</h2>
            <button className="btn-primary ml-auto" onClick={() => setTraining(true)}>Train new model</button>
          </div>
          {active && (
            <div className="px-4 py-3 bg-primary-50 border-b border-primary-100 text-sm text-primary-900 flex flex-wrap gap-x-6 gap-y-1">
              <span>Serving: <b>#{active.id}</b></span>
              <span>Rows: <b>{fmt(active.training_rows)}</b></span>
              <span>CV MAE: <b>{cv ? `${fmt(cv.mae_kg_per_acre, 1)} kg/acre` : 'not validated'}</b></span>
              {cv?.r2 !== undefined && cv?.r2 !== null && <span>R²: <b>{fmt(cv.r2, 3)}</b></span>}
              {cv?.improvement_over_baseline_percent != null && <span>vs. crop mean: <b>{fmt(cv.improvement_over_baseline_percent, 1)}% better</b></span>}
            </div>
          )}
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="bg-gray-50 border-b border-gray-200 text-left text-xs font-semibold text-gray-500 uppercase tracking-wider">
                  <th className="px-4 py-3">Model</th>
                  <th className="px-4 py-3">Trained</th>
                  <th className="px-4 py-3 text-right">Rows</th>
                  <th className="px-4 py-3 text-right">k</th>
                  <th className="px-4 py-3 text-right">CV MAE</th>
                  <th className="px-4 py-3 text-right">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-gray-100">
                {models.length === 0 ? (
                  <tr><td colSpan={6} className="py-10 text-center text-gray-400">No models trained yet</td></tr>
                ) : models.map((m) => (
                  <tr key={m.id} className="hover:bg-gray-50">
                    <td className="px-4 py-3">
                      <div className="flex items-center gap-2">
                        <span className="font-medium">#{m.id}</span>
                        {m.is_active && <Badge variant="green" dot>Active</Badge>}
                      </div>
                      {m.notes && <p className="text-xs text-gray-400 truncate max-w-56">{m.notes}</p>}
                    </td>
                    <td className="px-4 py-3 text-xs text-gray-500">
                      {format(new Date(m.trained_at), 'dd MMM yyyy HH:mm')}
                    </td>
                    <td className="px-4 py-3 text-right">{fmt(m.training_rows)}</td>
                    <td className="px-4 py-3 text-right">{fmt(m.metrics?.selected_k, 1)}</td>
                    <td className="px-4 py-3 text-right">
                      {m.metrics?.cross_validation ? `${fmt(m.metrics.cross_validation.mae_kg_per_acre, 1)}` : '—'}
                    </td>
                    <td className="px-4 py-3 text-right whitespace-nowrap">
                      <button className="btn-ghost text-xs py-1 px-2" onClick={() => setDetail(m)}>Metrics</button>
                      {!m.is_active && (
                        <button className="btn-secondary text-xs py-1 px-3 ml-1" onClick={() => activate(m)}>Activate</button>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>

        {/* Coverage */}
        <div className="card overflow-hidden">
          <div className="px-4 py-3 border-b border-gray-200">
            <h2 className="font-semibold text-gray-900">Coverage by crop</h2>
            <p className="text-xs text-gray-400">A crop without data or a price is still shown to landowners, but cannot be costed.</p>
          </div>
          <ul className="divide-y divide-gray-100 max-h-[28rem] overflow-y-auto">
            {summary.crops.map((c) => (
              <li key={c.crop_id} className="px-4 py-2.5 flex items-center gap-2 text-sm">
                <span className="flex-1 truncate">{c.name_en}</span>
                <Badge variant={c.active_observations ? (c.active_observations < 3 ? 'yellow' : 'green') : 'red'}>
                  {c.active_observations} obs
                </Badge>
                <Badge variant={c.has_current_price ? 'green' : 'red'}>{c.has_current_price ? 'priced' : 'no price'}</Badge>
              </li>
            ))}
          </ul>
        </div>
      </div>

      <TrainModal open={training} onClose={() => setTraining(false)} onTrained={load} />

      <Modal open={!!detail} onClose={() => setDetail(null)} title={detail ? `Model #${detail.id}` : ''} size="lg">
        {detail && <ModelDetail model={detail} />}
      </Modal>
    </div>
  );
}

function Stat({ label, value, sub }) {
  return (
    <div className="card p-4">
      <p className="text-xs font-medium text-gray-500">{label}</p>
      <p className="text-2xl font-bold text-gray-900 mt-1">{value}</p>
      {sub && <p className="text-xs text-gray-400 mt-0.5">{sub}</p>}
    </div>
  );
}

function TrainModal({ open, onClose, onTrained }) {
  const [notes, setNotes] = useState('');
  const [activate, setActivate] = useState(true);
  const [busy, setBusy] = useState(false);

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true);
    try {
      const res = await agroApi.trainModel({ activate, notes });
      const cv = res.record.metrics.cross_validation;
      toast.success(
        `Model #${res.record_id} trained on ${res.record.training_rows} rows`
        + (cv ? ` — CV MAE ${cv.mae_kg_per_acre} kg/acre` : ''),
      );
      setNotes('');
      onClose();
      onTrained();
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <Modal open={open} onClose={onClose} title="Train a yield model" size="md">
      <form onSubmit={submit} className="space-y-4">
        <p className="text-sm text-gray-600">
          Trains on every <b>active</b> yield observation. The pooling strength is chosen by cross-validation,
          and the validation error is stored with the model.
        </p>
        <div>
          <label className="label">Notes</label>
          <textarea className="input" rows={3} value={notes} onChange={(e) => setNotes(e.target.value)}
                    placeholder="e.g. added CRS Punjab 2023-24 district yields" />
        </div>
        <label className="flex items-center gap-2 text-sm text-gray-700">
          <input type="checkbox" checked={activate} onChange={(e) => setActivate(e.target.checked)} />
          Serve recommendations with this model as soon as it is trained
        </label>
        <div className="flex justify-end gap-2 pt-2">
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          <button type="submit" className="btn-primary" disabled={busy}>{busy ? 'Training…' : 'Train'}</button>
        </div>
      </form>
    </Modal>
  );
}

function ModelDetail({ model }) {
  const m = model.metrics || {};
  const cv = m.cross_validation;
  return (
    <div className="space-y-5 text-sm">
      <div className="grid grid-cols-2 gap-3">
        {[
          ['Algorithm', model.algorithm],
          ['Trained by', <span key="by" className="font-mono text-xs">{model.trained_by}</span>],
          ['Training rows', fmt(model.training_rows)],
          ['Crops', fmt(m.crops)],
          ['Selected k', fmt(m.selected_k, 1)],
          ['Validation', cv ? cv.method : 'not cross-validated'],
          ['MAE (kg/acre)', cv ? fmt(cv.mae_kg_per_acre, 1) : '—'],
          ['RMSE (kg/acre)', cv ? fmt(cv.rmse_kg_per_acre, 1) : '—'],
          ['MAPE', cv ? `${fmt(cv.mape_percent, 1)}%` : '—'],
          ['R²', cv?.r2 != null ? fmt(cv.r2, 3) : '—'],
          ['Baseline MAE (crop mean)', cv ? fmt(cv.baseline_mae_kg_per_acre, 1) : '—'],
          ['Improvement over baseline', cv?.improvement_over_baseline_percent != null ? `${fmt(cv.improvement_over_baseline_percent, 1)}%` : '—'],
        ].map(([label, value]) => (
          <div key={label} className="bg-gray-50 rounded-lg px-3 py-2">
            <p className="text-xs text-gray-400 font-medium">{label}</p>
            <p className="text-gray-800 mt-0.5">{value}</p>
          </div>
        ))}
      </div>
      {m.note && <p className="text-xs text-amber-700 bg-amber-50 rounded-lg px-3 py-2">{m.note}</p>}
      {m.k_search && (
        <div>
          <p className="text-xs font-semibold text-gray-500 uppercase mb-2">Pooling-strength search</p>
          <div className="flex flex-wrap gap-2">
            {m.k_search.map((k) => (
              <span key={k.k} className={`px-2.5 py-1 rounded-full text-xs border ${k.k === m.selected_k ? 'bg-primary-50 border-primary-300 text-primary-800' : 'bg-gray-50 border-gray-200 text-gray-600'}`}>
                k={k.k}: {k.mae_kg_per_acre ?? '—'}
              </span>
            ))}
          </div>
        </div>
      )}
      {m.rows_per_crop && (
        <div>
          <p className="text-xs font-semibold text-gray-500 uppercase mb-2">Rows per crop</p>
          <div className="flex flex-wrap gap-2">
            {Object.entries(m.rows_per_crop).map(([crop, n]) => (
              <span key={crop} className="px-2.5 py-1 rounded-full text-xs bg-gray-50 border border-gray-200 text-gray-600">{crop}: {n}</span>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}
