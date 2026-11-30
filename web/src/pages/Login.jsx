import { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import toast from 'react-hot-toast';
import LogoMark from '../components/ui/LogoMark';

export default function Login() {
  const { login } = useAuth();
  const navigate   = useNavigate();
  const [form, setForm]       = useState({ email: '', password: '' });
  const [loading, setLoading] = useState(false);

  const handleSubmit = async (e) => {
    e.preventDefault();
    setLoading(true);
    try {
      await login(form.email.trim(), form.password);
      navigate('/', { replace: true });
    } catch (err) {
      toast.error(err.message);
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className="min-h-screen grid grid-cols-[repeat(auto-fit,minmax(min(100%,420px),1fr))] bg-sand text-ink">
      {/* Brand panel */}
      <section className="flex flex-col justify-between gap-12 px-6 sm:px-14 py-10 sm:py-12 text-cream bg-forest bg-[radial-gradient(circle_at_85%_10%,rgba(169,140,75,0.16),#16281E_60%)]">
        <div className="flex items-center gap-3">
          <LogoMark size={46} />
          <p className="font-serif text-[1.625rem] leading-none">Cropsify</p>
        </div>
        <div className="max-w-[460px]">
          <p className="text-[0.625rem] font-semibold uppercase tracking-[0.26em] text-brass">Administrator portal</p>
          <p className="mt-[18px] font-serif text-[2.5rem] sm:text-[3.25rem] leading-[1.08]">
            This portal is restricted to admin accounts only.
          </p>
        </div>
        <p className="text-[0.6875rem] tracking-[0.12em] text-cream/[0.72]">Cropsify v1.0 · Module 1</p>
      </section>

      {/* Form */}
      <section className="flex items-center justify-center px-6 sm:px-8 py-12">
        <form onSubmit={handleSubmit} className="w-full max-w-[380px] flex flex-col">
          <p className="eyebrow">Sign in</p>
          <h1 className="mt-2.5 font-serif font-normal text-[2.75rem] leading-[1.05]">Welcome back</h1>
          <p className="mt-2.5 text-sm text-muted">Sign in to your admin account</p>

          <label htmlFor="admin-email" className="label mt-9">Email address</label>
          <input
            id="admin-email"
            type="email"
            required
            autoFocus
            placeholder="admin@cropsify.pk"
            className="input h-12 text-sm"
            value={form.email}
            onChange={(e) => setForm((f) => ({ ...f, email: e.target.value }))}
          />

          <label htmlFor="admin-password" className="label mt-5">Password</label>
          <input
            id="admin-password"
            type="password"
            required
            placeholder="••••••••"
            className="input h-12 text-sm"
            value={form.password}
            onChange={(e) => setForm((f) => ({ ...f, password: e.target.value }))}
          />

          <button
            type="submit"
            disabled={loading}
            className="btn-primary mt-8 h-12 !text-xs tracking-[0.18em]"
          >
            {loading ? (
              <span className="flex items-center justify-center gap-2">
                <svg className="animate-spin w-4 h-4" fill="none" viewBox="0 0 24 24">
                  <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4"/>
                  <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8v4a4 4 0 00-4 4H4z"/>
                </svg>
                Signing in…
              </span>
            ) : 'Sign in'}
          </button>

          <p className="mt-[22px] pt-[18px] border-t border-line text-[0.7813rem] leading-relaxed text-muted">
            This portal is restricted to admin accounts only.
          </p>
        </form>
      </section>
    </div>
  );
}
