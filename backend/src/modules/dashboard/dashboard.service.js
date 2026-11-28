/**
 * The landowner's home screen (FR1.19, FR1.20) and the morning briefing
 * (FR1.18, ER32).
 *
 * Reads across every module rather than owning a table of its own. The counts are
 * computed on request — a cached "pending tasks: 6" that is actually 4 is worse
 * than a slightly slower screen, because the whole product is a claim that the
 * numbers can be trusted.
 */
const { query } = require('../../config/database');
const { accessibleParcelIds, assertParcelAccess } = require('../parcels/parcel.access');
const riskRepo = require('../risks/risk.repository');
const notifications = require('../notifications/notification.service');

/**
 * Everything the dashboard needs, in one round of parallel queries.
 *
 * Each concern is its own query on purpose. Joining tasks, expenses, attendance
 * and alerts into one statement multiplies rows before they are counted, and the
 * resulting numbers are wrong in a way that looks plausible.
 */
async function overview(userId, { parcelId } = {}) {
  let parcelIds = await accessibleParcelIds(userId);
  if (parcelId) {
    await assertParcelAccess(userId, parcelId, 'read');
    parcelIds = [parcelId];
  }

  if (!parcelIds.length) {
    return {
      parcels: { count: 0, totalAcres: 0 },
      tasks: { pending: 0, overdue: 0, awaitingReview: 0 },
      finance: { pendingExpenses: 0, pendingAmountPkr: 0, allocatedPkr: 0,
                 spentPkr: 0, utilisationPct: null },
      alerts: { weather: 0, risks: 0, critical: 0 },
      workers: { registered: 0, presentToday: 0 },
      calendar: { next: null, dueThisWeek: 0 },
      unread: { notifications: 0, messages: 0 },
    };
  }

  const [parcels, tasks, expenses, budgets, weather, risks, workers, calendar,
         unreadNotifications, unreadMessages] = await Promise.all([
    query(
      `SELECT COUNT(*)::int AS count, COALESCE(SUM(area_acres), 0) AS total_acres
       FROM parcels WHERE id = ANY($1::uuid[])`, [parcelIds]),

    query(
      `SELECT COUNT(*) FILTER (WHERE status IN ('pending','in_progress','needs_redo'))::int
                AS pending,
              COUNT(*) FILTER (WHERE due_at < NOW()
                               AND status IN ('pending','in_progress','needs_redo'))::int
                AS overdue,
              COUNT(*) FILTER (WHERE status = 'pending_review')::int AS awaiting_review
       FROM tasks WHERE parcel_id = ANY($1::uuid[])`, [parcelIds]),

    query(
      `SELECT COUNT(*) FILTER (WHERE status = 'pending')::int AS pending_count,
              COALESCE(SUM(amount_pkr) FILTER (WHERE status = 'pending'), 0) AS pending_amount,
              COALESCE(SUM(amount_pkr) FILTER (WHERE status = 'approved'), 0) AS spent
       FROM expenses WHERE parcel_id = ANY($1::uuid[])`, [parcelIds]),

    query(
      `SELECT COALESCE(SUM(amount_pkr), 0) AS allocated
       FROM budgets WHERE parcel_id = ANY($1::uuid[]) AND is_active`, [parcelIds]),

    query(
      `SELECT COUNT(*)::int AS count
       FROM weather_alerts
       WHERE parcel_id = ANY($1::uuid[]) AND acknowledged_at IS NULL
         AND forecast_date >= CURRENT_DATE - 1`, [parcelIds]),

    riskRepo.summary(parcelIds, {}),

    query(
      `SELECT COUNT(DISTINCT w.id)::int AS registered,
              COUNT(DISTINCT a.worker_id) FILTER (
                WHERE a.work_date = CURRENT_DATE AND a.status IN ('present','late'))::int
                AS present_today
       FROM workers w
       LEFT JOIN attendance a ON a.worker_id = w.id
       WHERE w.parcel_id = ANY($1::uuid[]) AND w.is_active`, [parcelIds]),

    query(
      `SELECT MIN(a.scheduled_date) AS next_date,
              COUNT(*) FILTER (
                WHERE a.scheduled_date BETWEEN CURRENT_DATE AND CURRENT_DATE + 7)::int
                AS due_this_week
       FROM plan_activities a
       JOIN seasonal_plans p ON p.id = a.plan_id AND p.status = 'active'
       WHERE p.parcel_id = ANY($1::uuid[])
         AND a.status = 'pending' AND a.scheduled_date >= CURRENT_DATE`, [parcelIds]),

    query(
      `SELECT COUNT(*)::int AS count FROM notifications
       WHERE user_id = $1 AND is_read = FALSE`, [userId]),

    query(
      `SELECT COUNT(*)::int AS count
       FROM messages m
       JOIN message_threads t ON t.id = m.thread_id
       WHERE (t.landowner_id = $1 OR t.manager_id = $1)
         AND m.read_at IS NULL AND m.sender_id IS DISTINCT FROM $1`, [userId]),
  ]);

  const allocated = Number(budgets.rows[0].allocated);
  const spent = Number(expenses.rows[0].spent);

  return {
    parcels: {
      count: parcels.rows[0].count,
      totalAcres: Number(parcels.rows[0].total_acres),
    },
    tasks: {
      pending: tasks.rows[0].pending,
      overdue: tasks.rows[0].overdue,
      awaitingReview: tasks.rows[0].awaiting_review,
    },
    finance: {
      pendingExpenses: expenses.rows[0].pending_count,
      pendingAmountPkr: Number(expenses.rows[0].pending_amount),
      allocatedPkr: allocated,
      spentPkr: spent,
      // Null rather than 0 when nothing is allocated: "no budget set" and
      // "nothing spent yet" are different answers and a bar cannot show both.
      utilisationPct: allocated > 0 ? Math.round((spent / allocated) * 100) : null,
    },
    alerts: {
      weather: weather.rows[0].count,
      risks: risks.open,
      critical: risks.critical,
    },
    workers: {
      registered: workers.rows[0].registered,
      presentToday: workers.rows[0].present_today,
    },
    calendar: {
      next: calendar.rows[0].next_date,
      dueThisWeek: calendar.rows[0].due_this_week,
    },
    unread: {
      notifications: unreadNotifications.rows[0].count,
      messages: unreadMessages.rows[0].count,
    },
  };
}

