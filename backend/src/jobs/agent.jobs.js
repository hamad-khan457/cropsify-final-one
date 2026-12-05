/**
 * The scheduled farm agents (migration 064). Agent 1, disease response, is not
 * here: it runs the moment a scan is saved (scan.service → agents.disease).
 *
 * Each takes injectable options (`parcelIds`, loaders) so the tests drive it
 * without timers, the network, or other farms in the shared database.
 */
const { runIrrigationAgent } = require('../modules/agents/agents.irrigation');
const { runDiseaseWatch } = require('../modules/agents/agents.watch');
const { verifySatelliteRecoveries } = require('../modules/agents/agents.verify');

const { dailyReview } = require('../modules/agents/agents.triggers');
const { processNext } = require('../modules/agents/agents.queue');

/** How long one tick of process_agent_runs keeps taking runs (the job wakes every minute). */
const RUN_BUDGET_MS = 45 * 1000;

/**
 * The AI farm agent's queue: due runs one after another, until the queue is
 * empty or the tick's budget is spent. One at a time keeps within the model's
 * rate limits; what is left waits for the next minute.
 */
async function processAgentRuns({ step, parcelIds = null, budgetMs = RUN_BUDGET_MS } = {}) {
  const started = Date.now();
  const result = { ran: 0, done: 0, failed: 0, skipped: 0, retrying: 0 };
  while (Date.now() - started < budgetMs) {
    const out = await processNext({ step, parcelIds });
    if (!out) break;
    result.ran += 1;
    if (out.status in result) result[out.status] += 1;
  }
  return result;
}

module.exports = {
  runIrrigationAgent, runDiseaseWatch, verifySatelliteRecoveries,
  aiAgentDailyReview: dailyReview, processAgentRuns,
};
