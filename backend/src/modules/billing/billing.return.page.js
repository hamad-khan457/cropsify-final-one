/**
 * The page Safepay sends the landowner's browser back to after checkout.
 *
 * Served by this API (GET /api/v1/billing/safepay/return|cancel/:ref) because
 * the browser has to land somewhere. It says how the payment went — as the
 * server has just confirmed with Safepay — and to go back to the app, which asks
 * the server again when it comes to the front. Plain HTML and CSS, no scripts;
 * the palette is the app's (see managers/invite.page.js).
 */
const C = {
  paper: '#F2EFE8', ink: '#16241C', body: '#5E6A61', muted: '#6E7A70',
  brass: '#A98C4B', clay: '#8A3F31', moss: '#3E5A46', line: '#E2DBCC',
};

const fmtDate = (d) => new Date(d).toLocaleDateString('en-GB', {
  day: 'numeric', month: 'long', year: 'numeric', timeZone: 'Asia/Karachi',
});

const WORDS = {
  paid: (r) => ({
    kicker: 'Payment received',
    title: 'You’re on Cropsify Pro',
    body: r.paidUntil ? `Pro is paid until ${fmtDate(r.paidUntil)}.` : 'Pro is now on.',
    color: C.moss,
  }),
  pending: () => ({
    kicker: 'Almost there',
    title: 'Waiting for Safepay',
    body: 'Safepay has not confirmed the payment yet. Go back to Cropsify — Pro switches on as soon as it does.',
    color: C.brass,
  }),
  failed: () => ({
    kicker: 'Not paid',
    title: 'The payment did not go through',
    body: 'Nothing was charged. You can try again from Billing & plan in the app.',
    color: C.clay,
  }),
  unknown: () => ({
    kicker: 'Cropsify',
    title: 'Payment not found',
    body: 'This link does not match a payment. Open Billing & plan in the app to see your plan.',
    color: C.clay,
  }),
};

function renderReturnPage(result) {
  return renderPage((WORDS[result?.status] || WORDS.unknown)(result || {}));
}

/**
 * The page itself, for any return from Safepay: { kicker, title, body, color }.
 * `color` is a palette colour or its name (moss, brass, clay). Used by the
 * payouts module for a landowner paying a manager. Every string is escaped.
 */
function renderPage(words) {
  const esc = (v) => `${v ?? ''}`.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
  const w = {
    kicker: esc(words.kicker), title: esc(words.title), body: esc(words.body),
    color: C[words.color] || words.color || C.ink,
  };
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${w.title} · Cropsify</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:${C.paper};color:${C.ink};
  font-family:'Manrope',ui-sans-serif,system-ui,sans-serif;-webkit-font-smoothing:antialiased}
.wrap{min-height:100vh;min-height:100dvh;display:flex;align-items:center;justify-content:center;padding:40px 0}
.card{width:100%;max-width:430px;padding:0 34px}
.kicker{font-size:9.5px;font-weight:600;letter-spacing:1.9px;text-transform:uppercase;color:${w.color};margin:0}
.title{font-family:'Instrument Serif',Georgia,serif;font-weight:400;font-size:34px;line-height:1.12;margin:10px 0 0}
.body{font-size:14px;line-height:1.6;color:${C.body};margin:14px 0 0}
.rule{border:0;border-top:1px solid ${C.line};margin:26px 0}
.next{font-size:13px;line-height:1.6;color:${C.muted};margin:0}
</style>
</head>
<body>
<div class="wrap"><div class="card">
  <p class="kicker">${w.kicker}</p>
  <h1 class="title">${w.title}</h1>
  <p class="body">${w.body}</p>
  <hr class="rule">
  <p class="next">You can close this page and return to the Cropsify app.</p>
</div></div>
</body>
</html>`;
}

module.exports = { renderReturnPage, renderPage };
