import { useState } from 'react';
import { useSearchParams, Link } from 'react-router-dom';
import api from '../api/axios';

/**
 * Landing page for the password-reset link emailed by the backend.
 *
 * Deliberately styled to match the Cropsify *app* rather than the admin panel:
 * this is where a phone user arrives from their inbox, so the palette, the
 * Instrument Serif / Manrope pairing and the underline fields all mirror the
 * Flutter auth screens (lib/theme.dart, lib/widgets/common.dart).
 *
 * The link carries a single-use token as ?token=... — the API rejects it once
 * used or expired, so no client-side state is needed beyond the form.
 */

// Palette lifted 1:1 from AppColors.
const C = {
  paper: '#F2EFE8',
  card: '#FBF9F5',
  ink: '#16241C',
  forest: '#16281E',
  moss: '#3E5A46',
  body: '#5E6A61',
  muted: '#6E7A70',
  faint: '#9AA095',
  hair: '#CFC7B6',
  label: '#8A9086',
  line: '#E2DBCC',
  brass: '#A98C4B',
  clay: '#8A3F31',
  cream: '#F6F2E7',
};

const css = `
.cx-wrap{min-height:100vh;min-height:100dvh;background:${C.paper};display:flex;
  align-items:center;justify-content:center;padding:24px 0;
  font-family:'Manrope',ui-sans-serif,system-ui,sans-serif;-webkit-font-smoothing:antialiased}
/* 390px is the frame the app is designed against; it simply centres on desktop. */
.cx-card{width:100%;max-width:430px;padding:0 34px;box-sizing:border-box}
.cx-kicker{font-family:'Manrope',sans-serif;font-size:9.5px;font-weight:600;
  letter-spacing:1.9px;text-transform:uppercase;color:${C.brass};margin:0}
.cx-title{font-family:'Instrument Serif',Georgia,serif;font-weight:400;
  font-size:34px;line-height:1.12;color:${C.ink};margin:10px 0 0}
.cx-lede{font-size:13.5px;font-weight:400;line-height:1.6;color:${C.body};margin:12px 0 0}
.cx-strong{color:${C.ink};font-weight:600}

.cx-field{margin-top:26px}
.cx-label{display:block;font-size:9.5px;font-weight:600;letter-spacing:1.9px;
  text-transform:uppercase;color:${C.label};margin-bottom:8px}
.cx-input{width:100%;box-sizing:border-box;border:0;border-bottom:1px solid ${C.hair};
  background:transparent;padding:14px 0;font-family:'Manrope',sans-serif;font-size:15px;
  font-weight:400;color:${C.ink};outline:none;border-radius:0;
  transition:border-color .15s ease}
.cx-input::placeholder{color:${C.faint}}
.cx-input:focus{border-bottom-color:${C.brass}}
.cx-input.cx-bad,.cx-input.cx-bad:focus{border-bottom-color:${C.clay}}
.cx-err{font-size:11.5px;font-weight:500;color:${C.clay};margin:7px 0 0}

.cx-btn{width:100%;height:56px;border:0;border-radius:3px;background:${C.forest};
  color:${C.cream};font-family:'Manrope',sans-serif;font-size:10.5px;font-weight:600;
  letter-spacing:2.52px;text-transform:uppercase;cursor:pointer;margin-top:34px;
  display:inline-flex;align-items:center;justify-content:center;text-decoration:none}
.cx-btn:disabled{background:#8C9A8F;cursor:default}
.cx-link{display:block;text-align:center;margin-top:22px;font-size:12.5px;
  font-weight:600;color:${C.brass};text-decoration:none}
.cx-note{display:flex;gap:11px;align-items:flex-start;background:#EFEADF;
  padding:14px 16px;margin-top:22px}
.cx-note p{margin:0;font-size:11.5px;font-weight:400;line-height:1.5;color:${C.muted}}
.cx-tick{width:52px;height:52px;border-radius:50%;border:1px solid ${C.brass};
  display:flex;align-items:center;justify-content:center}

/* Phones: the design's own 390px frame, with a little less side padding. */
@media (max-width:420px){
  .cx-card{padding:0 26px}
  .cx-title{font-size:30px}
}
@media (max-height:640px){ .cx-wrap{align-items:flex-start} }
`;

/** The compact login lockup from lib/widgets/marks.dart, as SVG. */
const Mark = ({ size = 46 }) => (
  <svg width={size} height={size} viewBox="0 0 120 120" fill="none"
       strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <circle cx="60" cy="60" r="52" stroke={C.brass} strokeWidth="1.4" />
    <line x1="60" y1="88" x2="60" y2="46" stroke={C.ink} strokeWidth="2" />
    <path d="M60 64c0-10 6-17 17-18-1 11-7 17-17 18Z" stroke={C.ink} strokeWidth="1.8" />
    <path d="M60 76c0-9-5-15-15-16 1 10 6 15 15 16Z" stroke={C.brass} strokeWidth="1.8" />
  </svg>
);

