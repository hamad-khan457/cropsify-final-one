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
      {/* Brand panel: the app's green auth header (AuthHero), stood upright. */}
      <section className="relative overflow-hidden flex flex-col justify-between gap-12 px-6 sm:px-14 py-10 sm:py-12 text-white bg-gradient-to-br from-forest to-forest-deep">
        <span aria-hidden="true" className="pointer-events-none absolute -right-24 -top-24 w-80 h-80 rounded-full border border-white/10" />
        <span aria-hidden="true" className="pointer-events-none absolute -right-10 -top-10 w-52 h-52 rounded-full border border-white/10" />
        <div className="relative flex items-center gap-3">
          <LogoMark size={44} onDark />
          <p className="text-[1.35rem] font-bold leading-none">Cropsify</p>
        </div>
        <div className="relative max-w-[460px]">
          <p className="text-[0.85rem] font-semibold text-mint-glow">Administrator portal</p>
          <p className="mt-3 font-serif text-[2rem] sm:text-[2.4rem] leading-[1.15]">
            Run the platform behind every farm on Cropsify.
          </p>
          <p className="mt-4 text-[0.95rem] leading-relaxed text-mint-hero">
            Users, payouts, the AI farm agent and the crop knowledge base, in one place.
          </p>
        </div>
        <p className="relative text-[0.8rem] text-mint-hero">Cropsify v1.0 · Module 1</p>
      </section>

      {/* Form */}
      <section className="flex items-center justify-center px-6 sm:px-8 py-12">
        <form onSubmit={handleSubmit} className="w-full max-w-[400px] flex flex-col bg-paper rounded-card shadow-card px-7 sm:px-9 py-9">
          <span className="inline-flex items-center justify-center w-12 h-12 rounded-[14px] bg-sage-soft text-forest">
            <LockIcon className="w-6 h-6" />
          </span>
          <h1 className="mt-5 font-serif text-[1.75rem] leading-tight">Welcome back</h1>
          <p className="mt-1.5 text-sm text-muted">Sign in to your admin account</p>

          <label htmlFor="admin-email" className="label mt-8">Email address</label>
          <AuthInput
            id="admin-email"
            type="email"
            icon={MailIcon}
            required
            autoFocus
            placeholder="admin@cropsify.pk"
            value={form.email}
            onChange={(e) => setForm((f) => ({ ...f, email: e.target.value }))}
          />

          <label htmlFor="admin-password" className="label mt-5">Password</label>
          <AuthInput
            id="admin-password"
            type="password"
            icon={KeyIcon}
            required
            placeholder="••••••••"
            value={form.password}
            onChange={(e) => setForm((f) => ({ ...f, password: e.target.value }))}
          />

          <button
            type="submit"
            disabled={loading}
            className="btn-primary mt-8 h-12 !text-[0.9rem]"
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

          <p className="mt-6 pt-5 border-t border-line-soft text-[0.8rem] leading-relaxed text-muted">
            This portal is restricted to admin accounts only.
          </p>
        </form>
      </section>
    </div>
  );
}

// The app's AuthField: a light-green box with a forest outline and an icon in front.
function AuthInput({ icon: Icon, ...props }) {
  return (
    <div className="relative">
      <Icon className="absolute left-3.5 top-1/2 -translate-y-1/2 w-5 h-5 text-forest pointer-events-none" />
      <input
        {...props}
        className="w-full h-12 pl-11 pr-3.5 rounded-btn bg-[#EAF4EC] border-[1.5px] border-forest text-[0.9rem] font-medium text-ink
                   placeholder:text-muted/70 placeholder:font-normal focus:outline-none focus:ring-1 focus:ring-forest transition"
      />
    </div>
  );
}

function LockIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M16.5 10.5V7a4.5 4.5 0 10-9 0v3.5M6.75 21h10.5A2.25 2.25 0 0019.5 18.75v-6A2.25 2.25 0 0017.25 10.5H6.75A2.25 2.25 0 004.5 12.75v6A2.25 2.25 0 006.75 21z" />
    </svg>
  );
}
function MailIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M3 7.5A2.25 2.25 0 015.25 5.25h13.5A2.25 2.25 0 0121 7.5v9a2.25 2.25 0 01-2.25 2.25H5.25A2.25 2.25 0 013 16.5v-9zm0 0l9 6 9-6" />
    </svg>
  );
}
function KeyIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M15.75 5.25a3 3 0 013 3m3 0a6 6 0 01-7.03 5.91c-.47-.08-.97.02-1.3.36L11.25 16.5H9v2.25H6.75V21H3v-3.75l6.48-6.48c.34-.33.44-.83.36-1.3A6 6 0 1121.75 8.25z" />
    </svg>
  );
}
