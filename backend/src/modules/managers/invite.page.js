/**
 * The page an invited manager lands on from the invitation email.
 *
 * Served by this API (GET /invite/:token) because there is nowhere else for it
 * to live: the admin web app is for admins, and the mobile app is not installed
 * yet on the phone that opens the email. Plain HTML and CSS, no scripts.
 *
 * Styled to match web/src/pages/ResetPassword.jsx — the other page a phone user
 * reaches from a Cropsify email — which itself mirrors the Flutter app: the
 * AppColors palette, Instrument Serif over Manrope, the leaf mark.
 *
 * It explains the one thing that actually links the account: registering in the
 * app as a Manager with the invited address (manager.service
 * claimInvitationsForNewManager). There is no "accept" button on purpose — this
 * page has no login, so it cannot know who is accepting.
 *
 * APP_DOWNLOAD_URL (optional): where "Download the app" goes. Until the app is
 * published it is unset, and the button says the app is coming soon instead of
 * linking nowhere.
 */
const { escapeHtml: e } = require('../../utils/email.utils');

// AppColors, as in ResetPassword.jsx.
const C = {
  paper: '#F2EFE8', card: '#FBF9F5', ink: '#16241C', forest: '#16281E', moss: '#3E5A46',
  body: '#5E6A61', muted: '#6E7A70', faint: '#9AA095', hair: '#CFC7B6', label: '#8A9086',
  line: '#E2DBCC', brass: '#A98C4B', brassWash: '#EFE7D4', clay: '#8A3F31', cream: '#F6F2E7',
};

const fmtDate = (d) => new Date(d).toLocaleDateString('en-GB', {
  day: 'numeric', month: 'long', year: 'numeric', timeZone: 'Asia/Karachi',
});

/** The compact lockup from lib/widgets/marks.dart, as in ResetPassword.jsx. */
const mark = `
<svg width="46" height="46" viewBox="0 0 120 120" fill="none" stroke-linecap="round"
     stroke-linejoin="round" aria-hidden="true">
  <circle cx="60" cy="60" r="52" stroke="${C.brass}" stroke-width="1.4"/>
  <line x1="60" y1="88" x2="60" y2="46" stroke="${C.ink}" stroke-width="2"/>
  <path d="M60 64c0-10 6-17 17-18-1 11-7 17-17 18Z" stroke="${C.ink}" stroke-width="1.8"/>
  <path d="M60 76c0-9-5-15-15-16 1 10 6 15 15 16Z" stroke="${C.brass}" stroke-width="1.8"/>
</svg>`;

const playIcon = `
<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor"
     stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
  <path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M5 21h14"/>
</svg>`;

