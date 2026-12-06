/**
 * The page Safepay sends the landowner's browser back to after checkout.
 *
 * Served by this API (GET /api/v1/billing/safepay/return|cancel/:ref) because
 * the browser has to land somewhere. It says how the payment went — as the
 * server has just confirmed with Safepay — and to go back to the app, which asks
 * the server again when it comes to the front. Plain HTML and CSS, no scripts and
 * nothing loaded from elsewhere; it wears the app's look (manager_theme.dart):
 * mint page, a white 24 px card, Lexend, one green.
 */
const C = {
  page: '#EEF3EC', card: '#FFFFFF', ink: '#14241A', body: '#33443A', muted: '#5B6B60',
  line: '#D5E2D6', quiet: '#F7FAF6', forest: '#1E6B3F', hero: '#1F5E3A',
  leafWash: '#E1EEE3', amber: '#7A5719', amberWash: '#F6ECD8', clay: '#9E3A28', clayWash: '#F8E6E1',
};

/** A status's look: the ink, the wash behind it, and its icon (24 px stroke paths). */
const TONES = {
  moss: { fg: C.forest, bg: C.leafWash, icon: '<path d="M5 12.5l4.5 4.5L19 7.5"/>' },
  brass: { fg: C.amber, bg: C.amberWash, icon: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>' },
  clay: { fg: C.clay, bg: C.clayWash, icon: '<path d="M7 7l10 10M17 7L7 17"/>' },
};

const fmtDate = (d) => new Date(d).toLocaleDateString('en-GB', {
  day: 'numeric', month: 'long', year: 'numeric', timeZone: 'Asia/Karachi',
});

const WORDS = {
  paid: (r) => ({
    kicker: 'Payment received',
    title: 'You’re on Cropsify Pro',
    body: r.paidUntil ? `Pro is paid until ${fmtDate(r.paidUntil)}.` : 'Pro is now on.',
    color: 'moss',
  }),
  pending: () => ({
    kicker: 'Almost there',
    title: 'Waiting for Safepay',
    body: 'Safepay has not confirmed the payment yet. Go back to Cropsify — Pro switches on as soon as it does.',
    color: 'brass',
  }),
  failed: () => ({
    kicker: 'Not paid',
    title: 'The payment did not go through',
    body: 'Nothing was charged. You can try again from Billing & plan in the app.',
    color: 'clay',
  }),
  unknown: () => ({
    kicker: 'Cropsify',
    title: 'Payment not found',
    body: 'This link does not match a payment. Open Billing & plan in the app to see your plan.',
    color: 'clay',
  }),
};

function renderReturnPage(result) {
  return renderPage((WORDS[result?.status] || WORDS.unknown)(result || {}));
}

/**
 * The page itself, for any return from Safepay: { kicker, title, body, color }.
 * `color` names a tone: moss (done), brass (waiting) or clay (not paid). Used by
 * the payouts module for a landowner paying a manager or workers' wages. Every
 * string is escaped.
 */
function renderPage(words) {
  const esc = (v) => `${v ?? ''}`.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
  const tone = TONES[words.color] || TONES.clay;
  const w = { kicker: esc(words.kicker), title: esc(words.title), body: esc(words.body) };
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<meta name="theme-color" content="${C.hero}">
<title>${w.title} · Cropsify</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:${C.page};color:${C.ink};
  font-family:'Lexend',ui-sans-serif,system-ui,-apple-system,'Segoe UI',Roboto,sans-serif;-webkit-font-smoothing:antialiased}
.top{background:${C.hero};color:#fff;border-radius:0 0 28px 28px;padding:28px 24px 64px}
.brand{display:flex;align-items:center;gap:10px;font-size:20px;font-weight:600;max-width:430px;margin:0 auto}
.mark{width:36px;height:36px;border-radius:50%;border:1.5px solid rgba(255,255,255,.55);display:flex;align-items:center;justify-content:center}
.wrap{max-width:430px;margin:-44px auto 0;padding:0 18px 40px}
.card{background:${C.card};border-radius:24px;padding:28px 24px 24px;
  box-shadow:0 1px 2px rgba(20,36,26,.05),0 10px 28px rgba(20,36,26,.07)}
.badge{width:64px;height:64px;border-radius:50%;background:${tone.bg};color:${tone.fg};display:flex;align-items:center;justify-content:center}
.badge svg{width:32px;height:32px}
.pill{display:inline-block;margin-top:18px;padding:5px 12px;border-radius:999px;background:${tone.bg};color:${tone.fg};
  font-size:13px;font-weight:600}
.title{font-size:28px;font-weight:600;line-height:1.2;letter-spacing:-.3px;margin:12px 0 0}
.body{font-size:15px;line-height:1.55;color:${C.body};margin:10px 0 0}
.next{display:flex;gap:12px;align-items:center;margin-top:22px;padding:14px 16px;border-radius:18px;background:${C.quiet};
  border:1px solid ${C.line};font-size:14px;line-height:1.45;color:${C.muted}}
.next svg{flex:none;width:22px;height:22px;color:${C.forest}}
</style>
</head>
<body>
<header class="top"><div class="brand">
  <span class="mark"><svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="#fff" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20V9"/><path d="M12 13c0-3 2-5 5-5 0 3-2 5-5 5z"/><path d="M12 15c0-2.5-1.8-4-4.2-4 0 2.5 1.8 4 4.2 4z"/></svg></span>
  Cropsify
</div></header>
<main class="wrap"><div class="card">
  <div class="badge"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">${tone.icon}</svg></div>
  <span class="pill">${w.kicker}</span>
  <h1 class="title">${w.title}</h1>
  <p class="body">${w.body}</p>
  <div class="next"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="7" y="3" width="10" height="18" rx="2.5"/><path d="M11 17.5h2"/></svg>
  You can close this page and return to the Cropsify app.</div>
</div></main>
</body>
</html>`;
}

module.exports = { renderReturnPage, renderPage };
