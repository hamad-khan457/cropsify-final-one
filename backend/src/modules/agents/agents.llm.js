/**
 * The AI farm agent's run loop (docs/AGENT-IMPLEMENTATION.md section 2).
 *
 * One run, one parcel: the facts (parcel, today, the policy) and the triggers go
 * to the assistant service's POST /agent/step; it answers with tool calls or a
 * summary. Read calls are answered from the parcel's data, write calls go
 * through the policy (agents.actions.propose). At most MAX_ROUNDS rounds; the
 * last one lets no tool be called, so the model must write its summary. Every
 * model round and tool call is recorded in agent_steps as it happens.
 *
 * If the service or its model is unavailable the run fails and nothing else
 * changes: the rule agents keep working without it.
 */
const repo = require('./agents.repository');
const tools = require('./agents.tools');
const actions = require('./agents.actions');
const policy = require('./agents.policy');
const { Refs } = require('./agents.refs');
const settings = require('../settings/settings.service');
const weatherService = require('../weather/weather.service');
const { managersOfParcel } = require('../parcels/parcel.access');
const { assistantRequest } = require('../../utils/assistant.client');

const MAX_ROUNDS = 4;
const MAX_ATTEMPTS = 3;               // a run the model could not answer is tried again, later
const RETRY_MINUTES = 10;             // after 10, then 20 minutes
const MAX_RESULT_CHARS = 3900;       // the service takes 4,000 per tool result
// A test model behind the service's bridge (LLM_PROVIDER=bridge) answers slower: AGENT_STEP_TIMEOUT_MS.
const STEP_TIMEOUT_MS = Number(process.env.AGENT_STEP_TIMEOUT_MS) || 60 * 1000;
const WEEKDAY = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const DAY_NAME = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

const weekday = (date, names = WEEKDAY) => names[new Date(`${date}T00:00:00Z`).getUTCDay()];

/** The default step: one round at the assistant service. Tests pass their own. */
async function serviceStep(body) {
  return assistantRequest('POST', '/agent/step', { body, timeoutMs: STEP_TIMEOUT_MS });
}

/**
 * A tool result that fits the service's limit: long text fields go first, then
 * history, then the tail of long lists (with a note saying how many were cut).
 */
function fit(result) {
  let text = JSON.stringify(result);
  if (text.length <= MAX_RESULT_CHARS) return text;
  const copy = JSON.parse(text);
  const lists = Object.keys(copy).filter((k) => Array.isArray(copy[k]));
  for (const drop of [['instructions', 'detail', 'guide_steps'], ['history']]) {
    for (const k of lists) copy[k] = copy[k].map((item) => (item && typeof item === 'object'
      ? Object.fromEntries(Object.entries(item).filter(([key]) => !drop.includes(key))) : item));
    text = JSON.stringify(copy);
    if (text.length <= MAX_RESULT_CHARS) return text;
  }
  while (text.length > MAX_RESULT_CHARS) {
    const longest = lists.sort((a, b) => copy[b].length - copy[a].length)[0];
    if (!longest || copy[longest].length <= 1) return text.slice(0, MAX_RESULT_CHARS);
    const keep = Math.ceil(copy[longest].length / 2);
    copy[`${longest}_cut`] = (copy[`${longest}_cut`] || 0) + copy[longest].length - keep;
    copy[longest] = copy[longest].slice(0, keep);
    text = JSON.stringify(copy);
  }
  return text;
}

/** The facts stated up front: no id, name or phone, only references. */
async function factsFor(ctx) {
  const plan = await weatherService.cropStageOn(ctx.parcel.id, ctx.today);
  const p = ctx.parcel;
  const next = Array.from({ length: 7 }, (_, i) => weatherService.addDays(ctx.today, i + 1))
    .map((d) => `${weekday(d)} ${d}`).join(', ');
  const managers = ctx.managers.map((id) => ctx.refs.ref('user', id));
  return [
    `Parcel ${ctx.refs.ref('parcel', p.id)}: ${plan ? plan.cropName : 'no crop season running'}, `
      + `${p.area_acres != null ? Number(p.area_acres).toFixed(2) : '?'} acres, irrigation ${p.irrigation || 'unknown'}, `
      + `soil ${p.soil_type || 'unknown'}.`,
    managers.length ? `Manager: ${managers.join(', ')} (tasks go to ${managers[0]}).` : 'No manager is assigned to this parcel.',
    `Today: ${weekday(ctx.today, DAY_NAME)} ${ctx.today} (Pakistan time). Next days: ${next}.`,
    policy.summary({ maxActions: ctx.maxActions, maxNotifications: ctx.maxNotifications }),
  ];
}

const addTokens = (a, b) => (a == null && b == null ? null : (a || 0) + (b || 0));

/**
 * Run one claimed run to its end. Never throws: a failure is recorded on the run.
 * @param {object} run  a row from repo.claimNextRun
 * @param {{ step?: Function, now?: Date }} [options]
 */
