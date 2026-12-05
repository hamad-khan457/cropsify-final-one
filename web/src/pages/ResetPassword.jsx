import { useState } from 'react';
import { useSearchParams, Link } from 'react-router-dom';
import api from '../api/axios';

/**
 * Landing page for the password-reset link emailed by the backend.
 *
 * Deliberately styled to match the Cropsify *app*: this is where a phone user
 * arrives from their inbox, so the palette, Lexend and the green-outlined
 * fields mirror the Flutter auth screens (lib/manager_theme.dart,
 * lib/widgets/auth_ui.dart). Self-contained CSS, so it reads the same even if
 * the panel's styles change.
 *
 * The link carries a single-use token as ?token=... — the API rejects it once
 * used or expired, so no client-side state is needed beyond the form.
 */

// Palette lifted 1:1 from MColors.
const C = {
  page: '#EEF3EC',
  card: '#FFFFFF',
  ink: '#14241A',
  body: '#33443A',
  muted: '#5B6B60',
  line: '#D5E2D6',
  forest: '#1E6B3F',
  forestDeep: '#14502E',
  leaf: '#2E8B57',
  leafWash: '#E1EEE3',
  field: '#EAF4EC', // authFieldFill
  clay: '#9E3A28',
  clayWash: '#F8E6E1',
  disabled: '#8A918B',
};

const css = `
.cx-wrap{min-height:100vh;min-height:100dvh;background:${C.page};display:flex;
  align-items:center;justify-content:center;padding:24px 16px;box-sizing:border-box;
  font-family:'Lexend',ui-sans-serif,system-ui,sans-serif;-webkit-font-smoothing:antialiased}
/* 390px is the frame the app is designed against; it simply centres on desktop. */
.cx-card{width:100%;max-width:430px;padding:34px 30px;box-sizing:border-box;background:${C.card};
  border-radius:24px;box-shadow:0 1px 2px rgba(20,36,26,.04),0 8px 24px rgba(20,36,26,.06)}
.cx-kicker{font-size:13px;font-weight:600;color:${C.leaf};margin:0}
.cx-title{font-weight:600;font-size:26px;line-height:1.25;letter-spacing:-.01em;color:${C.ink};margin:6px 0 0}
.cx-lede{font-size:14px;font-weight:400;line-height:1.6;color:${C.muted};margin:10px 0 0}
.cx-strong{color:${C.ink};font-weight:600}

.cx-field{margin-top:22px}
.cx-label{display:block;font-size:13px;font-weight:500;color:${C.muted};margin-bottom:7px}
.cx-input{width:100%;box-sizing:border-box;border:1.5px solid ${C.forest};border-radius:16px;
  background:${C.field};padding:14px 16px;font-family:inherit;font-size:15px;
  font-weight:500;color:${C.ink};outline:none;transition:box-shadow .15s ease}
.cx-input::placeholder{color:${C.muted};opacity:.7;font-weight:400}
.cx-input:focus{box-shadow:0 0 0 1px ${C.forest}}
.cx-input.cx-bad{border-color:rgba(158,58,40,.5);background:${C.clayWash}}
.cx-input.cx-bad:focus{border-color:${C.clay};box-shadow:0 0 0 1px ${C.clay}}
.cx-err{font-size:12px;font-weight:500;color:${C.clay};margin:7px 0 0}

.cx-btn{width:100%;height:52px;border:0;border-radius:16px;background:${C.forest};
  color:#fff;font-family:inherit;font-size:15px;font-weight:600;cursor:pointer;margin-top:30px;
  box-shadow:0 8px 20px -8px rgba(30,107,63,.55);
  display:inline-flex;align-items:center;justify-content:center;text-decoration:none;
  transition:background .15s ease}
.cx-btn:hover{background:${C.forestDeep}}
.cx-btn:disabled{background:${C.disabled};box-shadow:none;cursor:default}
.cx-link{display:block;text-align:center;margin-top:20px;font-size:14px;
  font-weight:600;color:${C.forest};text-decoration:none}
.cx-tick{width:56px;height:56px;border-radius:50%;background:${C.leafWash};
  display:flex;align-items:center;justify-content:center}

/* Phones: the design's own 390px frame, with a little less padding. */
@media (max-width:420px){
  .cx-card{padding:28px 22px}
  .cx-title{font-size:23px}
}
@media (max-height:640px){ .cx-wrap{align-items:flex-start} }
`;

/** The compact lockup from lib/widgets/marks.dart (CropsifyMark.compact), as SVG. */
const Mark = ({ size = 46 }) => (
  <svg width={size} height={size} viewBox="0 0 120 120" fill="none"
       strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <circle cx="60" cy="60" r="52" stroke={C.leaf} strokeWidth="2.4" />
    <line x1="60" y1="88" x2="60" y2="46" stroke={C.forest} strokeWidth="2.6" />
    <path d="M60 64c0-10 6-17 17-18-1 11-7 17-17 18Z" stroke={C.forest} strokeWidth="2.4" />
    <path d="M60 76c0-9-5-15-15-16 1 10 6 15 15 16Z" stroke={C.leaf} strokeWidth="2.4" />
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
        <p className="cx-kicker" style={{ marginTop: 22 }}>Recovery</p>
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
               stroke={C.forest} strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round">
            <path d="M20 6 9 17l-5-5" />
          </svg>
        </div>
        <h1 className="cx-title" style={{ marginTop: 20 }}>Password changed</h1>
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
      <p className="cx-kicker" style={{ marginTop: 22 }}>Recovery</p>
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