const css = `
*{box-sizing:border-box}
body{margin:0;background:${C.paper};font-family:'Manrope',ui-sans-serif,system-ui,sans-serif;
  -webkit-font-smoothing:antialiased;color:${C.ink}}
.cx-wrap{min-height:100vh;min-height:100dvh;display:flex;align-items:center;
  justify-content:center;padding:40px 0}
.cx-card{width:100%;max-width:430px;padding:0 34px}
.cx-kicker{font-size:9.5px;font-weight:600;letter-spacing:1.9px;text-transform:uppercase;
  color:${C.brass};margin:30px 0 0}
.cx-title{font-family:'Instrument Serif',Georgia,serif;font-weight:400;font-size:34px;
  line-height:1.12;margin:10px 0 0}
.cx-title em{font-style:italic;color:${C.moss}}
.cx-lede{font-size:13.5px;line-height:1.6;color:${C.body};margin:12px 0 0}
.cx-strong{color:${C.ink};font-weight:600}

.cx-btn{width:100%;height:56px;border:0;border-radius:3px;background:${C.forest};color:${C.cream};
  font-family:'Manrope',sans-serif;font-size:10.5px;font-weight:600;letter-spacing:2.52px;
  text-transform:uppercase;margin-top:30px;display:flex;align-items:center;justify-content:center;
  gap:10px;text-decoration:none}
.cx-btn.cx-soon{background:#8C9A8F;cursor:default}
.cx-btn-note{font-size:11px;color:${C.faint};text-align:center;margin:9px 0 0}

.cx-section{font-size:9.5px;font-weight:600;letter-spacing:1.9px;text-transform:uppercase;
  color:${C.label};margin:38px 0 4px;padding-bottom:10px;border-bottom:1px solid ${C.ink}}
.cx-steps{list-style:none;margin:0;padding:0}
.cx-step{display:flex;gap:16px;align-items:flex-start;padding:16px 0;border-bottom:1px solid ${C.line}}
.cx-num{flex:0 0 30px;height:30px;border-radius:50%;border:1px solid ${C.brass};color:${C.brass};
  font-family:'Instrument Serif',Georgia,serif;font-size:17px;display:flex;align-items:center;
  justify-content:center}
.cx-step h3{margin:3px 0 0;font-size:14px;font-weight:600}
.cx-step p{margin:4px 0 0;font-size:12.5px;line-height:1.55;color:${C.muted}}
.cx-addr{display:inline-block;margin-top:8px;padding:7px 10px;background:${C.brassWash};
  border-radius:3px;font-size:12.5px;font-weight:600;color:${C.ink};word-break:break-all}

.cx-details{margin-top:30px;background:${C.card};border:1px solid ${C.line};border-radius:3px;
  padding:4px 16px}
.cx-row{display:flex;justify-content:space-between;gap:16px;padding:12px 0;font-size:12.5px}
.cx-row+.cx-row{border-top:1px solid ${C.line}}
.cx-row span:first-child{color:${C.label};font-size:9.5px;font-weight:600;letter-spacing:1.6px;
  text-transform:uppercase;padding-top:2px}
.cx-row span:last-child{font-weight:600;text-align:right;word-break:break-word}

.cx-note{display:flex;gap:11px;align-items:flex-start;background:#EFEADF;padding:14px 16px;
  margin-top:22px}
.cx-note p{margin:0;font-size:11.5px;line-height:1.5;color:${C.muted}}
.cx-icon{width:52px;height:52px;border-radius:50%;border:1px solid ${C.brass};display:flex;
  align-items:center;justify-content:center;color:${C.ink}}
.cx-icon.cx-bad{border-color:${C.clay};color:${C.clay}}
.cx-foot{margin-top:40px;font-size:11px;color:${C.faint};text-align:center}

.cx-brand{display:flex;align-items:center;gap:12px;padding-bottom:18px;border-bottom:1px solid ${C.line}}
.cx-brand b{font-family:'Instrument Serif',Georgia,serif;font-weight:400;font-size:26px;letter-spacing:.2px}
.cx-brand span{margin-left:auto;font-size:9px;font-weight:600;letter-spacing:1.8px;text-transform:uppercase;
  color:${C.label}}

.cx-map{margin-top:12px;background:${C.card};border:1px solid ${C.line};border-radius:3px;padding:10px}
.cx-map svg{display:block;width:100%;height:auto}
.cx-map-foot{display:flex;justify-content:space-between;gap:12px;align-items:center;padding:10px 4px 2px;
  font-size:11.5px;color:${C.muted}}
.cx-map-foot a{color:${C.moss};font-weight:600;text-decoration:none}
.cx-nomap{padding:26px 10px;text-align:center;font-size:12px;color:${C.faint}}
.cx-budget{font-family:'Instrument Serif',Georgia,serif;font-size:22px;font-weight:400}

@media (max-width:420px){.cx-card{padding:0 26px}.cx-title{font-size:30px}}
@media (max-height:640px){.cx-wrap{align-items:flex-start}}
`;

function downloadButton(p) {
  const url = process.env.APP_DOWNLOAD_URL;
  if (url) {
    return `<a class="cx-btn" href="${e(url)}">${playIcon}Download the Cropsify app</a>`;
  }
  // No published app yet: say so, rather than a button that goes nowhere.
  return `<div class="cx-btn cx-soon" aria-disabled="true">${playIcon}Coming soon on Google Play</div>
    <p class="cx-btn-note">The app is not in the store yet — ask ${e(p.landownerName)} for the install file.</p>`;
}

const fmtPkr = (n) => `PKR ${Number(n).toLocaleString('en-PK', { maximumFractionDigits: 0 })}`;

