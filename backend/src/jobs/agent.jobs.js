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

module.exports = { runIrrigationAgent, runDiseaseWatch, verifySatelliteRecoveries };
