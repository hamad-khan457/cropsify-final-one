import { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import toast from 'react-hot-toast';
import LogoMark from '../components/ui/LogoMark';

// What Cropsify does, as small pills under the headline. Each names a real feature.
const PILLS = [
  { icon: LeafIcon,  label: 'Satellite crop health' },
  { icon: SparkIcon, label: 'AI farm agent' },
  { icon: WalletIcon, label: 'Wages & payouts' },
  { icon: UsersIcon, label: 'Owners, managers, workers' },
];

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
    <div className="relative min-h-screen bg-sand text-ink lg:grid lg:grid-cols-2 lg:grid-rows-[minmax(0,1fr)] lg:gap-6 lg:p-6 lg:h-screen lg:min-h-[40rem]
                    [@media(max-height:820px)]:lg:gap-4 [@media(max-height:820px)]:lg:p-4">
      {/* ── Intro: the brand on a deep green stage ─────────────────────────── */}
      <section className="relative overflow-hidden flex flex-col gap-8 px-7 sm:px-12 xl:px-14 py-9 [@media(max-height:820px)]:lg:py-7 [@media(max-height:820px)]:gap-5
                          text-white bg-forest-deep lg:min-h-0 lg:rounded-[36px] shadow-hero">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0">
          <div className="absolute inset-0 bg-[radial-gradient(110%_90%_at_50%_30%,#2E8B57_0%,#1E6B3F_45%,#0F3B22_100%)]" />
          <FieldRows />
          <span className="absolute -left-24 -bottom-24 w-96 h-96 rounded-full bg-mint-glow/10 blur-3xl" />
          <span className="absolute -right-32 -top-32 w-[28rem] h-[28rem] rounded-full border border-white/[0.07]" />
        </div>

        {/* Brand row */}
        <div className="relative flex items-center justify-between gap-4">
          <div className="flex items-center gap-3">
            <LogoMark size={42} onDark />
            <span className="font-serif !font-extrabold text-[1.55rem] leading-none tracking-tight">Cropsify</span>
          </div>
          <span className="inline-flex items-center gap-2 px-3.5 py-1.5 rounded-full bg-white/10 border border-white/20 text-[0.8rem] font-semibold text-mint-glow whitespace-nowrap">
            <span className="relative flex w-2 h-2">
              <span className="absolute inset-0 rounded-full bg-mint-glow animate-ping motion-reduce:animate-none" />
              <span className="relative w-2 h-2 rounded-full bg-mint-glow" />
            </span>
            Admin portal
          </span>
        </div>

        {/* The emblem: the seedling in a glowing disc, orbit rings turning slowly
            around it, and sample cards from the app floating beside it. Static
            decoration — nothing here is live data. */}
        <div aria-hidden="true" className="relative hidden sm:flex flex-1 min-h-0 items-center justify-center
                                           text-[clamp(11px,2.1vh,21px)]">
          <div className="relative h-full max-h-[20em] aspect-square shrink-0">
            <span className="absolute inset-[15%] rounded-full bg-mint-glow/30 blur-2xl animate-glow motion-reduce:animate-none" />

            {/* outer orbit: three planets that stay upright as the ring turns */}
            <div className="absolute inset-0 rounded-full border-[1.5px] border-dashed border-white/25 animate-spin-slower motion-reduce:animate-none">
              <Planet className="left-1/2 -top-[1.4em] -translate-x-1/2" icon={SunIcon} />
              <Planet className="-left-[1em] bottom-[2.6em]" icon={DropIcon} />
              <Planet className="-right-[1em] bottom-[2.6em]" icon={LeafIcon} />
            </div>

            {/* inner orbit, turning the other way */}
            <div className="absolute inset-[13%] rounded-full border-2 border-mint-glow/35 animate-spin-rev motion-reduce:animate-none">
              <span className="absolute -top-[5px] left-1/2 -translate-x-1/2 w-2.5 h-2.5 rounded-full bg-mint-glow shadow-[0_0_14px_#9FE0B5]" />
              <span className="absolute -bottom-[4px] left-[30%] w-2 h-2 rounded-full bg-white/80" />
            </div>

            {/* core */}
            <div className="absolute inset-[25%] rounded-full bg-gradient-to-br from-white/25 to-white/[0.04] ring-1 ring-white/30
                            shadow-[inset_0_2px_0_rgba(255,255,255,0.25),0_30px_60px_-20px_rgba(0,0,0,0.5)] flex items-center justify-center">
              <div className="w-[72%] animate-float motion-reduce:animate-none">
                <LogoMark size={128} onDark className="w-full h-auto drop-shadow-[0_10px_20px_rgba(0,0,0,0.35)]" />
              </div>
            </div>
          </div>

          {/* floating sample cards */}
          <FloatCard className="left-0 top-0 animate-float motion-reduce:animate-none">
            <div className="flex items-center gap-2.5">
              <span className="inline-flex items-center justify-center w-9 h-9 rounded-xl bg-sage-soft text-forest"><LeafIcon className="w-5 h-5" /></span>
              <div>
                <p className="text-[0.72rem] font-medium text-muted leading-none">Crop health · NDVI</p>
                <p className="mt-1 font-figure text-[1.25rem] leading-none text-ink">0.78 <span className="text-[0.75rem] font-bold text-forest">▲ 6%</span></p>
              </div>
            </div>
            <div className="mt-3 flex items-end gap-1 h-8">
              {[40, 55, 48, 66, 72, 80, 92].map((h, i) => (
                <span key={i} className={`flex-1 rounded-t-[4px] ${i === 6 ? 'bg-forest' : 'bg-sage-soft'}`} style={{ height: `${h}%` }} />
              ))}
            </div>
          </FloatCard>

          <FloatCard className="right-0 top-[10%] [animation-delay:-2s] animate-float motion-reduce:animate-none">
            <div className="flex items-center gap-2.5">
              <span className="inline-flex items-center justify-center w-9 h-9 rounded-full bg-forest text-white"><CheckIcon className="w-5 h-5" /></span>
              <div>
                <p className="text-[0.85rem] font-semibold text-ink leading-tight">Task approved</p>
                <p className="text-[0.72rem] text-muted">Irrigation · Parcel 4</p>
              </div>
            </div>
          </FloatCard>

          <FloatCard className="left-[1%] bottom-[4%] [animation-delay:-4s] animate-float motion-reduce:animate-none hidden xl:block">
            <div className="flex items-center gap-2.5">
              <span className="inline-flex items-center justify-center w-9 h-9 rounded-xl bg-ochre-soft text-ochre"><WalletIcon className="w-5 h-5" /></span>
              <div>
                <p className="text-[0.72rem] font-medium text-muted leading-none">Payout sent</p>
                <p className="mt-1 font-figure text-[1.1rem] leading-none text-ink">PKR 45,000</p>
              </div>
            </div>
          </FloatCard>

          <FloatCard className="right-0 bottom-0 [animation-delay:-1s] animate-float motion-reduce:animate-none hidden xl:block">
            <div className="flex items-center gap-2.5">
              <span className="inline-flex items-center justify-center w-9 h-9 rounded-xl bg-gradient-to-br from-[#2E8B57] to-forest-deep text-white"><SparkIcon className="w-5 h-5" /></span>
              <div>
                <p className="text-[0.85rem] font-semibold text-ink leading-tight">AI farm agent</p>
                <p className="text-[0.72rem] text-muted">3 suggestions ready</p>
              </div>
            </div>
          </FloatCard>
        </div>

        {/* Headline */}
        <div className="relative">
          <h2 className="font-serif !font-extrabold text-[2.3rem] sm:text-[2.8rem] xl:text-[3.1rem] leading-[1.05] tracking-tight
                         [@media(max-height:820px)]:lg:text-[2.4rem]">
            Grow smarter,<br />
            <span className="font-accent text-gradient-mint pr-2">every season.</span>
          </h2>
          <p className="mt-4 max-w-[31rem] text-[1.05rem] leading-relaxed text-mint-hero [@media(max-height:780px)]:lg:mt-3">
            The control room behind every farm on Cropsify: accounts, money and the
            AI that works for farmers across Pakistan.
          </p>
          <ul className="mt-6 hidden sm:flex flex-wrap gap-2.5 [@media(max-height:960px)]:lg:hidden">
            {PILLS.map(({ icon: Icon, label }) => (
              <li key={label} className="inline-flex items-center gap-2 h-10 pl-1.5 pr-4 rounded-full bg-white/[0.08] border border-white/15 text-[0.88rem] font-medium">
                <span className="inline-flex items-center justify-center w-7 h-7 rounded-full bg-white/15"><Icon className="w-4 h-4 text-mint-glow" /></span>
                {label}
              </li>
            ))}
          </ul>
        </div>
      </section>

      {/* ── Sign-in ─────────────────────────────────────────────────────────── */}
      <section className="relative flex items-center justify-center px-5 sm:px-10 py-12 lg:py-2 lg:min-h-0 overflow-hidden">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 bg-dots [mask-image:radial-gradient(70%_60%_at_50%_50%,black,transparent)]" />
        <span aria-hidden="true" className="pointer-events-none absolute right-[8%] top-[6%] w-64 h-64 rounded-full bg-mint-glow/25 blur-3xl" />
        <span aria-hidden="true" className="pointer-events-none absolute left-[6%] bottom-[4%] w-56 h-56 rounded-full bg-[#E4F7C9]/60 blur-3xl" />

        <div className="relative w-full max-w-[39rem] animate-rise motion-reduce:animate-none">
          <form
            onSubmit={handleSubmit}
            className="flex flex-col bg-paper rounded-[34px] border-[1.5px] border-line shadow-[0_40px_80px_-40px_rgba(20,60,36,0.45)]
                       px-7 sm:px-14 py-11 sm:py-14 [@media(max-height:900px)]:sm:py-10 [@media(max-height:820px)]:sm:py-7"
          >
            <div className="flex items-center justify-between gap-4">
              <span className="inline-flex items-center justify-center w-16 h-16 [@media(max-height:820px)]:w-14 [@media(max-height:820px)]:h-14 rounded-[20px] text-white
                               bg-gradient-to-br from-[#2E8B57] to-forest-deep shadow-[0_4px_0_0_#0E3B21,0_14px_28px_-12px_rgba(30,107,63,0.7)]">
                <LockIcon className="w-8 h-8" />
              </span>
              <span className="inline-flex items-center gap-2 px-3.5 py-2 rounded-full bg-sage-soft border border-forest/20 text-[0.82rem] font-bold text-forest-deep">
                <ShieldIcon className="w-4 h-4" />
                Secure sign-in
              </span>
            </div>

            <h1 className="mt-8 [@media(max-height:820px)]:mt-4 font-serif !font-extrabold text-[2.3rem] sm:text-[2.8rem] [@media(max-height:820px)]:sm:text-[2.4rem] leading-[1.08] tracking-tight">
              Welcome <span className="font-accent !font-medium text-forest">back</span>
            </h1>
            <p className="mt-3 [@media(max-height:820px)]:mt-2 text-[1.08rem] text-muted">Sign in to your admin account to continue.</p>

            <div className="mt-10 [@media(max-height:900px)]:mt-8 [@media(max-height:820px)]:mt-6 flex flex-col gap-7 [@media(max-height:820px)]:gap-5">
              <AuthField
                id="admin-email"
                label="Email address"
                type="email"
                icon={MailIcon}
                required
                autoFocus
                autoComplete="username"
                placeholder="admin@cropsify.pk"
                value={form.email}
                onChange={(e) => setForm((f) => ({ ...f, email: e.target.value }))}
              />
              <AuthField
                id="admin-password"
                label="Password"
                type="password"
                icon={KeyIcon}
                required
                autoComplete="current-password"
                placeholder="Your password"
                value={form.password}
                onChange={(e) => setForm((f) => ({ ...f, password: e.target.value }))}
              />
            </div>

            <button
              type="submit"
              disabled={loading}
              className="btn-primary mt-9 [@media(max-height:900px)]:mt-8 [@media(max-height:820px)]:mt-6 h-[4.1rem] [@media(max-height:820px)]:h-[3.7rem] w-full !text-[1.1rem] !rounded-[20px]"
            >
              {loading ? (
                <>
                  <svg className="animate-spin w-5 h-5" fill="none" viewBox="0 0 24 24">
                    <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4"/>
                    <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8v4a4 4 0 00-4 4H4z"/>
                  </svg>
                  Signing in…
                </>
              ) : (
                <>
                  Sign in
                  <ArrowIcon className="w-5 h-5" />
                </>
              )}
            </button>

            <div className="mt-8 [@media(max-height:900px)]:mt-6 [@media(max-height:820px)]:mt-5 [@media(max-height:820px)]:p-3 flex items-center gap-3.5 p-4 rounded-[20px] bg-mint-field border-[1.5px] border-line-soft">
              <span className="shrink-0 inline-flex items-center justify-center w-11 h-11 rounded-[14px] bg-paper border border-line text-forest-deep">
                <ClipboardIcon className="w-5 h-5" />
              </span>
              <p className="text-[0.9rem] leading-relaxed text-muted">
                For <span className="font-semibold text-body">admin accounts</span> only; every action is recorded in
                the audit log. Farmers and their teams use the Cropsify app.
              </p>
            </div>
          </form>
          <p className="mt-6 [@media(max-height:860px)]:hidden text-center text-[0.85rem] text-muted">
            Cropsify · Final Year Project, COMSATS Islamabad
          </p>
        </div>
      </section>
    </div>
  );
}

