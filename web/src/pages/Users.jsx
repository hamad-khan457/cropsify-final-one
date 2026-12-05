import { useEffect, useState, useCallback } from 'react';
import { adminApi } from '../api/adminApi';
import Badge, { roleBadge, ROLE_TONE } from '../components/ui/Badge';
import Pagination from '../components/ui/Pagination';
import Modal from '../components/ui/Modal';
import PageHeader from '../components/ui/PageHeader';
import { PageLoader } from '../components/ui/Spinner';
import toast from 'react-hot-toast';
import { format } from 'date-fns';

const ROLES   = ['', 'landowner', 'manager', 'worker', 'admin'];
const STATUSES = ['', 'active', 'inactive', 'unverified'];

export default function Users() {
  const [data,    setData]    = useState({ users: [], pagination: null });
  const [loading, setLoading] = useState(true);
  const [filters, setFilters] = useState({ search: '', role: '', status: '', page: 1 });
  const [selected, setSelected] = useState(null);
  const [actionLoading, setActionLoading] = useState(false);
  // M10 FE-1: accounts ticked for a bulk action, and the dialog for it.
  const [checked, setChecked] = useState(() => new Set());
  const [bulk, setBulk] = useState(null); // { isActive } while the reason dialog is open

  const fetchUsers = useCallback(async (f) => {
    setLoading(true);
    try {
      const res = await adminApi.listUsers({ ...f, limit: 15 });
      setData(res);
    } catch (err) {
      toast.error(err.message);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { fetchUsers(filters); }, [filters, fetchUsers]);
  useEffect(() => { setChecked(new Set()); }, [filters]);

  const toggleChecked = (id) => setChecked((prev) => {
    const next = new Set(prev);
    if (next.has(id)) next.delete(id); else next.add(id);
    return next;
  });
  const pageIds = data.users.map((u) => u.id);
  const allOnPage = pageIds.length > 0 && pageIds.every((id) => checked.has(id));
  const toggleAll = () => setChecked(allOnPage ? new Set() : new Set(pageIds));

  const setFilter = (key, value) => setFilters((f) => ({ ...f, [key]: value, page: 1 }));

  // FR10.7: a reason is required both ways; the server emails it to the user
  // and records it in the audit log. Resolves true when the change went through.
  const toggleStatus = async (user, reason) => {
    setActionLoading(true);
    try {
      const updated = await adminApi.setUserStatus(user.id, !user.is_active, reason);
      toast.success(`User ${updated.is_active ? 'activated' : 'deactivated'} — they have been emailed`);
      setSelected((prev) => prev ? {
        ...prev,
        is_active: updated.is_active,
        status_reason: reason,
        status_changed_at: new Date().toISOString(),
      } : null);
      fetchUsers(filters);
      return true;
    } catch (err) {
      toast.error(err.message);
      return false;
    } finally {
      setActionLoading(false);
    }
  };

  const togglePro = async (user) => {
    setActionLoading(true);
    try {
      const billing = await adminApi.setUserPlan(user.id, !user.pro_granted);
      toast.success(user.pro_granted ? 'Pro removed' : 'Pro granted');
      setSelected((prev) => prev ? { ...prev, plan: billing.plan, pro_granted: billing.source === 'admin' } : null);
      fetchUsers(filters);
    } catch (err) {
      toast.error(err.message);
    } finally {
      setActionLoading(false);
    }
  };

  const openDetail = async (id) => {
    try {
      const user = await adminApi.getUserById(id);
      setSelected(user);
    } catch (err) {
      toast.error(err.message);
    }
  };

  const total = data.pagination?.total;

  return (
    <div className="flex flex-col gap-7">
      <PageHeader
        title="User management"
        description={total != null ? `${Number(total).toLocaleString()} account${Number(total) === 1 ? '' : 's'}` : undefined}
      />

      {/* Filters */}
      <div className="flex flex-wrap gap-2.5 items-center">
        <div className="flex-[1_1_280px] min-w-0 relative">
          <SearchIcon className="absolute left-3.5 top-1/2 -translate-y-1/2 w-4 h-4 text-muted" />
          <input
            type="text"
            aria-label="Search users"
            placeholder="Search name, email, CNIC…"
            className="input h-11 pl-10"
            value={filters.search}
            onChange={(e) => setFilter('search', e.target.value)}
          />
        </div>
        <select
          aria-label="Filter by role"
          className="input h-11 w-auto pr-9"
          value={filters.role}
          onChange={(e) => setFilter('role', e.target.value)}
        >
          <option value="">All Roles</option>
          {ROLES.filter(Boolean).map((r) => (
            <option key={r} value={r}>{r.charAt(0).toUpperCase() + r.slice(1)}</option>
          ))}
        </select>
        <select
          aria-label="Filter by status"
          className="input h-11 w-auto pr-9"
          value={filters.status}
          onChange={(e) => setFilter('status', e.target.value)}
        >
          <option value="">All Status</option>
          {STATUSES.filter(Boolean).map((s) => (
            <option key={s} value={s}>{s.charAt(0).toUpperCase() + s.slice(1)}</option>
          ))}
        </select>
        {(filters.search || filters.role || filters.status) && (
          <button
            className="btn-ghost h-11"
            onClick={() => setFilters({ search: '', role: '', status: '', page: 1 })}
          >
            Clear
          </button>
        )}
      </div>

      {/* Bulk actions (M10 FE-1) */}
      {checked.size > 0 && (
        <div className="flex flex-wrap items-center gap-3 px-5 py-3 rounded-tile bg-gradient-to-br from-forest to-forest-deep text-white shadow-green">
          <p className="font-serif text-lg">{checked.size} selected</p>
          <div className="ml-auto flex flex-wrap gap-2">
            <button className="btn-danger h-10" onClick={() => setBulk({ isActive: false })}>
              Deactivate selected
            </button>
            <button className="btn h-10 bg-white text-forest hover:bg-sage-soft" onClick={() => setBulk({ isActive: true })}>
              Activate selected
            </button>
            <button className="btn h-10 border border-white/30 text-white hover:bg-white/10" onClick={() => setChecked(new Set())}>
              Clear
            </button>
          </div>
        </div>
      )}

      {/* Table */}
      <div className="card">
        <div className="overflow-x-auto">
          <table className="w-full text-[1rem]">
            <thead>
              <tr className="border-b border-line">
                <th className="w-11 pl-5 pt-4 pb-3.5 text-left">
                  <input type="checkbox" className="w-4 h-4 m-0" aria-label="Select all on this page" checked={allOnPage} onChange={toggleAll} />
                </th>
                <th className="th">User</th>
                <th className="th hidden md:table-cell">Role</th>
                <th className="th">Status</th>
                <th className="th hidden lg:table-cell">Joined</th>
                <th className="th pr-5 !text-right">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-line">
              {loading ? (
                <tr><td colSpan={6} className="py-16 text-center"><PageLoader /></td></tr>
              ) : data.users.length === 0 ? (
                <tr>
                  <td colSpan={6} className="py-16 text-center text-muted">
                    <EmptyIcon className="w-10 h-10 mx-auto mb-2 text-gray-300" />
                    No users found
                  </td>
                </tr>
              ) : (
                data.users.map((user) => (
                  <tr key={user.id} className={`transition-colors ${checked.has(user.id) ? 'bg-brass-soft' : 'hover:bg-sand/60'}`}>
                    <td className="pl-5 py-3.5">
                      <input type="checkbox" className="w-4 h-4 m-0" aria-label={`Select ${user.full_name}`}
                        checked={checked.has(user.id)} onChange={() => toggleChecked(user.id)} />
                    </td>
                    <td className="px-3 py-3.5">
                      <div className="flex items-center gap-3">
                        <div className={`w-9 h-9 rounded-full flex items-center justify-center font-semibold text-xs shrink-0 ${ROLE_TONE[user.role]?.avatar ?? 'bg-line text-ink'}`}>
                          {initials(user.full_name)}
                        </div>
                        <div className="min-w-0">
                          <p className="font-semibold truncate">{user.full_name}</p>
                          <p className="mt-0.5 text-xs text-muted truncate">{user.email}</p>
                        </div>
                      </div>
                    </td>
                    <td className="px-3 py-3.5 hidden md:table-cell">
                      <span className="capitalize">{user.role}</span>
                      {user.plan && (
                        <span className={`ml-1.5 px-2 py-0.5 rounded-full text-[0.82rem] font-semibold ${
                          user.plan === 'pro' ? 'bg-forest text-white' : 'bg-neutral-soft text-neutral'
                        }`}>
                          {user.plan === 'pro' ? 'Pro' : 'Free'}
                        </span>
                      )}
                    </td>
                    <td className="px-3 py-3.5">
                      <div className="flex flex-wrap gap-1">
                        <Badge variant={user.is_active ? 'green' : 'red'}>
                          {user.is_active ? 'Active' : 'Inactive'}
                        </Badge>
                        {!user.is_verified && <Badge variant="yellow">Unverified</Badge>}
                      </div>
                    </td>
                    <td className="px-3 py-3.5 text-muted hidden lg:table-cell font-data tabular-nums whitespace-nowrap">
                      {format(new Date(user.created_at), 'dd MMM yyyy')}
                    </td>
                    <td className="pl-3 pr-5 py-3.5 text-right">
                      <button
                        className="inline-flex items-center gap-1.5 h-9 px-3.5 rounded-xl bg-sage-soft text-[0.94rem] font-semibold text-forest
                                   hover:bg-forest hover:text-white transition-colors"
                        onClick={() => openDetail(user.id)}
                      >
                        <svg className="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.9}
                             strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                          <path d="M2.04 12.32a1 1 0 010-.64C3.42 7.51 7.36 4.5 12 4.5s8.57 3 9.96 7.18a1 1 0 010 .64C20.58 16.49 16.64 19.5 12 19.5s-8.57-3-9.96-7.18z" />
                          <path d="M15 12a3 3 0 11-6 0 3 3 0 016 0z" />
                        </svg>
                        View
                      </button>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
        {data.pagination && data.pagination.pages > 1 && (
          <div className="px-5 border-t border-line-soft">
            <Pagination
              pagination={data.pagination}
              onPageChange={(p) => setFilters((f) => ({ ...f, page: p }))}
            />
          </div>
        )}
      </div>

      <BulkStatusModal
        bulk={bulk}
        userIds={[...checked]}
        onClose={() => setBulk(null)}
        onDone={() => { setBulk(null); setChecked(new Set()); fetchUsers(filters); }}
      />

      {/* User detail modal */}
      <Modal
        open={!!selected}
        onClose={() => setSelected(null)}
        title="User Details"
        size="md"
      >
        {selected && (
          <UserDetailPanel
            user={selected}
            onToggleStatus={toggleStatus}
            onTogglePro={togglePro}
            loading={actionLoading}
          />
        )}
      </Modal>
    </div>
  );
}

function UserDetailPanel({ user, onToggleStatus, onTogglePro, loading }) {
  return (
    <div className="space-y-5">
      {/* Header */}
      <div className="flex items-center gap-4">
        <div className="w-14 h-14 rounded bg-primary-100 text-primary-700 flex items-center justify-center text-xl font-bold">
          {user.full_name?.[0]?.toUpperCase()}
        </div>
        <div>
          <p className="text-lg font-semibold text-gray-900">{user.full_name}</p>
          <p className="text-sm text-gray-500">{user.email}</p>
          <div className="flex gap-2 mt-1 flex-wrap">
            <Badge variant={roleBadge(user.role)}>{user.role}</Badge>
            <Badge variant={user.is_active ? 'green' : 'red'} dot>
              {user.is_active ? 'Active' : 'Inactive'}
            </Badge>
            <Badge variant={user.is_verified ? 'green' : 'yellow'}>
              {user.is_verified ? 'Verified' : 'Unverified'}
            </Badge>
          </div>
        </div>
      </div>

      {/* Info grid */}
      <div className="grid grid-cols-2 gap-3">
        {[
          { label: 'Phone',     value: user.phone    || '—' },
          { label: 'CNIC',      value: user.cnic     || '—' },
          { label: 'Joined',    value: format(new Date(user.created_at), 'dd MMM yyyy') },
          { label: 'Failed Attempts', value: user.failed_attempts ?? 0 },
          { label: 'Locked Until', value: user.locked_until ? format(new Date(user.locked_until), 'dd MMM yyyy HH:mm') : '—' },
          { label: 'User ID',   value: <span className="font-mono text-xs">{user.id.slice(0, 8)}…</span> },
        ].map(({ label, value }) => (
          <div key={label} className="bg-gray-50 rounded px-3 py-2">
            <p className="text-xs text-gray-400 font-medium">{label}</p>
            <p className="text-sm text-gray-800 mt-0.5">{value}</p>
          </div>
        ))}
      </div>

      {/* Notification prefs */}
      {(user.push_alerts != null || user.email_digest != null) && (
        <div>
          <p className="text-[0.94rem] font-medium text-muted mb-2">Notification Preferences</p>
          <div className="flex gap-2 flex-wrap">
            <PrefChip label="Push"  on={user.push_alerts} />
            <PrefChip label="Email" on={user.email_digest} />
            <PrefChip label="SMS"   on={user.sms_alerts} />
          </div>
        </div>
      )}

      {/* Billing & plan — landowners only */}
      {user.plan && (
        <div>
          <p className="text-[0.94rem] font-medium text-muted mb-2">Plan</p>
          <div className="flex items-center justify-between gap-3 bg-gray-50 rounded px-3 py-2">
            <p className="text-sm text-gray-800">
              {user.plan === 'pro' ? 'Cropsify Pro' : 'Cropsify Free'}
              {user.pro_granted && <span className="text-xs text-gray-400"> · granted by an admin</span>}
            </p>
            <button
              onClick={() => onTogglePro(user)}
              disabled={loading}
              className="btn-secondary text-xs py-1 px-3"
            >
              {user.pro_granted ? 'Remove Pro' : 'Grant Pro'}
            </button>
          </div>
          <p className="text-xs text-gray-400 mt-1">
            Pro without payment — for pilots, or when Safepay is unavailable. A period already paid through Safepay is not affected.
          </p>
        </div>
      )}

      {/* Why the account is in its current state */}
      {user.status_reason && (
        <div className={`rounded px-3 py-2 border ${user.is_active ? 'bg-gray-50 border-gray-200' : 'bg-clay-soft border-clay/30'}`}>
          <p className="text-[0.94rem] font-medium text-muted">
            {user.is_active ? 'Last reactivated' : 'Deactivated'}
            {user.status_changed_at && ` · ${format(new Date(user.status_changed_at), 'dd MMM yyyy HH:mm')}`}
          </p>
          <p className="text-sm text-gray-800 mt-0.5">{user.status_reason}</p>
        </div>
      )}

      {/* Account recovery (M10 FE-1) */}
      <RecoveryAction key={`r-${user.id}`} user={user} />

      {/* Actions */}
      <StatusAction key={user.id} user={user} onToggleStatus={onToggleStatus} loading={loading} />
    </div>
  );
}

/** Send a reset link or code to the account's own email; the reason goes to the audit log. */
function RecoveryAction({ user }) {
  const [method, setMethod] = useState(null);
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const valid = reason.trim().length >= MIN_REASON;

  if (!user.is_active || !user.email) return null;
  if (!method) {
    return (
      <div className="pt-2 border-t border-gray-200 flex gap-2">
        <button className="btn-secondary flex-1 text-xs" onClick={() => setMethod('reset_link')}>Send reset link</button>
        <button className="btn-secondary flex-1 text-xs" onClick={() => setMethod('reset_code')}>Send reset code</button>
      </div>
    );
  }
  const send = async () => {
    setBusy(true);
    try {
      const res = await adminApi.sendRecovery(user.id, method, reason.trim());
      toast.success(res.message);
      setMethod(null);
      setReason('');
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  };
  return (
    <div className="pt-3 border-t border-gray-200 space-y-2">
      <label className="text-[0.94rem] font-medium text-muted" htmlFor="recovery-reason">
        Why (kept in the audit log)
      </label>
      <textarea id="recovery-reason" className="input min-h-16" maxLength={500} autoFocus
        placeholder="e.g. User called support and could not sign in"
        value={reason} onChange={(e) => setReason(e.target.value)} />
      <p className="text-xs text-gray-400">
        A {method === 'reset_code' ? '6-digit reset code' : 'password-reset link'} goes to {user.email} only.
      </p>
      <div className="flex gap-2">
        <button className="btn-secondary flex-1" onClick={() => { setMethod(null); setReason(''); }} disabled={busy}>Cancel</button>
        <button className="btn-primary flex-1" onClick={send} disabled={busy || !valid}>{busy ? 'Sending…' : 'Send'}</button>
      </div>
    </div>
  );
}

/** One reason for several accounts; each is still audited and emailed on its own. */
function BulkStatusModal({ bulk, userIds, onClose, onDone }) {
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [results, setResults] = useState(null);
  useEffect(() => { if (!bulk) { setReason(''); setResults(null); } }, [bulk]);
  if (!bulk) return null;
  const verb = bulk.isActive ? 'Activate' : 'Deactivate';
  const valid = reason.trim().length >= MIN_REASON;

  const submit = async () => {
    setBusy(true);
    try {
      const res = await adminApi.bulkSetUserStatus(userIds, bulk.isActive, reason.trim());
      setResults(res);
      if (!res.failed) { toast.success(`${res.changed} account(s) updated`); onDone(); }
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <Modal open onClose={results ? onDone : onClose} title={`${verb} ${userIds.length} account(s)`} size="md">
      {results ? (
        <div className="space-y-2">
          <p className="text-sm text-gray-700">{results.changed} updated, {results.failed} not changed:</p>
          <ul className="text-xs text-gray-600 space-y-1 max-h-60 overflow-y-auto">
            {results.results.filter((r) => !r.ok).map((r) => (
              <li key={r.id}><span className="font-mono">{r.id.slice(0, 8)}</span> — {r.error}</li>
            ))}
          </ul>
          <button className="btn-primary w-full" onClick={onDone}>Done</button>
        </div>
      ) : (
        <div className="space-y-2">
          <label className="text-[0.94rem] font-medium text-muted" htmlFor="bulk-reason">Reason (required)</label>
          <textarea id="bulk-reason" className="input min-h-20" maxLength={500} autoFocus
            value={reason} onChange={(e) => setReason(e.target.value)} />
          <p className="text-xs text-gray-400">
            Each user is emailed this reason, and each change is a separate audit-log entry.
            {!bulk.isActive && ' They will be signed out of every device.'}
          </p>
          <div className="flex gap-2">
            <button className="btn-secondary flex-1" onClick={onClose} disabled={busy}>Cancel</button>
            <button className={`btn flex-1 ${bulk.isActive ? 'btn-primary' : 'btn-danger'}`} onClick={submit}
              disabled={busy || !valid}>
              {busy ? 'Processing…' : `${verb} & email users`}
            </button>
          </div>
        </div>
      )}
    </Modal>
  );
}

const MIN_REASON = 5;

function StatusAction({ user, onToggleStatus, loading }) {
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState('');
  const verb = user.is_active ? 'Deactivate' : 'Activate';
  const valid = reason.trim().length >= MIN_REASON;

  const submit = async () => {
    if (!valid) return;
    if (await onToggleStatus(user, reason.trim())) {
      setOpen(false);
      setReason('');
    }
  };

  if (!open) {
    return (
      <div className="pt-2 border-t border-gray-200">
        <button
          onClick={() => setOpen(true)}
          className={`btn w-full ${user.is_active ? 'btn-danger' : 'btn-primary'}`}
        >
          {verb} Account
        </button>
      </div>
    );
  }

  return (
    <div className="pt-3 border-t border-gray-200 space-y-2">
      <label className="text-[0.94rem] font-medium text-muted" htmlFor="status-reason">
        Reason (required)
      </label>
      <textarea
        id="status-reason"
        className="input min-h-20"
        maxLength={500}
        autoFocus
        placeholder={user.is_active
          ? 'e.g. Repeated fake expense receipts reported by the landowner'
          : 'e.g. Issue resolved after review'}
        value={reason}
        onChange={(e) => setReason(e.target.value)}
      />
      <p className="text-xs text-gray-400">
        This reason is emailed to {user.email} and kept in the audit log.
        {user.is_active && ' They will be signed out of every device.'}
      </p>
      <div className="flex gap-2">
        <button className="btn-secondary flex-1" onClick={() => { setOpen(false); setReason(''); }} disabled={loading}>
          Cancel
        </button>
        <button
          onClick={submit}
          disabled={loading || !valid}
          className={`btn flex-1 ${user.is_active ? 'btn-danger' : 'btn-primary'}`}
        >
          {loading ? 'Processing…' : `${verb} & email user`}
        </button>
      </div>
    </div>
  );
}

function PrefChip({ label, on }) {
  return (
    <span className={`px-2.5 py-1 rounded-full text-xs font-medium border ${on ? 'bg-sage-soft text-sage border-sage/30' : 'bg-gray-50 text-gray-400 border-gray-200'}`}>
      {label}: {on ? 'On' : 'Off'}
    </span>
  );
}

// "Ahmed Raza" → "AR"; a single name gives one letter.
function initials(name) {
  const parts = (name ?? '').trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '?';
  return (parts[0][0] + (parts.length > 1 ? parts[parts.length - 1][0] : '')).toUpperCase();
}

function SearchIcon({ className }) {
  return <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={2}><path strokeLinecap="round" strokeLinejoin="round" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" /></svg>;
}
function EmptyIcon({ className }) {
  return <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.5}><path strokeLinecap="round" strokeLinejoin="round" d="M20 13V6a2 2 0 00-2-2H6a2 2 0 00-2 2v7m16 0v5a2 2 0 01-2 2H6a2 2 0 01-2-2v-5m16 0h-2.586a1 1 0 00-.707.293l-2.414 2.414a1 1 0 01-.707.293h-3.172a1 1 0 01-.707-.293l-2.414-2.414A1 1 0 006.586 13H4" /></svg>;
}