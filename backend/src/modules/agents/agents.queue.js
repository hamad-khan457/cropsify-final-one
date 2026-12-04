/**
 * The AI farm agent's run queue (docs/AGENT-PLAN.md section 1).
 *
 *   trigger({ parcelId, type, reason, values, key, simulated, requestedBy })
 *     queues one run for one parcel. The same trigger for the same parcel on the
 *     same Pakistan day queues once (agent_run_keys); triggers for a parcel whose
 *     run is still waiting from the last hour join that run. An event run waits
 *     a few minutes so triggers from one job tick merge; Run now and simulate go
 *     at once. Returns { runId, merged } or null (switched off, already queued).
 *
 *   processNext({ step, parcelIds }) runs the oldest due run to its end, one at
 *     a time, so the hooks never slow their own jobs and the model's rate limits
 *     are respected.
 */
const crypto = require('crypto');
const repo = require('./agents.repository');
const settings = require('../settings/settings.service');
const { karachiDate } = require('../weather/weather.service');

const TRIGGERS = ['daily_review', 'stage_change', 'weather_alert', 'heavy_rain', 'satellite_stress',
  'task_overdue', 'budget_threshold', 'manual'];
const EVENT_DELAY_MINUTES = 5;
const MERGE_MINUTES = 60;
const MANUAL_BUCKET_MINUTES = 10;

function runKey({ parcelId, type, key, simulated, now }) {
  if (simulated) return `${parcelId}:sim:${crypto.randomUUID()}`;
  if (type === 'manual') {
    return `${parcelId}:manual:${Math.floor(now.getTime() / (MANUAL_BUCKET_MINUTES * 60 * 1000))}`;
  }
  return `${parcelId}:${type}:${key ? `${key}:` : ''}${karachiDate(now)}`;
}

async function trigger({ parcelId, type, reason, values = {}, key = null, simulated = false,
                         requestedBy = null, now = new Date() }) {
  if (!TRIGGERS.includes(type)) throw new Error(`unknown agent trigger ${type}`);
  if (!(await settings.get('ai_agent_enabled'))) return null;
  const immediate = simulated || type === 'manual';
  return repo.enqueueRun({
    parcelId,
    runKey: runKey({ parcelId, type, key, simulated, now }),
    trigger: { type, reason: String(reason).slice(0, 480), values, at: now.toISOString(),
               ...(simulated ? { simulated: true } : {}) },
    simulated,
    requestedBy,
    delayMinutes: immediate ? 0 : EVENT_DELAY_MINUTES,
    mergeMinutes: MERGE_MINUTES,
  });
}

/**
 * Settle expired approvals, then run the oldest due run, if any.
 * @returns {Promise<{ runId, status } | null>}
 */
async function processNext({ step, parcelIds = null, now } = {}) {
  await repo.expireApprovals();
  const run = await repo.claimNextRun({ parcelIds });
  if (!run) return null;
  const { runAgent } = require('./agents.llm');
  const out = await runAgent(run, { ...(step ? { step } : {}), ...(now ? { now } : {}) });
  return { runId: run.id, ...out };
}

module.exports = { trigger, processNext, runKey, TRIGGERS, EVENT_DELAY_MINUTES, MERGE_MINUTES, MANUAL_BUCKET_MINUTES };