/**
 * The app's AuthField: an outlined box with an icon in front, and a label that
 * rests inside the box and rises onto its top border once the field is focused
 * or filled (an outlined Material field).
 */
function AuthField({ id, label, icon: Icon, type = 'text', ...props }) {
  const [shown, setShown] = useState(false);
  const isPassword = type === 'password';

  return (
    <div className="relative">
      <input
        id={id}
        type={isPassword && shown ? 'text' : type}
        {...props}
        className={`peer w-full h-[4.1rem] [@media(max-height:820px)]:h-[3.7rem] pl-[3.6rem] ${isPassword ? 'pr-16' : 'pr-5'} rounded-[20px]
                    bg-[#F1F8F2] border-2 border-line-strong text-[1.1rem] font-medium text-ink
                    placeholder:text-transparent focus:placeholder:text-muted/60 placeholder:font-normal
                    hover:border-[#A9C2AE] focus:outline-none focus:border-forest focus:bg-paper focus:ring-4 focus:ring-forest/15
                    [&:not(:placeholder-shown)]:border-forest
                    autofill:shadow-[inset_0_0_0_1000px_#F1F8F2] transition`}
      />
      <span className="absolute left-3 top-1/2 -translate-y-1/2 inline-flex items-center justify-center w-10 h-10 rounded-[13px] bg-sage-soft text-forest-deep pointer-events-none">
        <Icon className="w-[22px] h-[22px]" />
      </span>
      {/* Floated (default): on the border. Resting (empty, unfocused): inside the box. */}
      <label
        htmlFor={id}
        className="absolute left-4 top-0 -translate-y-1/2 px-2 rounded-md text-[0.85rem] font-bold text-forest-deep bg-paper
                   pointer-events-none transition-all duration-150
                   peer-placeholder-shown:top-1/2 peer-placeholder-shown:left-[3.5rem] peer-placeholder-shown:text-[1.05rem]
                   peer-placeholder-shown:font-normal peer-placeholder-shown:text-muted peer-placeholder-shown:bg-transparent
                   peer-focus:top-0 peer-focus:left-4 peer-focus:text-[0.85rem] peer-focus:font-bold
                   peer-focus:text-forest-deep peer-focus:bg-paper"
      >
        {label}
      </label>
      {isPassword && (
        <button
          type="button"
          onClick={() => setShown((s) => !s)}
          aria-label={shown ? 'Hide password' : 'Show password'}
          className="absolute right-3 top-1/2 -translate-y-1/2 w-11 h-11 inline-flex items-center justify-center rounded-[13px]
                     text-forest-deep hover:bg-sage-soft transition-colors"
        >
          {shown ? <EyeOffIcon className="w-[22px] h-[22px]" /> : <EyeIcon className="w-[22px] h-[22px]" />}
        </button>
      )}
    </div>
  );
}

