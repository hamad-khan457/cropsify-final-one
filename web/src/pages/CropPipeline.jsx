import { useCallback, useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import toast from 'react-hot-toast';
import { format } from 'date-fns';
import { agroApi } from '../api/agroApi';
import Badge from '../components/ui/Badge';
import Modal from '../components/ui/Modal';
import { PageLoader } from '../components/ui/Spinner';
import PageHeader from '../components/ui/PageHeader';
import StatStrip from '../components/ui/StatStrip';
import Panel from '../components/ui/Panel';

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
    <div className="flex flex-col gap-10">
      <PageHeader
        title="Recommendation pipeline"
        description="How a crop recommendation is built, stage by stage, and the data and model behind each one."
      >
        <button className="btn-primary h-11 px-5" onClick={() => setTraining(true)}>Train new model</button>
      </PageHeader>

      {/* The pipeline: four stages read left to right. */}
      <ol className="card grid sm:grid-cols-2 xl:grid-cols-4">
        {STAGES.map((s, i) => (
          <li
            key={s.n}
            className={`p-6 flex flex-col border-line ${i > 0 ? 'border-t sm:border-t-0' : ''} ${i % 2 === 1 ? 'sm:border-l' : ''} ${i >= 2 ? 'sm:border-t xl:border-t-0' : ''} ${i === 2 ? 'xl:border-l' : ''}`}
          >
            <span className="self-start inline-flex items-center justify-center w-10 h-10 rounded-[14px] bg-sage-soft font-figure tabular-nums text-base text-forest">{String(s.n).padStart(2, '0')}</span>
            <p className="mt-3 font-semibold">{s.title}</p>
            <p className="mt-1.5 flex-1 text-[0.8125rem] leading-relaxed text-muted">{s.text}</p>
            {s.to && (
              <Link to={s.to} className="self-start mt-4 -ml-2 px-2 py-1.5 rounded-lg text-[0.8125rem] font-semibold text-forest hover:bg-sage-soft transition-colors">
                Manage →
              </Link>
            )}
          </li>
        ))}
      </ol>

      {summary.training_data_changed_since_active_model && (
        <div className="soft-box rounded border border-ochre/30 bg-ochre-soft px-6 py-4 flex flex-wrap items-center gap-4">
          <p className="text-sm text-ochre flex-1 min-w-60">
            The training data has changed since the active model was trained. Recommendations still use the old model until you retrain.
          </p>
          <button className="btn-primary" onClick={() => setTraining(true)}>Retrain now</button>
        </div>
      )}

      <StatStrip
        items={[
          { label: 'Active observations', value: summary.observations.active, hint: `${fmt(summary.observations.total)} in total` },
          { label: 'Crops with training data', value: `${summary.crops.length - uncovered.length} / ${summary.crops.length}`, tone: uncovered.length ? 'ochre' : undefined },
          { label: 'Crops with a current price', value: `${summary.crops.length - unpriced.length} / ${summary.crops.length}`, tone: unpriced.length ? 'ochre' : undefined },
          {
            label: 'Active model',
            value: active ? `#${active.id}` : 'None',
            hint: active ? `trained ${format(new Date(active.trained_at), 'dd MMM yyyy HH:mm')}` : 'train one to enable yields',
          },
        ]}
      />

      <div className="grid grid-cols-1 xl:grid-cols-3 gap-8 items-start">
        {/* Models */}
        <Panel className="xl:col-span-2" eyebrow="Yield" title="Yield models" flush>
          {active && (
            <div className="px-6 py-3.5 bg-sage-soft border-b border-line text-sm flex flex-wrap gap-x-8 gap-y-1">
              <span className="text-muted">Serving <b className="text-ink">#{active.id}</b></span>
              <span className="text-muted">Rows <b className="text-ink">{fmt(active.training_rows)}</b></span>
              <span className="text-muted">CV MAE <b className="text-ink">{cv ? `${fmt(cv.mae_kg_per_acre, 1)} kg/acre` : 'not validated'}</b></span>
              {cv?.r2 !== undefined && cv?.r2 !== null && <span className="text-muted">R² <b className="text-ink">{fmt(cv.r2, 3)}</b></span>}
              {cv?.improvement_over_baseline_percent != null && <span className="text-muted">vs. crop mean <b className="text-ink">{fmt(cv.improvement_over_baseline_percent, 1)}% better</b></span>}
            </div>
          )}
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-b border-line">
                  <th className="th pl-6">Model</th>
                  <th className="th">Trained</th>
                  <th className="th text-right">Rows</th>
                  <th className="th text-right">k</th>
                  <th className="th text-right">CV MAE</th>
                  <th className="th text-right pr-6">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line-soft">
                {models.length === 0 ? (
                  <tr><td colSpan={6} className="py-10 text-center text-muted">No models trained yet</td></tr>
                ) : models.map((m) => (
                  <tr key={m.id} className="hover:bg-ink/[0.02]">
                    <td className="pl-6 pr-3 py-3.5">
                      <div className="flex items-center gap-2">
                        <span className="font-figure tabular-nums text-[1.05rem]">#{m.id}</span>
                        {m.is_active && <Badge variant="green" dot>Active</Badge>}
                      </div>
                      {m.notes && <p className="text-xs text-muted truncate max-w-72">{m.notes}</p>}
                    </td>
                    <td className="px-3 py-3.5 text-xs text-muted whitespace-nowrap font-data tabular-nums">
                      {format(new Date(m.trained_at), 'dd MMM yyyy HH:mm')}
                    </td>
                    <td className="px-3 py-3.5 text-right font-data tabular-nums">{fmt(m.training_rows)}</td>
                    <td className="px-3 py-3.5 text-right">{fmt(m.metrics?.selected_k, 1)}</td>
                    <td className="px-3 py-3.5 text-right">
                      {m.metrics?.cross_validation ? `${fmt(m.metrics.cross_validation.mae_kg_per_acre, 1)}` : '—'}
                    </td>
                    <td className="pl-3 pr-6 py-3.5 text-right whitespace-nowrap">
                      <button className="btn-ghost" onClick={() => setDetail(m)}>Metrics</button>
                      {!m.is_active && (
                        <button className="btn-secondary ml-1" onClick={() => activate(m)}>Activate</button>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Panel>

        {/* Coverage */}
        <Panel
          eyebrow="Data"
          title="Coverage by crop"
          subtitle="A crop without data or a price is still shown to landowners, but cannot be costed."
          flush
        >
          <ul className="divide-y divide-line-soft max-h-[32rem] overflow-y-auto scrollbar-light">
            {summary.crops.map((c) => (
              <li key={c.crop_id} className="px-6 py-3 flex items-center gap-2 text-sm">
                <span className="flex-1 truncate">{c.name_en}</span>
                <Badge variant={c.active_observations ? (c.active_observations < 3 ? 'yellow' : 'green') : 'red'}>
                  {c.active_observations} obs
                </Badge>
                <Badge variant={c.has_current_price ? 'green' : 'red'}>{c.has_current_price ? 'priced' : 'no price'}</Badge>
              </li>
            ))}
          </ul>
        </Panel>
      </div>

      <TrainModal open={training} onClose={() => setTraining(false)} onTrained={load} />

      <Modal open={!!detail} onClose={() => setDetail(null)} title={detail ? `Model #${detail.id}` : ''} size="lg">
        {detail && <ModelDetail model={detail} />}
      </Modal>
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
          <div key={label} className="bg-gray-50 rounded px-3 py-2">
            <p className="text-xs text-gray-400 font-medium">{label}</p>
            <p className="text-gray-800 mt-0.5">{value}</p>
          </div>
        ))}
      </div>
      {m.note && <p className="text-xs text-ochre bg-ochre-soft rounded px-3 py-2">{m.note}</p>}
      {m.k_search && (
        <div>
          <p className="text-[0.8125rem] font-medium text-muted mb-2">Pooling-strength search</p>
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
          <p className="text-[0.8125rem] font-medium text-muted mb-2">Rows per crop</p>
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
