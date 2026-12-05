import { useState } from 'react';
import { useAuth } from '../context/AuthContext';
import { authApi } from '../api/authApi';
import toast from 'react-hot-toast';
import { format } from 'date-fns';
import PageHeader from '../components/ui/PageHeader';
import Tabs from '../components/ui/Tabs';

export default function Profile() {
  const { user, refreshUser } = useAuth();
  const [tab, setTab] = useState('info'); // 'info' | 'password'

  return (
    <div className="flex flex-col gap-10">
      <PageHeader title="My profile" description="Your administrator account and sign-in password." />

      <div className="grid grid-cols-1 xl:grid-cols-3 gap-8 items-start">
        {/* Who is signed in */}
        <section className="rounded-card p-7 text-white bg-gradient-to-br from-forest to-forest-deep shadow-[0_8px_20px_rgba(30,107,63,0.2)]">
          <div className="w-16 h-16 rounded-full bg-white/15 ring-[1.5px] ring-mint-glow text-white flex items-center justify-center font-serif text-2xl">
            {user?.full_name?.[0]?.toUpperCase() ?? 'A'}
          </div>
          <p className="mt-5 font-serif text-[1.5rem] leading-tight">{user?.full_name}</p>
          <p className="mt-1 text-sm text-mint-hero break-all">{user?.email}</p>
          <div className="flex flex-wrap gap-2 mt-5">
            <span className="chip capitalize border-transparent bg-white/15 text-white">{user?.role}</span>
            <span className={`chip border-transparent ${user?.is_verified ? 'bg-mint-glow text-forest-deep' : 'bg-ochre-soft text-ochre'}`}>
              {user?.is_verified ? 'Verified' : 'Unverified'}
            </span>
          </div>
          <dl className="mt-7 pt-5 border-t border-white/15 grid grid-cols-2 gap-4 text-sm">
            <div>
              <dt className="text-[0.78rem] font-medium text-mint-glow">Joined</dt>
              <dd className="mt-1.5">{user?.created_at ? format(new Date(user.created_at), 'dd MMM yyyy') : '—'}</dd>
            </div>
            <div>
              <dt className="text-[0.78rem] font-medium text-mint-glow">Status</dt>
              <dd className="mt-1.5">{user?.is_active === false ? 'Inactive' : 'Active'}</dd>
            </div>
          </dl>
        </section>

        <div className="xl:col-span-2 flex flex-col gap-6">
          <Tabs
            label="Profile sections"
            tabs={[{ key: 'info', label: 'Account info' }, { key: 'password', label: 'Change password' }]}
            value={tab}
            onChange={setTab}
          />
          {tab === 'info'     && <InfoTab user={user} onRefresh={refreshUser} />}
          {tab === 'password' && <PasswordTab />}
        </div>
      </div>
    </div>
  );
}

function InfoTab({ user, onRefresh }) {
  const [form, setForm]       = useState({ fullName: user?.full_name ?? '', phone: user?.phone ?? '' });
  const [loading, setLoading] = useState(false);

  const handleSave = async (e) => {
    e.preventDefault();
    setLoading(true);
    try {
      await authApi.updateProfile({
        fullName: form.fullName.trim() || undefined,
        phone:    form.phone.trim()    || undefined,
      });
      await onRefresh();
      toast.success('Profile updated');
    } catch (err) {
      toast.error(err.message);
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className="card p-6 space-y-6">
      {/* Read-only info */}
      <div className="grid sm:grid-cols-2 gap-4">
        {[
          { label: 'CNIC',   value: user?.cnic    || '—' },
          { label: 'Phone',  value: user?.phone   || '—' },
          { label: 'Joined', value: user?.created_at ? format(new Date(user.created_at), 'dd MMM yyyy') : '—' },
          { label: 'Status', value: user?.is_active ? 'Active' : 'Inactive' },
        ].map(({ label, value }) => (
          <div key={label}>
            <p className="label">{label}</p>
            <p className="text-sm text-gray-800 bg-gray-50 rounded px-3 py-2">{value}</p>
          </div>
        ))}
      </div>

      <hr className="border-gray-200" />

      {/* Editable fields */}
      <form onSubmit={handleSave} className="space-y-4">
        <h3 className="text-sm font-semibold text-gray-700">Edit Details</h3>
        <div className="grid sm:grid-cols-2 gap-4 items-start">
        <div>
          <label className="label">Full Name</label>
          <input
            className="input"
            value={form.fullName}
            onChange={(e) => setForm((f) => ({ ...f, fullName: e.target.value }))}
            minLength={2}
            maxLength={100}
          />
        </div>
        <div>
          <label className="label">Phone Number</label>
          <input
            className="input"
            placeholder="03001234567"
            value={form.phone}
            onChange={(e) => setForm((f) => ({ ...f, phone: e.target.value }))}
          />
          <p className="text-xs text-gray-400 mt-1">Format: 03XXXXXXXXX or +923XXXXXXXXX</p>
        </div>
        </div>
        <button type="submit" disabled={loading} className="btn-primary">
          {loading ? 'Saving…' : 'Save Changes'}
        </button>
      </form>
    </div>
  );
}

function PasswordTab() {
  const [form, setForm] = useState({ current: '', next: '', confirm: '' });
  const [loading, setLoading] = useState(false);

  const handleSave = async (e) => {
    e.preventDefault();
    if (form.next !== form.confirm) { toast.error('Passwords do not match'); return; }
    if (form.next.length < 8)       { toast.error('Password must be at least 8 characters'); return; }
    if (!/[A-Z]/.test(form.next))   { toast.error('Password must contain an uppercase letter'); return; }
    if (!/[0-9]/.test(form.next))   { toast.error('Password must contain a number'); return; }

    setLoading(true);
    try {
      await authApi.changePassword(form.current, form.next);
      toast.success('Password changed successfully');
      setForm({ current: '', next: '', confirm: '' });
    } catch (err) {
      toast.error(err.message);
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className="card p-6">
      <p className="text-sm text-gray-500 mb-5">
        New password must be at least 8 characters with one uppercase letter and one number.
      </p>
      <form onSubmit={handleSave} className="space-y-4">
        {[
          { key: 'current', label: 'Current Password' },
          { key: 'next',    label: 'New Password' },
          { key: 'confirm', label: 'Confirm New Password' },
        ].map(({ key, label }) => (
          <div key={key}>
            <label className="label">{label}</label>
            <input
              type="password"
              required
              className="input"
              value={form[key]}
              onChange={(e) => setForm((f) => ({ ...f, [key]: e.target.value }))}
            />
          </div>
        ))}
        <button type="submit" disabled={loading} className="btn-primary mt-2">
          {loading ? 'Changing…' : 'Change Password'}
        </button>
      </form>
    </div>
  );
}