/**
 * The AI farm agent's endpoints (docs/AGENT-IMPLEMENTATION.md section 3.2):
 * "Run agent now", the Agent inbox with its approvals, and the admin's runs
 * page with "simulate trigger". Rules and access here; SQL in the repository.
 */
const repo = require('./agents.repository');
const queue = require('./agents.queue');
const actions = require('./agents.actions');
const settings = require('../settings/settings.service');
const { assertParcelAccess } = require('../parcels/parcel.access');

function httpError(statusCode, message, code, field) {
  return Object.assign(new Error(message), {
    statusCode, details: { code }, ...(field ? { errors: [{ field, message }] } : {}),
  });
}

async function assertEnabled() {
  if (!(await settings.get('ai_agent_enabled'))) {
    throw httpError(409, 'The AI farm agent is switched off. An admin can turn it on in Settings → Agents.',
      'AGENT_OFF');
  }
}

/** "Run agent now": the landowner or a manager with write access, once in ten minutes per parcel. */
async function runNow(userId, parcelId) {
  await assertParcelAccess(userId, parcelId, 'write');
  await assertEnabled();
  const queued = await queue.trigger({
    parcelId, type: 'manual', reason: 'the landowner or manager asked for a check now', requestedBy: userId,
  });
  if (!queued) {
    throw httpError(429, `The agent was asked to check this parcel in the last ${queue.MANUAL_BUCKET_MINUTES} minutes. `
      + 'Its findings will appear in the Agent inbox.', 'AGENT_RECENTLY_RUN', 'parcelId');
  }
  return { runId: queued.runId, live: Boolean(await settings.get('ai_agent_live')) };
}

const inbox = (userId, filters) => actions.inbox(userId, filters);
const approve = (userId, id) => actions.approve(userId, id);
const reject = (userId, id, body) => actions.reject(userId, id, body);

// ---------------------------------------------------------------------------
// Admin
// ---------------------------------------------------------------------------

function presentRun(r) {
  return {
    id: r.id,
    parcelId: r.parcel_id,
    parcelName: r.parcel_name,
    triggers: r.triggers,
    mode: r.mode,
    simulated: r.simulated,
    status: r.status,
    summary: r.summary,
    error: r.error,
    rounds: r.rounds,
    model: r.model,
    promptVersion: r.prompt_version,
    promptTokens: r.prompt_tokens,
    completionTokens: r.completion_tokens,
    latencyMs: r.latency_ms,
    createdAt: r.created_at,
    startedAt: r.started_at,
    finishedAt: r.finished_at,
    ...(r.auto_count !== undefined ? {
      actions: { auto: r.auto_count, approval: r.approval_count, refused: r.refused_count } } : {}),
  };
}

async function listRuns({ parcelId, status, limit = 50, offset = 0 } = {}) {
  const runs = await repo.listRuns({ parcelId: parcelId || null, status: status || null,
                                     limit: Number(limit), offset: Number(offset) });
  return { runs: runs.map(presentRun), enabled: await settings.get('ai_agent_enabled'),
           live: await settings.get('ai_agent_live') };
}

async function getRun(id) {
  const run = await repo.findRun(id);
  if (!run) throw httpError(404, 'Agent run not found', 'NOT_FOUND', 'id');
  return {
    ...presentRun(run),
    steps: run.steps.map((s) => ({ seq: s.seq, kind: s.kind, tool: s.tool, arguments: s.arguments, result: s.result,
                                   ok: s.ok, error: s.error, latencyMs: s.latency_ms, createdAt: s.created_at })),
    actions: run.actions.map((a) => ({
      id: a.id, kind: a.kind, category: a.category, summary: actions.describe(a.kind, a.payload, a.payload?.task_title),
      reason: a.reason, textEn: a.text_en, textUr: a.text_ur, verdict: a.verdict, why: a.why, status: a.status,
      error: a.error, taskId: a.task_id, expiresAt: a.expires_at, decidedAt: a.decided_at, createdAt: a.created_at })),
  };
}

/** What each simulated trigger says, from the values an admin typed (the demo: "18 mm on North field"). */
function simulatedReason(trigger, v = {}) {
  switch (trigger) {
    case 'heavy_rain': return `rain ${v.rain_mm ?? 18} mm recorded yesterday; the threshold is ${v.threshold_mm ?? 10} mm`;
    case 'weather_alert': return `${v.severity || 'warning'} ${String(v.event || 'heatwave').replace('_', ' ')} alert `
      + `for ${v.date || 'tomorrow'}${v.max_c ? `: up to ${v.max_c} °C` : ''}`;
    case 'satellite_stress': return `a ${v.area_ha ?? 0.4} ha stressed patch, NDVI ${v.ndvi ?? 0.31}, likely `
      + `${v.cause || 'water stress'}`;
    case 'task_overdue': return `a task is ${v.days ?? 2} days overdue`;
    case 'budget_threshold': return `approved spending reached ${v.pct ?? 85}% of the season budget (alert at `
      + `${v.alert_pct ?? 80}%)`;
    case 'stage_change': return `the crop moved from ${v.from || 'development'} to ${v.to || 'mid-season'} today`;
    case 'daily_review': return 'the daily review';
    default: return 'an admin asked for a check now';
  }
}

async function simulate(adminId, { parcelId, trigger, values = {}, reason }) {
  await assertEnabled();
  const parcel = await repo.agentParcel(parcelId);
  if (!parcel) throw httpError(404, 'Parcel not found', 'NOT_FOUND', 'parcelId');
  const queued = await queue.trigger({
    parcelId, type: trigger, reason: reason || simulatedReason(trigger, values), values,
    simulated: true, requestedBy: adminId,
  });
  return { runId: queued.runId, live: Boolean(await settings.get('ai_agent_live')) };
}

module.exports = { runNow, inbox, approve, reject, listRuns, getRun, simulate, simulatedReason };
