import { useCallback, useEffect, useState } from 'react';
import toast from 'react-hot-toast';
import { format } from 'date-fns';
import { adminApi } from '../api/adminApi';
import Badge from '../components/ui/Badge';
import { PageLoader } from '../components/ui/Spinner';

const pkr = (v) => `PKR ${Number(v).toLocaleString()}`;
const DEFAULT_BANDS = [
  { min_acres: 0, max_acres: 10, monthly_salary_pkr: 30000 },
  { min_acres: 10, max_acres: 25, monthly_salary_pkr: 45000 },
  { min_acres: 25, max_acres: null, monthly_salary_pkr: 60000 },
];

/** "0 – 10 acres", "25+ acres". */
const bandLabel = (b) => (b.max_acres === null ? `${b.min_acres}+ acres` : `${b.min_acres} – ${b.max_acres} acres`);

/**
 * The same rule the server applies, checked here first so the admin sees the
 * problem before publishing. The server still decides.
 */
function problemWith(bands) {
  if (!bands.length) return 'Add at least one band.';
  if (Number(bands[0].min_acres) !== 0) return 'The first band must start at 0 acres.';
  for (let i = 0; i < bands.length; i += 1) {
    const b = bands[i];
    if (!(Number(b.monthly_salary_pkr) > 0)) return `Band ${i + 1}: enter a monthly salary.`;
    const last = i === bands.length - 1;
    if (!last && !(Number(b.max_acres) > Number(b.min_acres))) {
      return `Band ${i + 1}: the upper bound must be above ${b.min_acres} acres.`;
    }
  }
  return null;
}

/**
 * Manager salary scale: monthly salary by parcel-area band.
 *
 * A new manager's salary is the band for the parcel's measured area; the
 * landowner may adjust it. Publishing makes a new version — the old ones stay
 * below as the record — and moves every manager still on the scale to their new
 * band from today. Salaries a landowner set by hand are not touched.
 */