/** A glass disc riding the emblem's outer orbit; counter-rotates so its icon stays upright. */
function Planet({ className, icon: Icon }) {
  return (
    <span className={`absolute w-[2.8em] h-[2.8em] ${className}`}>
      <span className="flex w-full h-full items-center justify-center rounded-full bg-white/15 ring-1 ring-white/30 backdrop-blur-sm
                       shadow-[0_8px_20px_-8px_rgba(0,0,0,0.45)] animate-spin-rev-slower motion-reduce:animate-none">
        <Icon className="w-[1.3em] h-[1.3em] text-mint-glow" />
      </span>
    </span>
  );
}

/** A small white card from the app, floating beside the emblem. Decoration only. */
function FloatCard({ className = '', children }) {
  return (
    <div className={`absolute w-[12rem] p-3 rounded-[18px] bg-paper/95 text-ink border border-white shadow-float ${className}`}>
      {children}
    </div>
  );
}

/** Crop rows curving away across the bottom of the intro panel. Decoration only. */
function FieldRows() {
  return (
    <svg className="absolute inset-x-0 bottom-0 w-full h-[45%] opacity-[0.12]"
         viewBox="0 0 800 360" preserveAspectRatio="none" fill="none" stroke="#9FE0B5" strokeWidth="1.4">
      {Array.from({ length: 11 }, (_, i) => (
        <path key={i} d={`M${-120 + i * 40} 360 C ${180 + i * 30} ${230 - i * 6}, ${420 + i * 22} ${150 - i * 4}, 900 ${70 + i * 14}`} />
      ))}
    </svg>
  );
}