async function runAgent(run, { step = serviceStep, now = new Date() } = {}) {
  const totals = { rounds: 0, model: null, promptVersion: null, promptTokens: null, completionTokens: null, latencyMs: 0 };
  let seq = await repo.lastStepSeq(run.id);
  const record = (s) => repo.insertStep({ runId: run.id, seq: (seq += 1), ...s })
    .catch((err) => console.error('[ai-agent] could not record a step', err.message));

  if (!(await settings.get('ai_agent_enabled'))) {
    await repo.finishRun(run.id, { status: 'skipped', error: 'the AI farm agent is switched off' });
    return { status: 'skipped' };
  }
  const parcel = await repo.agentParcel(run.parcel_id);
  if (!parcel || !parcel.is_active) {
    await repo.finishRun(run.id, { status: 'skipped', error: 'the parcel is not active' });
    return { status: 'skipped' };
  }

  const live = Boolean(await settings.get('ai_agent_live'));
  const ctx = {
    run, parcel, now, live,
    refs: new Refs(),
    today: weatherService.karachiDate(now),
    cache: new Map(),
    managers: await managersOfParcel(parcel.id),
    maxActions: await settings.get('ai_agent_max_actions'),
    maxNotifications: await settings.get('ai_agent_max_notifications'),
    actionsSoFar: 0,
  };
  ctx.propose = (action) => { ctx.proposed = true; return actions.propose(ctx, action); };

  const triggers = (run.triggers || []).map((t) => ({ type: t.type, reason: t.reason, at: t.at || null }));
  const specs = tools.specs();
  const transcript = [];
  let summary = null;

  try {
    const context = await factsFor(ctx);
    for (let round = 1; round <= MAX_ROUNDS; round += 1) {
      const final = round === MAX_ROUNDS;
      const started = Date.now();
      const res = await step({ triggers, lang: parcel.owner_lang === 'ur' ? 'ur' : 'en', context, tools: specs,
                               transcript, final });
      totals.rounds = round;
      totals.model = res.model || totals.model;
      totals.promptVersion = res.prompt_version || totals.promptVersion;
      totals.promptTokens = addTokens(totals.promptTokens, res.usage?.prompt);
      totals.completionTokens = addTokens(totals.completionTokens, res.usage?.completion);
      totals.latencyMs += res.latency_ms ?? (Date.now() - started);
      await record({
        kind: 'model', arguments: { round, final },
        result: { type: res.type, calls: (res.calls || []).map((c) => ({ name: c.name, arguments: c.arguments })),
                  summary: res.summary || null, removed: res.removed || [], dropped: res.dropped || [],
                  unbacked: res.unbacked || [],
                  repaired: Boolean(res.repaired), model: res.model || null },
        ok: true, latencyMs: Date.now() - started,
      });

      if (res.type === 'done' || !(res.calls || []).length) {
        summary = res.summary || null;
        break;
      }
      transcript.push({ role: 'assistant', tool_calls: res.calls });
      for (const call of res.calls) {
        const result = await callTool(ctx, call, record);
        transcript.push({ role: 'tool', tool_call_id: call.id, name: call.name, content: fit(result) });
      }
    }
    await repo.finishRun(run.id, { status: 'done', mode: live ? 'live' : 'shadow', summary, ...totals });
    return { status: 'done', summary };
  } catch (err) {
    const message = err.details?.code ? `${err.details.code}: ${err.message}` : err.message;
    // The model was unavailable (rate limit, provider or service down) before anything was
    // proposed: try the whole run again later. Once something was proposed it is not retried,
    // so a retry can never move a task twice.
    const attempt = run.attempts || 1;
    if (isTransient(err) && !ctx.proposed && attempt < MAX_ATTEMPTS) {
      const delay = RETRY_MINUTES * attempt;
      console.warn('[ai-agent] run', run.id, 'will be retried in', delay, 'min:', message);
      await repo.requeueRun(run.id, delay,
        `${String(message).slice(0, 300)} (attempt ${attempt} of ${MAX_ATTEMPTS}; tried again in ${delay} min)`);
      return { status: 'retrying', error: message };
    }
    console.error('[ai-agent] run failed', run.id, message);
    await repo.finishRun(run.id, { status: 'failed', mode: live ? 'live' : 'shadow', error: String(message).slice(0, 500),
                                   summary, ...totals });
    return { status: 'failed', error: message };
  }
}

/** The model or the service could not answer: worth another try later. A bad tool call is not. */
const isTransient = (err) => err.code === 'LLM_FAILED' || err.statusCode === 503;

async function callTool(ctx, call, record) {
  const tool = tools.BY_NAME.get(call.name);
  const started = Date.now();
  let result;
  let ok = true;
  let error = null;
  try {
    if (!tool) throw new tools.ToolInputError(`there is no tool "${call.name}"`);
    const input = await tool.parse(call.arguments || {}, ctx);
    result = await tool.run(ctx, input);
  } catch (err) {
    ok = false;
    if (err instanceof tools.ToolInputError) {
      result = { status: 'invalid', why: err.message };
      error = err.message;
    } else {
      console.error('[ai-agent] tool failed', call.name, err.message);
      result = { status: 'error', why: 'the tool failed; carry on without it' };
      error = String(err.message).slice(0, 300);
    }
  }
  await record({ kind: 'tool', tool: call.name, arguments: call.arguments || {}, result, ok, error,
                 latencyMs: Date.now() - started });
  return result;
}

module.exports = { runAgent, serviceStep, fit, factsFor, isTransient, MAX_ROUNDS, MAX_ATTEMPTS, RETRY_MINUTES };