export default function ResetPassword() {
  const [params] = useSearchParams();
  const token = params.get('token') || '';

  const [form, setForm] = useState({ password: '', confirm: '' });
  const [loading, setLoading] = useState(false);
  const [passErr, setPassErr] = useState(null);
  const [confirmErr, setConfirmErr] = useState(null);
  const [error, setError] = useState(null);
  const [done, setDone] = useState(false);

  // Mirrors Validators.password in the app, which mirrors the backend rule.
  const checkPassword = (v) => {
    if (!v) return 'Password is required.';
    if (v.length < 8) return 'Use at least 8 characters.';
    if (!/[A-Z]/.test(v)) return 'Include at least one capital letter.';
    if (!/[0-9]/.test(v)) return 'Include at least one number.';
    return null;
  };

  const handleSubmit = async (e) => {
    e.preventDefault();
    const p = checkPassword(form.password);
    const c = !form.confirm
      ? 'Please confirm your password.'
      : form.confirm !== form.password
        ? 'Passwords do not match.'
        : null;
    setPassErr(p);
    setConfirmErr(c);
    setError(null);
    if (p || c) return;

    setLoading(true);
    try {
      await api.post('/auth/reset-password', { token, newPassword: form.password });
      setDone(true);
    } catch (err) {
      const res = err?.response?.data;
      const field = res?.errors?.find((x) => x.field === 'newPassword');
      if (field) setPassErr(field.message);
      else setError(res?.message || 'Could not reset your password. Please try again.');
    } finally {
      setLoading(false);
    }
  };

  const shell = (children) => (
    <>
      <style>{css}</style>
      <div className="cx-wrap">
        <div className="cx-card">{children}</div>
      </div>
    </>
  );

  // A link with no token never came from one of our emails.
  if (!token) {
    return shell(
      <>
        <Mark />
        <p className="cx-kicker" style={{ marginTop: 30 }}>Recovery</p>
        <h1 className="cx-title">Link not valid</h1>
        <p className="cx-lede">
          This page needs the reset link from your email. Request a new one from the
          Cropsify app and open the link it sends you.
        </p>
        <Link to="/login" className="cx-btn">Back to sign in</Link>
      </>,
    );
  }

  if (done) {
    return shell(
      <>
        <div className="cx-tick">
          <svg width="24" height="24" viewBox="0 0 24 24" fill="none"
               stroke={C.ink} strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
            <path d="M20 6 9 17l-5-5" />
          </svg>
        </div>
        <h1 className="cx-title" style={{ marginTop: 26 }}>Password changed</h1>
        <p className="cx-lede">
          Your password has been updated and you have been signed out on every device.
          Open the Cropsify app and sign in with your new password.
        </p>
        <Link to="/login" className="cx-btn">Go to sign in</Link>
      </>,
    );
  }

  return shell(
    <>
      <Mark />
      <p className="cx-kicker" style={{ marginTop: 30 }}>Recovery</p>
      <h1 className="cx-title">Choose a new password</h1>
      <p className="cx-lede">
        This link works <span className="cx-strong">once</span>. Pick a password of at
        least 8 characters with a capital letter and a number.
      </p>

      <form onSubmit={handleSubmit} noValidate>
        <div className="cx-field">
          <label className="cx-label" htmlFor="cx-pass">New password</label>
          <input
            id="cx-pass"
            type="password"
            autoFocus
            autoComplete="new-password"
            placeholder="8+ chars, a capital and a number"
            className={`cx-input${passErr ? ' cx-bad' : ''}`}
            value={form.password}
            onChange={(e) => {
              setForm((f) => ({ ...f, password: e.target.value }));
              setPassErr(null);
              setError(null);
            }}
          />
          {passErr && <p className="cx-err">{passErr}</p>}
        </div>

        <div className="cx-field">
          <label className="cx-label" htmlFor="cx-confirm">Repeat password</label>
          <input
            id="cx-confirm"
            type="password"
            autoComplete="new-password"
            placeholder="Re-enter password"
            className={`cx-input${confirmErr ? ' cx-bad' : ''}`}
            value={form.confirm}
            onChange={(e) => {
              setForm((f) => ({ ...f, confirm: e.target.value }));
              setConfirmErr(null);
              setError(null);
            }}
          />
          {confirmErr && <p className="cx-err">{confirmErr}</p>}
        </div>

        {error && <p className="cx-err" style={{ marginTop: 16 }}>{error}</p>}

        <button type="submit" className="cx-btn" disabled={loading}>
          {loading ? 'Updating' : 'Change password'}
        </button>
      </form>

      <Link to="/login" className="cx-link">Back to sign in</Link>
    </>,
  );
}