export default function ManagerSalaryScale() {
  const [data, setData] = useState(null);
  const [loading, setLoading] = useState(true);
  const [bands, setBands] = useState(DEFAULT_BANDS);
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const res = await adminApi.getSalaryScale();
      setData(res);
      if (res.current) setBands(res.current.bands);
    } catch (err) {
      toast.error(err.message);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { load(); }, [load]);

  // Each band starts where the previous ends, so only upper bounds are typed.
  const setMax = (i, value) => setBands((bs) => bs.map((b, j) => {
    if (j === i) return { ...b, max_acres: value === '' ? '' : Number(value) };
    if (j === i + 1) return { ...b, min_acres: value === '' ? '' : Number(value) };
    return b;
  }));
  const setSalary = (i, value) => setBands((bs) => bs.map((b, j) => (j === i ? { ...b, monthly_salary_pkr: value } : b)));
  const addBand = () => setBands((bs) => {
    const last = bs[bs.length - 1];
    const cut = Number(last.min_acres) + 10;
    return [...bs.slice(0, -1), { ...last, max_acres: cut }, { min_acres: cut, max_acres: null, monthly_salary_pkr: '' }];
  });
  const removeBand = (i) => setBands((bs) => {
    if (bs.length === 1) return bs;
    const next = bs.filter((_, j) => j !== i);
    // Close the gap: the following band takes over the removed band's start.
    if (i < next.length) next[i] = { ...next[i], min_acres: i === 0 ? 0 : next[i - 1].max_acres };
    next[next.length - 1] = { ...next[next.length - 1], max_acres: null };
    return next;
  });

  const problem = problemWith(bands);

  const publish = async () => {
    if (problem) return toast.error(problem);
    if (note.trim().length < 3) return toast.error('Say why the scale is changing');
    if (!window.confirm('Publish this scale? Managers still on the scale move to their new band from today.')) return;
    setBusy(true);
    try {
      const payload = bands.map((b) => ({
        min_acres: Number(b.min_acres),
        max_acres: b.max_acres === null || b.max_acres === '' ? null : Number(b.max_acres),
        monthly_salary_pkr: Number(b.monthly_salary_pkr),
      }));
      const res = await adminApi.publishSalaryScale(payload, note.trim());
      toast.success(`Scale published. ${res.reratedAssignments} manager salar${res.reratedAssignments === 1 ? 'y' : 'ies'} moved to the new bands.`);
      setNote('');
      load();
    } catch (err) {
      toast.error(err.response?.data?.errors?.[0]?.message || err.message);
    } finally {
      setBusy(false);
    }
  };

  if (loading) return <PageLoader />;

  return (
    <div className="space-y-4">
      <div className="card p-4 text-sm text-gray-600">
        A manager is paid a <b>monthly salary</b>. When a landowner assigns one, the salary is the band below for the
        parcel&apos;s <b>measured</b> area (from its drawn boundary). The landowner may adjust it for one manager, with a
        reason. Publishing a new scale moves every manager still on the scale to their new band <b>from today</b>;
        earlier days stay at the old salary, and salaries a landowner set by hand are left alone.
      </div>

      <div className="card overflow-hidden">
        <div className="px-4 py-3 border-b border-gray-200 flex items-center">
          <h2 className="font-semibold text-gray-900">Edit the scale</h2>
          {data?.current && (
            <span className="ml-3 text-xs text-gray-500">
              current since {data.current.effective_from?.slice(0, 10)}
            </span>
          )}
          <button className="btn-secondary ml-auto text-xs py-1 px-3" onClick={addBand}>Add band</button>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="bg-gray-50 border-b border-gray-200 text-left text-xs font-semibold text-gray-500 uppercase tracking-wider">
                <th className="px-4 py-3">From (acres)</th>
                <th className="px-4 py-3">Up to (acres)</th>
                <th className="px-4 py-3 text-right">Monthly salary (PKR)</th>
                <th className="px-4 py-3" />
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100">
              {bands.map((b, i) => (
                <tr key={i}>
                  <td className="px-4 py-3 text-gray-600">{b.min_acres}</td>
                  <td className="px-4 py-3">
                    {i === bands.length - 1
                      ? <span className="text-gray-400">no limit</span>
                      : <input className="input w-28" type="number" min="0" step="0.5" value={b.max_acres ?? ''} onChange={(e) => setMax(i, e.target.value)} />}
                  </td>
                  <td className="px-4 py-3 text-right">
                    <input className="input w-36 text-right" type="number" min="1" step="500" value={b.monthly_salary_pkr} onChange={(e) => setSalary(i, e.target.value)} />
                  </td>
                  <td className="px-4 py-3 text-right">
                    {bands.length > 1 && (
                      <button className="btn-ghost text-xs py-1 px-2 text-red-600" onClick={() => removeBand(i)}>Remove</button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <div className="p-4 border-t border-gray-200 space-y-3">
          {problem && <p className="text-sm text-red-600">{problem}</p>}
          <label className="block">
            <span className="text-xs font-semibold text-gray-500 uppercase tracking-wider">Reason (kept with this version)</span>
            <input className="input mt-1" value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. 2026 salary review — wages up 10%" />
          </label>
          <div className="flex justify-end">
            <button className="btn-primary" disabled={busy || !!problem} onClick={publish}>
              {busy ? 'Publishing…' : 'Publish new scale'}
            </button>
          </div>
        </div>
      </div>

      <div className="card overflow-hidden">
        <div className="px-4 py-3 border-b border-gray-200">
          <h2 className="font-semibold text-gray-900">History</h2>
        </div>
        {(data?.history ?? []).length === 0 ? (
          <p className="p-6 text-sm text-gray-400 text-center">
            No scale published yet. Until one is, landowners enter each manager&apos;s salary themselves.
          </p>
        ) : (
          <ul className="divide-y divide-gray-100">
            {data.history.map((s, i) => (
              <li key={s.id} className="px-4 py-3 text-sm">
                <div className="flex items-center gap-2">
                  <span className="font-medium text-gray-900">{format(new Date(s.created_at), 'd MMM yyyy, HH:mm')}</span>
                  {i === 0 && <Badge variant="green">current</Badge>}
                  <span className="text-gray-500">by {s.created_by_name ?? 'an admin'}</span>
                </div>
                <p className="text-gray-600 mt-1">{s.note}</p>
                <p className="text-xs text-gray-500 mt-1">
                  {s.bands.map((b) => `${bandLabel(b)}: ${pkr(b.monthly_salary_pkr)}`).join(' · ')}
                </p>
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}