// ---------------------------------------------------------------------------
// The morning briefing
// ---------------------------------------------------------------------------

/**
 * Compose the briefing from live farm data (FR1.18, ER32).
 *
 * Rule-based templates over real figures — no model involved, and none needed.
 * Every line states a number the landowner could go and verify, which is the
 * difference between a briefing and a horoscope.
 *
 * Exported and pure-ish so the wording can be tested against a known overview.
 */
function composeBriefing(overviewData, { weather = null, parcelName = null, satellite = null } = {}) {
  const lines = [];

  // FE-2 / FR1.17 name satellite health first. From each parcel's latest NDVI
  // badge (satellite job), in the SRS's bands; said only when something was measured.
  if (satellite && satellite.measured > 0) {
    const s = satellite;
    const plural = (n) => (n === 1 ? 'parcel' : 'parcels');
    const age = s.newestAgeDays > 7 ? ` Latest clear pass ${s.newestAgeDays} days ago.` : '';
    const worst = `${s.worst.name}, NDVI ${s.worst.ndvi.toFixed(2)}`;
    if (s.stressed > 0) {
      lines.push({ kind: 'satellite', tone: 'urgent',
                   text: `Satellite: ${s.stressed} ${plural(s.stressed)} stressed (lowest ${worst}).${age}` });
    } else if (s.moderate > 0) {
      lines.push({ kind: 'satellite', tone: 'action',
                   text: `Satellite: ${s.moderate} ${plural(s.moderate)} moderate (lowest ${worst}).${age}` });
    } else {
      lines.push({ kind: 'satellite', tone: 'neutral',
                   text: `Satellite: ${s.measured === 1 ? 'the measured parcel is' : `all ${s.measured} measured parcels are`} healthy.${age}` });
    }
  }

  if (overviewData.alerts.critical > 0) {
    lines.push({
      kind: 'risk', tone: 'urgent',
      text: `${overviewData.alerts.critical} high-severity risk${
        overviewData.alerts.critical === 1 ? '' : 's'} still open.`,
    });
  }
  if (overviewData.alerts.weather > 0) {
    lines.push({
      kind: 'weather', tone: 'urgent',
      text: `${overviewData.alerts.weather} weather alert${
        overviewData.alerts.weather === 1 ? '' : 's'} not yet acknowledged.`,
    });
  } else if (weather && weather.temp_c !== null && weather.temp_c !== undefined) {
    lines.push({
      kind: 'weather', tone: 'neutral',
      text: `${parcelName ? `${parcelName}: ` : ''}${Math.round(weather.temp_c)}°C`
        + `${weather.condition ? `, ${weather.condition}` : ''}.`,
    });
  }

  if (overviewData.tasks.overdue > 0) {
    lines.push({
      kind: 'tasks', tone: 'urgent',
      text: `${overviewData.tasks.overdue} task${
        overviewData.tasks.overdue === 1 ? ' is' : 's are'} overdue.`,
    });
  }
  if (overviewData.tasks.awaitingReview > 0) {
    lines.push({
      kind: 'tasks', tone: 'action',
      text: `${overviewData.tasks.awaitingReview} task${
        overviewData.tasks.awaitingReview === 1 ? '' : 's'} waiting for your review.`,
    });
  }
  if (overviewData.finance.pendingExpenses > 0) {
    lines.push({
      kind: 'finance', tone: 'action',
      text: `${overviewData.finance.pendingExpenses} expense${
        overviewData.finance.pendingExpenses === 1 ? '' : 's'} to approve, `
        + `PKR ${overviewData.finance.pendingAmountPkr.toLocaleString()}.`,
    });
  }
  if (overviewData.finance.utilisationPct !== null
      && overviewData.finance.utilisationPct >= 80) {
    lines.push({
      kind: 'finance', tone: 'urgent',
      text: `Budget is ${overviewData.finance.utilisationPct}% used.`,
    });
  }
  if (overviewData.calendar.dueThisWeek > 0) {
    lines.push({
      kind: 'calendar', tone: 'neutral',
      text: `${overviewData.calendar.dueThisWeek} scheduled activit${
        overviewData.calendar.dueThisWeek === 1 ? 'y' : 'ies'} this week.`,
    });
  }
  if (overviewData.workers.registered > 0) {
    lines.push({
      kind: 'workers', tone: 'neutral',
      text: `${overviewData.workers.presentToday} of ${overviewData.workers.registered} `
        + 'workers checked in.',
    });
  }

  const urgent = lines.filter((l) => l.tone === 'urgent').length;
  const headline = urgent > 0
    ? `${urgent} thing${urgent === 1 ? '' : 's'} need your attention`
    : lines.length
      ? 'Your farm is running normally'
      : 'Nothing to report';

  return { headline, lines, needsAttention: urgent > 0 };
}