/**
 * The parcel's boundary as an inline SVG — its real shape, drawn from the
 * PostGIS polygon, with no map tiles and no script. Longitude is scaled by
 * cos(latitude) so a square field still looks square at Pakistan's latitudes.
 */
function boundarySvg(boundary) {
  const ring = boundary?.type === 'Polygon' ? boundary.coordinates?.[0] : null;
  if (!Array.isArray(ring) || ring.length < 4) return null;

  const lngs = ring.map((p) => p[0]);
  const lats = ring.map((p) => p[1]);
  const minLng = Math.min(...lngs); const maxLng = Math.max(...lngs);
  const minLat = Math.min(...lats); const maxLat = Math.max(...lats);
  const kx = Math.cos(((minLat + maxLat) / 2) * Math.PI / 180);
  const w = (maxLng - minLng) * kx || 1e-9;
  const h = (maxLat - minLat) || 1e-9;

  const W = 360; const H = 210; const pad = 24;
  const scale = Math.min((W - 2 * pad) / w, (H - 2 * pad) / h);
  const ox = (W - w * scale) / 2; const oy = (H - h * scale) / 2;
  const pts = ring.map(([lng, lat]) => [
    (ox + (lng - minLng) * kx * scale).toFixed(1),
    (oy + (maxLat - lat) * scale).toFixed(1),
  ]);
  const path = `M${pts.map((p) => p.join(' ')).join(' L')} Z`;
  const dots = pts.slice(0, -1)
    .map(([x, y]) => `<circle cx="${x}" cy="${y}" r="3" fill="${C.card}" stroke="${C.moss}" stroke-width="1.4"/>`)
    .join('');

  return `
<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Parcel boundary">
  <defs><pattern id="g" width="24" height="24" patternUnits="userSpaceOnUse">
    <path d="M24 0H0V24" fill="none" stroke="${C.line}" stroke-width="1"/></pattern></defs>
  <rect width="${W}" height="${H}" fill="url(#g)"/>
  <path d="${path}" fill="${C.brassWash}" fill-opacity=".85" stroke="${C.moss}" stroke-width="2"
        stroke-linejoin="round"/>
  ${dots}
  <g transform="translate(${W - 22} 24)" fill="${C.label}">
    <path d="M0 -12 L5 4 L0 0 L-5 4 Z"/>
    <text y="18" text-anchor="middle" font-size="10" font-family="Manrope,sans-serif" font-weight="700">N</text>
  </g>
</svg>`;
}

function parcelSection(p) {
  const parcel = p.parcel || {};
  const svg = boundarySvg(parcel.boundary);
  const area = parcel.areaAcres != null
    ? `${parcel.areaAcres.toLocaleString('en-PK', { maximumFractionDigits: 2 })} acres`
    : null;
  const maps = parcel.centroid
    ? `https://www.google.com/maps?q=${parcel.centroid.lat.toFixed(6)},${parcel.centroid.lng.toFixed(6)}`
    : null;

  return `
    <p class="cx-section">The parcel</p>
    <div class="cx-map">
      ${svg || '<div class="cx-nomap">The landowner has not drawn this parcel\'s boundary yet.</div>'}
      ${area || maps ? `<div class="cx-map-foot"><span>${area ? e(area) : ''}</span>
        ${maps ? `<a href="${e(maps)}" target="_blank" rel="noopener noreferrer">Open in Google Maps →</a>` : ''}</div>` : ''}
    </div>

    <div class="cx-details">
      <div class="cx-row"><span>Parcel</span><span>${e(p.parcelName)}</span></div>
      <div class="cx-row"><span>Landowner</span><span>${e(p.landownerName)}</span></div>
      <div class="cx-row"><span>Location</span><span>${e(parcel.location || 'Not recorded')}</span></div>
      ${area ? `<div class="cx-row"><span>Area</span><span>${e(area)}</span></div>` : ''}
      <div class="cx-row"><span>Budget${p.budget ? ` · ${e(p.budget.season)}` : ''}</span>
        <span>${p.budget ? `<span class="cx-budget">${e(fmtPkr(p.budget.amountPkr))}</span>` : 'Not set yet'}</span></div>
      <div class="cx-row"><span>Expires</span><span>${fmtDate(p.expiresAt)}</span></div>
    </div>`;
}

