/**
 * The farmer's own figures for the assistant (SRS M9 FE-3 personalised advice, FE-7
 * financial and market guidance): plain fact lines built from the other modules'
 * services, which apply their own access rules. Rule-based - the language model only
 * phrases these lines, and the assistant service checks it copied the numbers.
 */
const dashboard = require('../dashboard/dashboard.service');
const finance = require('../finance/finance.service');
const prices = require('../prices/price.service');

const pkr = (n) => `PKR ${Math.round(Number(n) || 0).toLocaleString('en-US')}`;

/** Farm status: parcels, tasks, alerts, workers, pending expenses. Null with no parcels. */
async function farmFacts(userId) {
  const o = await dashboard.overview(userId);
  if (!o.parcels.count) return null;
  const facts = [
    `Parcels: ${o.parcels.count}, ${Number(o.parcels.totalAcres).toFixed(1)} acres in total`,
    `Tasks open: ${o.tasks.pending}; overdue: ${o.tasks.overdue}; waiting for review: ${o.tasks.awaitingReview}`,
    `Weather alerts not acknowledged: ${o.alerts.weather}; open risks: ${o.alerts.risks}, `
      + `of which high-severity: ${o.alerts.critical}`,
    `Workers registered: ${o.workers.registered}; checked in today: ${o.workers.presentToday}`,
    `Expenses waiting for approval: ${o.finance.pendingExpenses} (${pkr(o.finance.pendingAmountPkr)})`,
  ];
  if (o.calendar.dueThisWeek) facts.push(`Scheduled activities this week: ${o.calendar.dueThisWeek}`);
  const briefing = dashboard.composeBriefing(o);
  return { facts, headline: briefing.headline };
}

/** Spending against budget, by category. */
async function financeFacts(userId) {
  const s = await finance.summary(userId, {});
  const facts = [
    `Approved spending: ${pkr(s.approvedPkr)}`,
    `Waiting for approval: ${pkr(s.pendingPkr)}${s.pendingCount ? ` in ${s.pendingCount} expenses` : ''}`,
  ];
  if (s.allocatedPkr > 0) {
    facts.push(`Budget allocated: ${pkr(s.allocatedPkr)}`,
      `Budget remaining: ${pkr(s.remainingPkr)}`,
      `Budget used: ${Math.round((s.approvedPkr / s.allocatedPkr) * 100)}%`);
  } else {
    facts.push('No budget has been set');
  }
  for (const c of (s.byCategory || []).slice(0, 5)) {
    facts.push(`Spent on ${c.category}: ${pkr(c.amountPkr)} (${c.pct}% of approved spending)`);
  }
  return { facts };
}

/**
 * Today's Punjab rates. Narrowed to the crops the question names (English or Urdu
 * name) when it names any; otherwise every crop with a price.
 */
async function marketFacts(question) {
  const board = await prices.board({ province: 'Punjab' });
  const rows = (board?.prices || []).filter((p) => p.price_pkr_per_40kg);
  const q = (question || '').toLowerCase();
  const named = rows.filter((p) => q.includes(p.crop_name.toLowerCase())
    || q.includes(p.crop_id.replace(/_/g, ' ')) || (p.name_ur && q.includes(p.name_ur)));
  const STATUS = { live: 'live mandi rate', stale: 'older mandi rate', manual: 'set by admin',
                   placeholder: 'placeholder, not a market quote' };
  const facts = (named.length ? named : rows).map((p) => {
    const m = p.latest_market;
    return `${p.crop_name}: ${pkr(p.price_pkr_per_40kg)} per 40 kg (${STATUS[p.status] || p.status}`
      + `${m ? `, mandi range ${pkr(m.low_pkr_per_40kg)}-${pkr(m.high_pkr_per_40kg)} on ${m.price_date}` : ''})`;
  });
  if (!facts.length) return null;
  facts.unshift(`Rates as of ${board.as_of}, Punjab`);
  return { facts };
}

module.exports = { farmFacts, financeFacts, marketFacts, pkr };