async function briefingFor(userId) {
  const data = await overview(userId);

  // The weather of the first parcel with a reading — a single-line summary, not
  // a per-parcel forecast the briefing has no room for.
  const { rows } = await query(
    `SELECT o.temp_c, o.condition, p.name
     FROM weather_observations o
     JOIN parcels p ON p.id = o.parcel_id
     WHERE p.owner_id = $1 AND p.is_active
     ORDER BY o.observed_at DESC LIMIT 1`,
    [userId],
  );
  const weather = rows[0]
    ? { temp_c: Number(rows[0].temp_c), condition: rows[0].condition }
    : null;
  // Required here: the satellite service pulls in billing and parcel access.
  const satellite = await require('../satellite/satellite.service')
    .healthSummary(await accessibleParcelIds(userId));

  return {
    ...composeBriefing(data, { weather, parcelName: rows[0]?.name, satellite }),
    satellite,
    overview: data,
    generatedAt: new Date().toISOString(),
  };
}

/**
 * Store today's briefing and push it. Idempotent through the unique key, so a
 * retry after a partial run cannot send a second one.
 *
 * @returns {Promise<object|null>} null when one already exists for today
 */
async function storeBriefing(userId, briefing, date) {
  const { rows } = await query(
    `INSERT INTO daily_briefings (user_id, briefing_date, payload)
     VALUES ($1, $2, $3)
     ON CONFLICT (user_id, briefing_date) DO NOTHING
     RETURNING id, user_id, briefing_date, payload, created_at`,
    [userId, date, JSON.stringify(briefing)],
  );
  if (!rows[0]) return null;

  await notifications.notify(userId, 'daily_briefing', {
    title: briefing.headline,
    body: briefing.lines.slice(0, 2).map((l) => l.text).join(' '),
    entityType: 'briefing',
    entityId: rows[0].id,
  });
  return rows[0];
}

async function listBriefings(userId, { limit = 14 } = {}) {
  const { rows } = await query(
    `SELECT id, user_id, briefing_date, payload, created_at
     FROM daily_briefings WHERE user_id = $1
     ORDER BY briefing_date DESC LIMIT $2`,
    [userId, limit],
  );
  return rows;
}

module.exports = { overview, briefingFor, composeBriefing, storeBriefing, listBriefings };