// ── Icons ─────────────────────────────────────────────────────────────────────
const stroke = { fill: 'none', viewBox: '0 0 24 24', stroke: 'currentColor', strokeWidth: 1.8, strokeLinecap: 'round', strokeLinejoin: 'round' };

function LockIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M16.5 10.5V7a4.5 4.5 0 10-9 0v3.5M6.75 21h10.5A2.25 2.25 0 0019.5 18.75v-6A2.25 2.25 0 0017.25 10.5H6.75A2.25 2.25 0 004.5 12.75v6A2.25 2.25 0 006.75 21z" /></svg>;
}
function MailIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M3 7.5A2.25 2.25 0 015.25 5.25h13.5A2.25 2.25 0 0121 7.5v9a2.25 2.25 0 01-2.25 2.25H5.25A2.25 2.25 0 013 16.5v-9zm0 0l9 6 9-6" /></svg>;
}
function KeyIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M15.75 5.25a3 3 0 013 3m3 0a6 6 0 01-7.03 5.91c-.47-.08-.97.02-1.3.36L11.25 16.5H9v2.25H6.75V21H3v-3.75l6.48-6.48c.34-.33.44-.83.36-1.3A6 6 0 1121.75 8.25z" /></svg>;
}
function EyeIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M2.04 12.32a1 1 0 010-.64C3.42 7.51 7.36 4.5 12 4.5c4.64 0 8.57 3 9.96 7.18a1 1 0 010 .64C20.58 16.49 16.64 19.5 12 19.5c-4.64 0-8.57-3-9.96-7.18z" /><path d="M15 12a3 3 0 11-6 0 3 3 0 016 0z" /></svg>;
}
function EyeOffIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M3.98 8.22A10.48 10.48 0 002.04 12c1.38 4.18 5.32 7.5 9.96 7.5 1.85 0 3.58-.48 5.08-1.32M6.23 6.23A10.45 10.45 0 0112 4.5c4.64 0 8.57 3 9.96 7.5a10.5 10.5 0 01-4.19 5.27M6.23 6.23L3 3m3.23 3.23l3.65 3.65m7.89 7.89L21 21m-3.23-3.23l-3.65-3.65m0 0a3 3 0 10-4.24-4.24m4.24 4.24L9.88 9.88" /></svg>;
}
function ArrowIcon({ className }) {
  return <svg className={className} {...stroke} strokeWidth={2}><path d="M5 12h14m-6-6l6 6-6 6" /></svg>;
}
function ShieldIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M12 3l7.5 3v5.25c0 4.6-3.2 8.6-7.5 9.75-4.3-1.15-7.5-5.15-7.5-9.75V6L12 3z" /><path d="M9 12l2 2 4-4" /></svg>;
}
function ClipboardIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2m-6 9l2 2 4-4" /></svg>;
}
function UsersIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M17 20h5v-2a3 3 0 00-5.36-1.86M17 20H7m10 0v-2c0-.77-.23-1.48-.63-2.07M7 20H2v-2a3 3 0 015.36-1.86M7 20v-2c0-.77.23-1.48.63-2.07m0 0A5 5 0 0112 11a5 5 0 014.37 2.57M15 7a3 3 0 11-6 0 3 3 0 016 0z" /></svg>;
}
function WalletIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M3 7.5A2.5 2.5 0 015.5 5h12A1.5 1.5 0 0119 6.5V8M3 7.5v10A2.5 2.5 0 005.5 20h13a1.5 1.5 0 001.5-1.5V15M3 7.5A2.5 2.5 0 005.5 10H20v5m0 0h-3.5a2.5 2.5 0 010-5H20" /></svg>;
}
function SparkIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M9.8 15.9L9 18.75l-.8-2.85a4.5 4.5 0 00-3.1-3.1L2.25 12l2.85-.8a4.5 4.5 0 003.1-3.1L9 5.25l.8 2.85a4.5 4.5 0 003.1 3.1l2.85.8-2.85.8a4.5 4.5 0 00-3.1 3.1zM18.26 8.72L18 9.75l-.26-1.03a3.38 3.38 0 00-2.46-2.46L14.25 6l1.03-.26a3.38 3.38 0 002.46-2.46L18 2.25l.26 1.03a3.38 3.38 0 002.46 2.46l1.03.26-1.03.26a3.38 3.38 0 00-2.46 2.46z" /></svg>;
}
function LeafIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M5 19c0-8 5-13 15-14-1 10-6 15-14 15M5 19l7-7" /></svg>;
}
function SunIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M12 3v1.5M12 19.5V21M4.22 4.22l1.06 1.06M18.72 18.72l1.06 1.06M3 12h1.5M19.5 12H21M4.22 19.78l1.06-1.06M18.72 5.28l1.06-1.06M16 12a4 4 0 11-8 0 4 4 0 018 0z" /></svg>;
}
function DropIcon({ className }) {
  return <svg className={className} {...stroke}><path d="M12 3.5s6 6.4 6 10.5a6 6 0 01-12 0c0-4.1 6-10.5 6-10.5z" /></svg>;
}
function CheckIcon({ className }) {
  return <svg className={className} {...stroke} strokeWidth={2.4}><path d="M5 12.5l4.5 4.5L19 7.5" /></svg>;
}
