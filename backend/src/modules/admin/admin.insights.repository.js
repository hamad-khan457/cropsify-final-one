/**
 * Platform-wide aggregates for the admin panel (FR10.6, FR10.7).
 *
 * Deliberately separate from the landowner-facing reports. Those scope to
 * `accessibleParcelIds`, which is empty for an admin — an admin owns no parcels
 * and manages none. These queries span every account, which is exactly why they
 * live behind `authorize('admin')` and nowhere else.
 *
 * Every query here is read-only. The admin panel oversees; it does not reach
 * into a landowner's farm and change it.
 */
const { query } = require('../../config/database');

/** FR10.6: how work is flowing across the whole platform. */
async function taskInsights({ from, to } = {}) {
  const params = [from ?? null, to ?? null];
  const window = `($1::timestamptz IS NULL OR created_at >= $1)
                  AND ($2::timestamptz IS NULL OR created_at <= $2)`;

  const { rows: totals } = await query(
    `SELECT COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE status = 'approved')::int AS approved,
            COUNT(*) FILTER (WHERE status = 'cancelled')::int AS cancelled,
            COUNT(*) FILTER (WHERE status IN ('pending','in_progress','needs_redo'))::int AS open,
            COUNT(*) FILTER (WHERE due_at < NOW()
                             AND status IN ('pending','in_progress','needs_redo'))::int AS overdue,
            COUNT(*) FILTER (WHERE escalated_at IS NOT NULL)::int AS escalated,
            -- Calendar hours from creation to approval, for approved work only.
            ROUND(AVG(EXTRACT(EPOCH FROM (approved_at - created_at)) / 3600.0)
                  FILTER (WHERE approved_at IS NOT NULL)::numeric, 1) AS avg_hours_to_approve
     FROM tasks WHERE ${window}`,
    params,
  );

  // FR10.6 asks for the most-delayed task *types*. There is no type column —
  // tasks are free-text — so the title is the closest honest grouping, and it
  // only means anything where the same wording recurs. Reported with its count
  // so a "bottleneck" of one task is visible as such.
  const { rows: delayed } = await query(
    `SELECT lower(trim(title)) AS title,
            COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE escalated_at IS NOT NULL)::int AS escalated,
            ROUND(AVG(EXTRACT(EPOCH FROM (approved_at - created_at)) / 3600.0)
                  FILTER (WHERE approved_at IS NOT NULL)::numeric, 1) AS avg_hours
     FROM tasks
     WHERE ${window}
     GROUP BY lower(trim(title))
     HAVING COUNT(*) > 1
     ORDER BY COUNT(*) FILTER (WHERE escalated_at IS NOT NULL) DESC,
              AVG(EXTRACT(EPOCH FROM (approved_at - created_at))) DESC NULLS LAST
     LIMIT 10`,
    params,
  );

  const { rows: bySource } = await query(
    `SELECT source, COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE status = 'approved')::int AS approved
     FROM tasks WHERE ${window}
     GROUP BY source ORDER BY COUNT(*) DESC`,
    params,
  );

  return { totals: totals[0], mostDelayed: delayed, bySource };
}

