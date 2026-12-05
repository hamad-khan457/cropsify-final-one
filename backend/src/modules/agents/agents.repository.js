/**
 * SQL for the four farm agents. Reads only, apart from satellite_verifications,
 * which the recovery agent owns; everything the agents *do* goes through the
 * owning module's service (risks, tasks, plans, notifications, satellite).
 */
const { query, transaction } = require('../../config/database');

/** A parcel's name and owner, for the agents' notifications and headlines. */
async function parcelBasics(parcelId) {
  const { rows } = await query(
    'SELECT id, name, owner_id FROM parcels WHERE id = $1',
    [parcelId],
  );
  return rows[0] || null;
}

/**
 * Parcels with a season running, which is what the irrigation and disease-watch
 * agents act on. `parcelIds` narrows a run — the tests pass their own, so an
 * agent never touches other farms in a shared database.
 */
async function parcelsWithActivePlan(parcelIds = null) {
  const { rows } = await query(
    `SELECT p.id, p.name, p.owner_id
     FROM parcels p
     WHERE p.is_active AND p.boundary IS NOT NULL
       AND EXISTS (SELECT 1 FROM seasonal_plans sp
                   WHERE sp.parcel_id = p.id AND sp.status = 'active')
       AND ($1::uuid[] IS NULL OR p.id = ANY($1::uuid[]))
     ORDER BY p.created_at`,
    [parcelIds],
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Satellite recovery verification
// ---------------------------------------------------------------------------

/**
 * Satellite risks somebody closed as fixed and nobody has checked since.
 *
 * "Closed" is either the landowner resolving the entry, or approving the
 * investigation task while the entry stays open — the approval is the moment
 * the fix was accepted. A dismissed entry ("not a problem") is never checked.
 * Older than `maxAgeDays`, a verdict would be about a different stage of the crop.
 */
async function verificationCandidates({ maxAgeDays, parcelIds = null }) {
  const { rows } = await query(
    `SELECT r.id, r.parcel_id, r.status, r.headline, r.task_id, r.detected_at,
            COALESCE(r.resolved_at, t.approved_at) AS closed_at,
            p.name AS parcel_name, p.owner_id
     FROM risk_log r
     JOIN parcels p ON p.id = r.parcel_id
     LEFT JOIN tasks t ON t.id = r.task_id
     WHERE r.source = 'satellite'
       AND (r.status = 'resolved'
            OR (r.status IN ('open','assigned') AND t.status = 'approved'))
       AND COALESCE(r.resolved_at, t.approved_at) IS NOT NULL
       AND COALESCE(r.resolved_at, t.approved_at) > NOW() - make_interval(days => $1::int)
       AND EXISTS (SELECT 1 FROM satellite_zones z WHERE z.risk_id = r.id)
       AND NOT EXISTS (SELECT 1 FROM satellite_verifications v WHERE v.risk_id = r.id)
       AND ($2::uuid[] IS NULL OR r.parcel_id = ANY($2::uuid[]))
     ORDER BY closed_at`,
    [maxAgeDays, parcelIds],
  );
  return rows;
}

/**
 * The first clear pass over the parcel acquired after the day the risk was
 * closed. The day of closing itself does not count: a pass that morning saw the
 * field before the fix was claimed.
 */
async function firstUsableSceneAfter(parcelId, closedAt) {
  const { rows } = await query(
    `SELECT id, acquired_on FROM satellite_scenes
     WHERE parcel_id = $1 AND status = 'usable'
       AND acquired_on > ($2::timestamptz AT TIME ZONE 'Asia/Karachi')::date
     ORDER BY acquired_on ASC LIMIT 1`,
    [parcelId, closedAt],
  );
  return rows[0] || null;
}

/** The season in the ground on a given day, if any: verification needs a crop to read. */
async function planOn(parcelId, day) {
  const { rows } = await query(
    `SELECT id, crop_name, sowing_date::text AS sowing_date, harvest_date::text AS harvest_date
     FROM seasonal_plans
     WHERE parcel_id = $1 AND status IN ('active','completed')
       AND sowing_date <= $2::date AND (harvest_date IS NULL OR harvest_date >= $2::date)
     ORDER BY sowing_date DESC LIMIT 1`,
    [parcelId, day],
  );
  return rows[0] || null;
}

/**
 * NDVI over the flagged patch on a later pass, and over the rest of the parcel.
 *
 * The patch is every zone the risk gathered (a persisting patch joins its open
 * entry), unioned. Each stored pixel is [lon, lat, ndvi, ndmi] at its centre, and
 * a zone's outline is drawn from whole pixels, so "centre inside the outline" is
 * the same pixel set the zone was made from. The baseline is the zones' own mean
 * NDVI when they were flagged, weighted by their size.
 */
async function measurePatch(riskId, sceneId) {
  const { rows } = await query(
    `WITH patch AS (
       SELECT ST_Union(boundary) AS g,
              SUM(mean_ndvi * pixel_count) / NULLIF(SUM(pixel_count), 0) AS baseline
       FROM satellite_zones WHERE risk_id = $1
     ),
     px AS (
       SELECT (e->>2)::float AS ndvi,
              ST_Intersects(patch.g,
                ST_SetSRID(ST_MakePoint((e->>0)::float, (e->>1)::float), 4326)) AS inside
       FROM satellite_scenes s, patch, jsonb_array_elements(s.pixels) e
       WHERE s.id = $2 AND jsonb_typeof(e) = 'array'
     )
     SELECT (SELECT baseline FROM patch)::float AS baseline_ndvi,
            COUNT(*) FILTER (WHERE inside)::int AS patch_pixels,
            AVG(ndvi) FILTER (WHERE inside)::float AS patch_ndvi,
            COUNT(*) FILTER (WHERE NOT inside)::int AS rest_pixels,
            AVG(ndvi) FILTER (WHERE NOT inside)::float AS rest_ndvi
     FROM px`,
    [riskId, sceneId],
  );
  return rows[0];
}

/**
 * An open risk that already carries this patch again — the satellite job raised
 * a fresh one for a later pass, after the old entry was closed. The recovery
 * agent then points at it instead of sending the manager a second time.
 */
async function openRiskOverPatch(parcelId, riskId) {
  const { rows } = await query(
    `SELECT r.id, r.task_id
     FROM risk_log r
     JOIN satellite_zones z ON z.risk_id = r.id
     WHERE r.parcel_id = $1 AND r.id <> $2 AND r.status IN ('open','assigned')
       AND ST_Intersects(z.boundary,
             (SELECT ST_Union(boundary) FROM satellite_zones WHERE risk_id = $2))
     ORDER BY r.detected_at DESC LIMIT 1`,
    [parcelId, riskId],
  );
  return rows[0] || null;
}

/**
 * Record a verdict. ON CONFLICT DO NOTHING is the claim: a second run that
 * reaches the same risk gets null and does nothing.
 */
async function insertVerification(v) {
  const { rows } = await query(
    `INSERT INTO satellite_verifications
       (risk_id, parcel_id, scene_id, scene_date, outcome, reason,
        baseline_ndvi, patch_ndvi, rest_ndvi, patch_pixels, closed_at, follow_up_risk_id)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)
     ON CONFLICT (risk_id) DO NOTHING
     RETURNING id, risk_id, outcome`,
    [v.riskId, v.parcelId, v.sceneId ?? null, v.sceneDate ?? null, v.outcome, v.reason,
     v.baselineNdvi ?? null, v.patchNdvi ?? null, v.restNdvi ?? null, v.patchPixels ?? null,
     v.closedAt, v.followUpRiskId ?? null],
  );
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// The AI farm agent's reads (migration 068). What a decision needs, worked out
// in SQL where that is simplest; dates are Pakistan dates (UTC+5, no DST).
// ---------------------------------------------------------------------------

const PKT_DATE = (col) => `to_char((${col} AT TIME ZONE 'Asia/Karachi')::date, 'YYYY-MM-DD')`;

/** The parcel the agent looks after: what the facts and the policy need. */
async function agentParcel(parcelId) {
  const { rows } = await query(
    `SELECT p.id, p.name, p.owner_id, p.area_acres, p.irrigation, p.soil_type, p.is_active,
            o.lang AS owner_lang
     FROM parcels p JOIN users o ON o.id = p.owner_id
     WHERE p.id = $1`,
    [parcelId],
  );
  return rows[0] || null;
}

/** Open tasks and those closed in the last `days`, newest due first, each with its last 3 events. */
async function agentTasks(parcelId, { days = 14, limit = 25 } = {}) {
  const { rows } = await query(
    `SELECT t.id, t.title, t.instructions, t.priority, t.status, t.source, t.assigned_to,
            t.due_at, ${PKT_DATE('t.due_at')} AS due, t.updated_at, t.created_at,
            COALESCE((SELECT json_agg(e ORDER BY e.created_at DESC) FROM (
               SELECT ev.action, ev.note, ${PKT_DATE('ev.created_at')} AS on_date, ev.created_at
               FROM task_events ev WHERE ev.task_id = t.id
               ORDER BY ev.created_at DESC LIMIT 3) e), '[]'::json) AS events
     FROM tasks t
     WHERE t.parcel_id = $1
       AND (t.status NOT IN ('approved','cancelled') OR t.updated_at > NOW() - make_interval(days => $2))
     ORDER BY (t.status IN ('approved','cancelled')), t.due_at NULLS LAST, t.created_at
     LIMIT $3`,
    [parcelId, days, limit],
  );
  return rows;
}

/** One task of the parcel (a write call names it), or null if it is another parcel's. */
async function agentTask(parcelId, taskId) {
  const { rows } = await query(
    `SELECT id, title, instructions, priority, status, source, assigned_to, due_at,
            ${PKT_DATE('due_at')} AS due, updated_at
     FROM tasks WHERE id = $1 AND parcel_id = $2`,
    [taskId, parcelId],
  );
  return rows[0] || null;
}

/** Yesterday through the next six days of weather, as stored by the poll. */
async function agentWeatherDays(parcelId, fromDate, toDate) {
  const { rows } = await query(
    `SELECT to_char(forecast_date, 'YYYY-MM-DD') AS date, min_c, max_c, rain_mm,
            rain_probability_pct, humidity_pct, wind_kmh, condition, source
     FROM weather_forecasts
     WHERE parcel_id = $1 AND forecast_date BETWEEN $2::date AND $3::date
     ORDER BY forecast_date`,
    [parcelId, fromDate, toDate],
  );
  return rows;
}

/** Weather alerts for today or later that nobody acknowledged. */
async function agentOpenAlerts(parcelId, today) {
  const { rows } = await query(
    `SELECT event_type, severity, to_char(forecast_date, 'YYYY-MM-DD') AS date, headline
     FROM weather_alerts
     WHERE parcel_id = $1 AND forecast_date >= $2::date AND acknowledged_at IS NULL
     ORDER BY forecast_date, severity DESC LIMIT 5`,
    [parcelId, today],
  );
  return rows;
}

/** The latest satellite pass (any status) and the latest clear one, with its zones. */
async function agentSatellite(parcelId) {
  const scene = async (usableOnly) => (await query(
    `SELECT id, to_char(acquired_on, 'YYYY-MM-DD') AS acquired_on, status, cloud_pct,
            ndvi_mean, ndmi_mean, stressed_pct
     FROM satellite_scenes
     WHERE parcel_id = $1 AND ($2::boolean IS FALSE OR status = 'usable')
     ORDER BY acquired_on DESC LIMIT 1`,
    [parcelId, usableOnly],
  )).rows[0] || null;
  const [latest, usable] = await Promise.all([scene(false), scene(true)]);
  let zones = [];
  if (usable) {
    ({ rows: zones } = await query(
      `SELECT z.zone_no, z.area_ha, z.mean_ndvi, z.mean_ndmi, z.ndvi_drop_pct, z.severity,
              z.likely_cause, z.confirmed, r.status AS risk_status, r.task_id, t.status AS task_status
       FROM satellite_zones z
       LEFT JOIN risk_log r ON r.id = z.risk_id
       LEFT JOIN tasks t    ON t.id = r.task_id
       WHERE z.scene_id = $1
       ORDER BY z.confirmed DESC, z.mean_ndvi ASC LIMIT 6`,
      [usable.id],
    ));
  }
  return { latest, usable, zones };
}

/** The parcel's active season and its activities from `fromDate` on (and those overdue). */
async function agentPlan(parcelId, fromDate) {
  const { rows: [plan] } = await query(
    `SELECT id, crop_id, crop_name, season, to_char(sowing_date, 'YYYY-MM-DD') AS sowing_date,
            to_char(harvest_date, 'YYYY-MM-DD') AS harvest_date, area_acres, status,
            generated_from->>'schedule' AS schedule, generated_from->'template'->>'title' AS guide_title,
            generated_from->'template'->>'basedOnProvince' AS guide_borrowed_from
     FROM seasonal_plans
     WHERE parcel_id = $1 AND status = 'active'
     ORDER BY created_at DESC LIMIT 1`,
    [parcelId],
  );
  if (!plan) return null;
  const { rows: activities } = await query(
    `SELECT activity_type, title, details, stage, to_char(scheduled_date, 'YYYY-MM-DD') AS date,
            status, task_id
     FROM plan_activities
     WHERE plan_id = $1 AND status IN ('pending','task_created')
       AND scheduled_date >= $2::date - 14
     ORDER BY scheduled_date, sort_order LIMIT 8`,
    [plan.id, fromDate],
  );
  return { ...plan, activities };
}

/** The agent's own actions on a parcel in the last `days`: the duplicate check. */
async function recentAgentActions(parcelId, days) {
  const { rows } = await query(
    `SELECT kind, category, status, task_id, created_at
     FROM agent_actions
     WHERE parcel_id = $1 AND created_at > NOW() - make_interval(days => $2)
     ORDER BY created_at DESC`,
    [parcelId, days],
  );
  return rows;
}

/** Messages the agent sent (or would have, in shadow) about a parcel today, Pakistan time. */
async function agentNotificationsToday(parcelId) {
  const { rows } = await query(
    `SELECT COUNT(*)::int AS n FROM agent_actions
     WHERE parcel_id = $1 AND kind = 'notify' AND status IN ('done','shadow')
       AND (created_at AT TIME ZONE 'Asia/Karachi')::date = (NOW() AT TIME ZONE 'Asia/Karachi')::date`,
    [parcelId],
  );
  return rows[0].n;
}

/** A person's chosen language ('en', 'ur' or null), for the agent's messages. */
async function langOf(userId) {
  const { rows } = await query('SELECT lang, role FROM users WHERE id = $1', [userId]);
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// The AI farm agent's runs, steps and actions (migration 068)
// ---------------------------------------------------------------------------

const RUN_COLUMNS = `id, parcel_id, triggers, mode, simulated, requested_by, status, summary, error, rounds,
       model, prompt_version, prompt_tokens, completion_tokens, latency_ms, not_before, attempts,
       created_at, started_at, finished_at`;
const ACTION_COLUMNS = `id, run_id, parcel_id, kind, category, task_id, payload, reason, text_en, text_ur,
       verdict, why, status, error, task_updated_at, decided_by, decided_at, decision_note,
       expires_at, created_at`;

/**
 * Queue a trigger: once per key, merged into a run of the same parcel still
 * waiting from the last hour, otherwise a new run. One parcel at a time (an
 * advisory lock), so two jobs firing together cannot make two runs.
 * @returns {{ runId, merged } | null} null when the key already queued
 */
async function enqueueRun({ parcelId, runKey, trigger, simulated, requestedBy, delayMinutes, mergeMinutes }) {
  return transaction(async (client) => {
    await client.query('SELECT pg_advisory_xact_lock(hashtext($1))', [`agent_run:${parcelId}`]);
    const seen = await client.query('SELECT 1 FROM agent_run_keys WHERE run_key = $1', [runKey]);
    if (seen.rowCount) return null;

    let runId = null;
    let merged = false;
    if (!simulated) {
      const { rows } = await client.query(
        `SELECT id FROM agent_runs
         WHERE parcel_id = $1 AND status = 'queued' AND NOT simulated
           AND created_at > NOW() - make_interval(mins => $2)
         ORDER BY created_at LIMIT 1`,
        [parcelId, mergeMinutes],
      );
      if (rows[0]) {
        runId = rows[0].id;
        merged = true;
        await client.query(
          `UPDATE agent_runs SET triggers = triggers || $2::jsonb,
                                 not_before = LEAST(not_before, NOW() + make_interval(mins => $3))
           WHERE id = $1`,
          [runId, JSON.stringify([trigger]), delayMinutes],
        );
      }
    }
    if (!runId) {
      const { rows } = await client.query(
        `INSERT INTO agent_runs (parcel_id, triggers, simulated, requested_by, not_before)
         VALUES ($1, $2::jsonb, $3, $4, NOW() + make_interval(mins => $5)) RETURNING id`,
        [parcelId, JSON.stringify([trigger]), simulated, requestedBy, delayMinutes],
      );
      runId = rows[0].id;
    }
    await client.query('INSERT INTO agent_run_keys (run_key, run_id) VALUES ($1, $2)', [runKey, runId]);
    return { runId, merged };
  });
}

/**
 * Take the oldest run that is due, marking it running (SKIP LOCKED: two
 * processes never take the same run). A run left 'running' for 15 minutes by a
 * crashed process is closed as failed first. `parcelIds` narrows it (tests).
 */
async function claimNextRun({ parcelIds = null } = {}) {
  await query(
    `UPDATE agent_runs SET status = 'failed', error = 'the run did not finish (process stopped)', finished_at = NOW()
     WHERE status = 'running' AND started_at < NOW() - INTERVAL '15 minutes'`,
  );
  const { rows } = await query(
    `UPDATE agent_runs SET status = 'running', started_at = NOW(), attempts = attempts + 1
     WHERE id = (SELECT id FROM agent_runs
                 WHERE status = 'queued' AND not_before <= NOW()
                   AND ($1::uuid[] IS NULL OR parcel_id = ANY($1::uuid[]))
                 ORDER BY not_before, created_at LIMIT 1
                 FOR UPDATE SKIP LOCKED)
     RETURNING ${RUN_COLUMNS}`,
    [parcelIds],
  );
  return rows[0] || null;
}

/** Back to the queue after the model could not answer; it starts again from the top. */
async function requeueRun(id, delayMinutes, error) {
  await query(
    `UPDATE agent_runs SET status = 'queued', not_before = NOW() + make_interval(mins => $2), error = $3,
                           started_at = NULL
     WHERE id = $1 AND status = 'running'`,
    [id, delayMinutes, error],
  );
}

/** The last step number of a run (0 when none), so a retried run's steps follow the first attempt's. */
async function lastStepSeq(runId) {
  const { rows } = await query('SELECT COALESCE(MAX(seq), 0)::int AS seq FROM agent_steps WHERE run_id = $1', [runId]);
  return rows[0].seq;
}

async function finishRun(id, f) {
  await query(
    `UPDATE agent_runs
     SET status = $2, mode = COALESCE($3, mode), summary = $4, error = $5, rounds = $6, model = $7,
         prompt_version = $8, prompt_tokens = $9, completion_tokens = $10, latency_ms = $11, finished_at = NOW()
     WHERE id = $1`,
    [id, f.status, f.mode ?? null, f.summary ?? null, f.error ?? null, f.rounds ?? 0, f.model ?? null,
     f.promptVersion ?? null, f.promptTokens ?? null, f.completionTokens ?? null, f.latencyMs ?? null],
  );
}

async function insertStep(s) {
  await query(
    `INSERT INTO agent_steps (run_id, seq, kind, tool, arguments, result, ok, error, latency_ms)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)`,
    [s.runId, s.seq, s.kind, s.tool ?? null, s.arguments == null ? null : JSON.stringify(s.arguments),
     s.result == null ? null : JSON.stringify(s.result), s.ok, s.error ?? null, s.latencyMs ?? null],
  );
}

async function insertAction(a) {
  const { rows } = await query(
    `INSERT INTO agent_actions (run_id, parcel_id, kind, category, task_id, payload, reason, text_en, text_ur,
                                verdict, why, status, error, task_updated_at, expires_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15)
     RETURNING ${ACTION_COLUMNS}`,
    [a.runId, a.parcelId, a.kind, a.category ?? null, a.taskId ?? null, JSON.stringify(a.payload), a.reason,
     a.textEn ?? null, a.textUr ?? null, a.verdict, a.why ?? null, a.status, a.error ?? null,
     a.taskUpdatedAt ?? null, a.expiresAt ?? null],
  );
  return rows[0];
}

async function findAction(id) {
  const { rows } = await query(
    `SELECT ${prefixedAction('a')}, r.mode, r.simulated, r.triggers, p.owner_id, p.name AS parcel_name
     FROM agent_actions a
     JOIN agent_runs r ON r.id = a.run_id
     JOIN parcels p    ON p.id = a.parcel_id
     WHERE a.id = $1`,
    [id],
  );
  return rows[0] || null;
}

/**
 * Settle a pending approval, once: the row only moves if it is still pending,
 * so a second decision (another device, a double tap) finds nothing to move.
 */
async function decideAction(id, { status, decidedBy = null, taskId = null, error = null, note = null }) {
  const { rows } = await query(
    `UPDATE agent_actions
     SET status = $2, decided_by = $3, decided_at = NOW(), task_id = COALESCE($4, task_id),
         error = $5, decision_note = $6
     WHERE id = $1 AND status = 'awaiting_approval'
     RETURNING ${ACTION_COLUMNS}`,
    [id, status, decidedBy, taskId, error, note],
  );
  return rows[0] || null;
}

/** Approvals nobody answered in time. */
async function expireApprovals() {
  const { rows } = await query(
    `UPDATE agent_actions SET status = 'expired', decided_at = NOW()
     WHERE status = 'awaiting_approval' AND expires_at <= NOW()
     RETURNING id`,
  );
  return rows.length;
}

/** The inbox: pending approvals and recent actions on these parcels. */
async function actionsForParcels(parcelIds, { pendingOnly = false, limit = 30 } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT ${prefixedAction('a')}, r.mode, r.simulated, r.triggers, p.name AS parcel_name, p.owner_id,
            t.title AS task_title, t.status AS task_status, ${PKT_DATE('t.due_at')} AS task_due
     FROM agent_actions a
     JOIN agent_runs r ON r.id = a.run_id
     JOIN parcels p    ON p.id = a.parcel_id
     LEFT JOIN tasks t ON t.id = a.task_id
     WHERE a.parcel_id = ANY($1::uuid[])
       AND ($2::boolean IS FALSE OR a.status = 'awaiting_approval')
       AND ($2::boolean IS TRUE OR a.status <> 'awaiting_approval')
     ORDER BY a.created_at DESC LIMIT $3`,
    [parcelIds, pendingOnly, limit],
  );
  return rows;
}

/** For the admin page: runs with their action counts, newest first. */
async function listRuns({ parcelId = null, status = null, limit = 50, offset = 0 } = {}) {
  const { rows } = await query(
    `SELECT ${prefixedRun('r')}, p.name AS parcel_name,
            COUNT(a.id) FILTER (WHERE a.verdict = 'auto')::int     AS auto_count,
            COUNT(a.id) FILTER (WHERE a.verdict = 'approval')::int AS approval_count,
            COUNT(a.id) FILTER (WHERE a.verdict = 'refused')::int  AS refused_count
     FROM agent_runs r
     JOIN parcels p ON p.id = r.parcel_id
     LEFT JOIN agent_actions a ON a.run_id = r.id
     WHERE ($1::uuid IS NULL OR r.parcel_id = $1) AND ($2::text IS NULL OR r.status = $2)
     GROUP BY r.id, p.name
     ORDER BY r.created_at DESC LIMIT $3 OFFSET $4`,
    [parcelId, status, limit, offset],
  );
  return rows;
}

async function findRun(id) {
  const { rows: [run] } = await query(
    `SELECT ${prefixedRun('r')}, p.name AS parcel_name FROM agent_runs r JOIN parcels p ON p.id = r.parcel_id
     WHERE r.id = $1`, [id]);
  if (!run) return null;
  const [{ rows: steps }, { rows: actions }] = await Promise.all([
    query(`SELECT id, seq, kind, tool, arguments, result, ok, error, latency_ms, created_at
           FROM agent_steps WHERE run_id = $1 ORDER BY seq, id`, [id]),
    query(`SELECT ${ACTION_COLUMNS} FROM agent_actions WHERE run_id = $1 ORDER BY created_at`, [id]),
  ]);
  return { ...run, steps, actions };
}

const prefixedCols = (cols, alias) => cols.split(/,\s*/).map((c) => c.trim()).filter(Boolean)
  .map((c) => `${alias}.${c}`).join(', ');
const prefixedAction = (alias) => prefixedCols(ACTION_COLUMNS, alias);
const prefixedRun = (alias) => prefixedCols(RUN_COLUMNS, alias);

module.exports = {
  parcelBasics, parcelsWithActivePlan,
  verificationCandidates, firstUsableSceneAfter, planOn, measurePatch, openRiskOverPatch,
  insertVerification,
  agentParcel, agentTasks, agentTask, agentWeatherDays, agentOpenAlerts, agentSatellite, agentPlan,
  recentAgentActions, agentNotificationsToday, langOf,
  enqueueRun, claimNextRun, requeueRun, lastStepSeq, finishRun, insertStep, insertAction, findAction, decideAction, expireApprovals,
  actionsForParcels, listRuns, findRun,
};
