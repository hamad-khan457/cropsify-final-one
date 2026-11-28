import { useEffect, useState, useCallback } from 'react';
import { adminApi } from '../api/adminApi';
import Badge from '../components/ui/Badge';
import Pagination from '../components/ui/Pagination';
import { PageLoader } from '../components/ui/Spinner';
import toast from 'react-hot-toast';
import { format } from 'date-fns';

// NFR-S5: every recorded admin action. Read-only here, and append-only in the
// database — a trigger refuses UPDATE and DELETE on the table.
const ACTIONS = {
  'user.deactivate':      { label: 'Account deactivated', variant: 'red' },
  'user.activate':        { label: 'Account activated',   variant: 'green' },
  'plan.grant':           { label: 'Pro granted',         variant: 'purple' },
  'plan.revoke':          { label: 'Pro removed',         variant: 'gray' },
  'salary_scale.publish': { label: 'Salary scale published', variant: 'amber' },
  'moderation.dismiss':   { label: 'Report dismissed',    variant: 'gray' },
  'moderation.warn':      { label: 'Author warned',       variant: 'amber' },
  'moderation.hide':      { label: 'Content hidden',      variant: 'red' },
  'moderation.uphold':    { label: 'Appeal upheld',       variant: 'gray' },
  'moderation.overturn':  { label: 'Appeal overturned',   variant: 'green' },
  'setting.update':       { label: 'Setting changed',     variant: 'blue' },
  'announcement.publish': { label: 'Announcement published', variant: 'blue' },
  'announcement.end':     { label: 'Announcement ended',  variant: 'gray' },
  'export.download':      { label: 'Data exported',       variant: 'purple' },
  'report_schedule.create':  { label: 'Report scheduled', variant: 'blue' },
  'report_schedule.disable': { label: 'Report schedule off', variant: 'gray' },
};

export default function AuditLog() {
  const [data, setData] = useState({ entries: [], pagination: null });
  const [loading, setLoading] = useState(true);
  const [filters, setFilters] = useState({ action: '', page: 1 });

  const fetchLog = useCallback(async (f) => {
    setLoading(true);
    try {
      setData(await adminApi.getAuditLog({ ...f, action: f.action || undefined, limit: 25 }));
    } catch (err) {
      toast.error(err.message);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { fetchLog(filters); }, [filters, fetchLog]);

  return (
    <div className="space-y-4">
      <div className="card p-4 flex flex-wrap gap-3 items-center justify-between">
        <div>
          <h1 className="text-base font-semibold text-gray-900">Admin audit log</h1>
          <p className="text-xs text-gray-500">
            Every account suspension, plan grant and salary-scale change, with who did it and why.
            Entries cannot be edited or deleted.
          </p>
        </div>
        <select
          className="input w-auto"
          value={filters.action}
          onChange={(e) => setFilters({ action: e.target.value, page: 1 })}
        >
          <option value="">All actions</option>
          {Object.entries(ACTIONS).map(([key, a]) => (
            <option key={key} value={key}>{a.label}</option>
          ))}
        </select>
      </div>

      <div className="card overflow-hidden">
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="bg-gray-50 border-b border-gray-200">
                <Th>When</Th>
                <Th>Action</Th>
                <Th>Target</Th>
                <Th className="hidden md:table-cell">Reason</Th>
                <Th className="hidden lg:table-cell">By</Th>
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100">
              {loading ? (
                <tr><td colSpan={5} className="py-16 text-center"><PageLoader /></td></tr>
              ) : data.entries.length === 0 ? (
                <tr><td colSpan={5} className="py-16 text-center text-gray-400">No admin actions recorded yet</td></tr>
              ) : (
                data.entries.map((e) => {
                  const a = ACTIONS[e.action] ?? { label: e.action, variant: 'gray' };
                  return (
                    <tr key={e.id} className="align-top">
                      <td className="px-4 py-3 text-xs text-gray-500 whitespace-nowrap">
                        {format(new Date(e.created_at), 'dd MMM yyyy, HH:mm')}
                      </td>
                      <td className="px-4 py-3"><Badge variant={a.variant}>{a.label}</Badge></td>
                      <td className="px-4 py-3">
                        <Target entry={e} />
                      </td>
                      <td className="px-4 py-3 text-gray-700 hidden md:table-cell max-w-sm">
                        {e.reason || <span className="text-gray-300">—</span>}
                      </td>
                      <td className="px-4 py-3 text-xs text-gray-500 hidden lg:table-cell">
                        {e.admin_email || e.admin_id}
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
        {data.pagination && (
          <div className="px-4 border-t border-gray-200">
            <Pagination
              pagination={data.pagination}
              onPageChange={(p) => setFilters((f) => ({ ...f, page: p }))}
            />
          </div>
        )}
      </div>
    </div>
  );
}

function Target({ entry }) {
  if (entry.target_type === 'salary_scale') {
    const bands = entry.detail?.bands?.length ?? 0;
    const moved = entry.detail?.reratedAssignments ?? 0;
    return (
      <p className="text-xs text-gray-600">
        {bands} band{bands === 1 ? '' : 's'} · {moved} manager salar{moved === 1 ? 'y' : 'ies'} re-rated
      </p>
    );
  }
  const d = entry.detail || {};
  if (entry.target_type === 'setting') {
    return <p className="text-xs text-gray-600 font-mono">{d.key}: {String(d.from)} → {String(d.to)}</p>;
  }
  if (entry.target_type === 'export') {
    return <p className="text-xs text-gray-600">{d.dataset} · {d.format} · {d.from} to {d.to} · {d.rows} rows</p>;
  }
  if (entry.target_type === 'content_report') {
    return <p className="text-xs text-gray-600">{d.entityType?.replace('_', ' ')} · report {entry.target_id?.slice(0, 8)}</p>;
  }
  if (entry.target_type === 'announcement') {
    return <p className="text-xs text-gray-600">{d.title}</p>;
  }
  if (entry.target_type === 'report_schedule') {
    return <p className="text-xs text-gray-600">{d.dataset} · {d.frequency}</p>;
  }
  if (entry.target_name) {
    return (
      <div className="min-w-0">
        <p className="font-medium text-gray-900 truncate">{entry.target_name}</p>
        <p className="text-xs text-gray-400 truncate">{entry.target_email}</p>
      </div>
    );
  }
  // The user has since been removed; the trail outlives them.
  return <p className="text-xs text-gray-400">Removed user · {entry.target_id?.slice(0, 8)}</p>;
}

function Th({ children, className = '' }) {
  return (
    <th className={`px-4 py-3 text-left text-xs font-semibold text-gray-500 uppercase tracking-wider ${className}`}>
      {children}
    </th>
  );
}