/** FR10.7: spending across every landowner account. */
async function financeInsights({ from, to } = {}) {
  const params = [from ?? null, to ?? null];
  const window = `($1::timestamptz IS NULL OR e.submitted_at >= $1)
                  AND ($2::timestamptz IS NULL OR e.submitted_at <= $2)`;

  const { rows: totals } = await query(
    `SELECT COUNT(*)::int AS total,
            COALESCE(SUM(e.amount_pkr) FILTER (WHERE e.status = 'approved'), 0) AS approved_pkr,
            COALESCE(SUM(e.amount_pkr) FILTER (WHERE e.status = 'pending'), 0)  AS pending_pkr,
            COALESCE(SUM(e.amount_pkr) FILTER (WHERE e.status = 'rejected'), 0) AS rejected_pkr,
            COUNT(*) FILTER (WHERE e.is_possible_duplicate)::int AS flagged,
            COUNT(*) FILTER (WHERE e.status = 'rejected')::int AS rejected_count
     FROM expenses e WHERE ${window}`,
    params,
  );

  const { rows: byCategory } = await query(
    `SELECT e.category, COUNT(*)::int AS count,
            COALESCE(SUM(e.amount_pkr) FILTER (WHERE e.status = 'approved'), 0) AS amount_pkr
     FROM expenses e WHERE ${window}
     GROUP BY e.category ORDER BY 3 DESC`,
    params,
  );

  // Budget pressure per parcel, so an admin can see who is about to overspend
  // without opening every account.
  const { rows: budgets } = await query(
    `SELECT b.id, b.season, p.name AS parcel_name, o.full_name AS owner_name,
            b.amount_pkr, b.alert_threshold_pct,
            COALESCE((SELECT SUM(x.amount_pkr) FROM expenses x
                      WHERE x.budget_id = b.id AND x.status = 'approved'), 0) AS spent_pkr
     FROM budgets b
     JOIN parcels p ON p.id = b.parcel_id
     JOIN users o   ON o.id = p.owner_id
     WHERE b.is_active
     ORDER BY 7 / NULLIF(b.amount_pkr, 0) DESC NULLS LAST
     LIMIT 20`,
  );

  /**
   * FR10.7's "unusual spending anomalies".
   *
   * Two narrow rules rather than a model: a claim far above what that category
   * normally costs on the platform, and a claim the duplicate check already
   * flagged. Narrow on purpose — an anomaly list that cries wolf trains an admin
   * to scroll past it, which is worse than not having one.
   */
  const { rows: anomalies } = await query(
    `WITH norms AS (
       SELECT category,
              AVG(amount_pkr) AS mean,
              STDDEV_POP(amount_pkr) AS sd,
              COUNT(*) AS n
       FROM expenses WHERE status <> 'rejected'
       GROUP BY category
     )
     SELECT e.id, e.category, e.amount_pkr, e.description, e.status,
            e.is_possible_duplicate, e.submitted_at,
            p.name AS parcel_name, o.full_name AS owner_name, s.full_name AS submitted_by_name,
            ROUND(n.mean::numeric, 0) AS category_mean_pkr,
            CASE WHEN e.is_possible_duplicate THEN 'possible duplicate'
                 ELSE 'far above the usual for this category' END AS reason
     FROM expenses e
     JOIN parcels p    ON p.id = e.parcel_id
     JOIN users o      ON o.id = p.owner_id
     LEFT JOIN users s ON s.id = e.submitted_by
     JOIN norms n      ON n.category = e.category
     WHERE ${window}
       AND (
         e.is_possible_duplicate
         -- Needs a real sample before "unusual" means anything; with three
         -- claims in a category the mean is noise, not a norm.
         OR (n.n >= 5 AND n.sd > 0 AND e.amount_pkr > n.mean + (3 * n.sd))
       )
     ORDER BY e.submitted_at DESC
     LIMIT 25`,
    params,
  );

  return { totals: totals[0], byCategory, budgets, anomalies };
}

/** FR10.5: platform activity, for the dashboard's health strip. */
async function platformActivity() {
  const { rows } = await query(
    `SELECT
       (SELECT COUNT(*)::int FROM parcels WHERE is_active) AS parcels,
       (SELECT COALESCE(ROUND(SUM(area_acres)::numeric, 0), 0) FROM parcels WHERE is_active)
         AS total_acres,
       (SELECT COUNT(*)::int FROM tasks
         WHERE created_at >= NOW() - INTERVAL '7 days') AS tasks_this_week,
       (SELECT COUNT(*)::int FROM expenses
         WHERE submitted_at >= NOW() - INTERVAL '7 days') AS expenses_this_week,
       (SELECT COUNT(*)::int FROM workers WHERE is_active) AS workers,
       (SELECT COUNT(*)::int FROM risk_log WHERE status IN ('open','assigned')) AS open_risks,
       (SELECT COUNT(*)::int FROM weather_alerts
         WHERE acknowledged_at IS NULL AND forecast_date >= CURRENT_DATE) AS open_weather_alerts,
       (SELECT COUNT(*)::int FROM seasonal_plans WHERE status = 'active') AS active_plans`,
  );
  return rows[0];
}

/**
 * The last few scheduled runs per job (FR10.2 — system health).
 *
 * An admin panel that claims "satellite pipeline: scheduled" without reading
 * anything is decoration. This reports what actually ran.
 */
async function jobHealth() {
  const { rows } = await query(
    `SELECT DISTINCT ON (job_name)
            job_name, started_at, finished_at, status, detail
     FROM job_runs
     ORDER BY job_name, started_at DESC`,
  );
  return rows;
}

module.exports = { taskInsights, financeInsights, platformActivity, jobHealth };