/** An icon in a ring, for the pages that are not an open invitation. */
const statusIcon = (path, bad = false) => `
<div class="cx-icon${bad ? ' cx-bad' : ''}">
  <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor"
       stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${path}</svg>
</div>`;
const ICON = {
  check: '<path d="M20 6 9 17l-5-5"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  cross: '<path d="M18 6 6 18"/><path d="m6 6 12 12"/>',
  link: '<path d="M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-1 1"/><path d="M14 11a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l1-1"/>',
};

function body(p) {
  switch (p.state) {
    case 'valid':
      return `
        <div class="cx-brand">${mark}<b>Cropsify</b><span>Farm management</span></div>
        <p class="cx-kicker">Manager invitation</p>
        <h1 class="cx-title">Manage <em>${e(p.parcelName)}</em> on Cropsify</h1>
        <p class="cx-lede"><span class="cx-strong">${e(p.landownerName)}</span> has invited you to
          look after their land as a farm manager — tasks, workers and expenses, from your phone.</p>

        ${downloadButton(p)}

        ${parcelSection(p)}

        <p class="cx-section">How to accept</p>
        <ol class="cx-steps">
          <li class="cx-step"><span class="cx-num">1</span><div>
            <h3>Install Cropsify</h3>
            <p>Download the app and open it on your phone.</p></div></li>
          <li class="cx-step"><span class="cx-num">2</span><div>
            <h3>Register as a Manager</h3>
            <p>Tap <span class="cx-strong">Create account</span> and choose the
               <span class="cx-strong">Manager</span> role.</p></div></li>
          <li class="cx-step"><span class="cx-num">3</span><div>
            <h3>Use this email address</h3>
            <p>Register with exactly this address, then verify it with the code we send:</p>
            <span class="cx-addr">${e(p.email)}</span></div></li>
        </ol>

        <div class="cx-note"><p>Once your account is verified you are linked to
          ${e(p.parcelName)} automatically — there is nothing else to accept. Already a manager on
          Cropsify with a different email? Ask ${e(p.landownerName)} to assign you from the app.</p></div>`;
    case 'accepted':
      return `
        ${statusIcon(ICON.check)}
        <h1 class="cx-title" style="margin-top:26px">Invitation accepted</h1>
        <p class="cx-lede">This invitation to manage <span class="cx-strong">${e(p.parcelName)}</span>
          has already been used. Open the Cropsify app and sign in with the manager account that
          accepted it.</p>`;
    case 'revoked':
      return `
        ${statusIcon(ICON.cross, true)}
        <h1 class="cx-title" style="margin-top:26px">Invitation withdrawn</h1>
        <p class="cx-lede">${e(p.landownerName)} has withdrawn this invitation. Ask them to send a new
          one if you still expect to manage <span class="cx-strong">${e(p.parcelName)}</span>.</p>`;
    case 'expired':
      return `
        ${statusIcon(ICON.clock, true)}
        <h1 class="cx-title" style="margin-top:26px">Invitation expired</h1>
        <p class="cx-lede">This invitation to manage <span class="cx-strong">${e(p.parcelName)}</span>
          expired on ${fmtDate(p.expiresAt)}. Ask ${e(p.landownerName)} to send a new one.</p>`;
    default:
      return `
        ${statusIcon(ICON.link, true)}
        <h1 class="cx-title" style="margin-top:26px">Link not valid</h1>
        <p class="cx-lede">This page needs the invitation link from your email. Check that the
          whole link was opened, or ask the landowner to send a new invitation.</p>`;
  }
}

function renderInvitePage(p) {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Cropsify — Manager invitation</title>
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Instrument+Serif:ital@0;1&family=Manrope:wght@400;500;600;700&display=swap" rel="stylesheet">
<style>${css}</style>
</head>
<body><div class="cx-wrap"><main class="cx-card">
  ${body(p)}
  <p class="cx-foot">Cropsify · farm management</p>
</main></div></body>
</html>`;
}

module.exports = { renderInvitePage };
