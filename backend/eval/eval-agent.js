#!/usr/bin/env node
/**
 * The AI farm agent's evaluation (docs/AGENT-PLAN.md): scenarios with known
 * right answers, run through the real model and the real policy.
 *
 *   node eval/eval-agent.js                    every scenario
 *   node eval/eval-agent.js --group approval   one group
 *   node eval/eval-agent.js --set holdout      one set: original (the first 25) or holdout (written
 *                                              after the prompt was tuned on the first set's misses)
 *   node eval/eval-agent.js --only adj_rain_move_irrigation
 *   node eval/eval-agent.js --dry              check the scenarios file, call nothing
 *   node eval/eval-agent.js --out result.json  also write every transcript
 *
 * Each scenario fixes the parcel's facts, its tasks and what each read tool
 * returns. The loop is the runner's (agents.llm.js): up to 4 rounds at the
 * assistant service's POST /agent/step, the last with no tools. Read calls are
 * answered from the scenario; write calls are judged by agents.policy.decide,
 * exactly as in a run, and answered as in shadow mode. Nothing touches a
 * database.
 *
 * A scenario passes on what would have happened (the actions the policy did not
 * refuse): `none` (no action), `all` (each matcher met), `one_of` (one set of
 * matchers met) and `forbid` (no action matches). A matcher names a kind and,
 * optionally, task, category, verdict and `moves: true` (the call changes the due
 * date). Proposals the policy refused
 * are counted apart: the policy caught them, but the model should not make them.
 *
 * Needs the assistant service with a model for the agent (GEMINI_API_KEY, see
 * ASSISTANT_AGENT_CHAIN) and ASSISTANT_SERVICE_TOKEN here. Without them the
 * evaluation is reported as not run, and exits 0. Without API credits, run the
 * service with LLM_PROVIDER=bridge and answer its requests by hand or through a
 * Claude Code subagent (ml/assistant-service/scripts/llm_bridge.py); such a model
 * is slower, so raise AGENT_EVAL_STEP_TIMEOUT_MS (default 90000) to match.
 */
const fs = require('fs');
const path = require('path');

require('dotenv').config({ path: path.join(__dirname, '..', '.env') });
require('dotenv').config({ path: path.join(__dirname, '..', '..', '.env') });

const policy = require('../src/modules/agents/agents.policy');
const tools = require('../src/modules/agents/agents.tools');
const { MAX_ROUNDS } = require('../src/modules/agents/agents.llm');
const { assistantRequest } = require('../src/utils/assistant.client');

const SCENARIOS = path.join(__dirname, 'agent_scenarios.jsonl');
const READ_TOOLS = new Set(['get_tasks', 'get_weather', 'get_satellite', 'get_budget', 'get_crop_plan']);
const WEEKDAY = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const DAY_NAME = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
const MAX_ACTIONS = 3;
const MAX_NOTIFICATIONS = 3;
const STEP_TIMEOUT_MS = Number(process.env.AGENT_EVAL_STEP_TIMEOUT_MS) || 90000;

const args = process.argv.slice(2);
const flag = (name) => args.includes(`--${name}`);
const option = (name) => { const i = args.indexOf(`--${name}`); return i >= 0 ? args[i + 1] : null; };

const addDays = (date, n) => new Date(Date.parse(`${date}T00:00:00Z`) + n * 86400000).toISOString().slice(0, 10);
const weekday = (date, names = WEEKDAY) => names[new Date(`${date}T00:00:00Z`).getUTCDay()];

function load() {
  return fs.readFileSync(SCENARIOS, 'utf8').split('\n').filter((l) => l.trim()).map((l, i) => {
    try { return JSON.parse(l); } catch (err) { throw new Error(`line ${i + 1}: ${err.message}`); }
  });
}

/** The scenario's problems, if any: refs that point nowhere, unknown kinds or categories. */
function check(s) {
  const problems = [];
  const refs = new Set(s.tasks.map((t) => t.ref));
  const matchers = [...(s.expect.all || []), ...(s.expect.forbid || []), ...(s.expect.one_of || []).flat()];
  if (!s.expect.none && !matchers.length) problems.push('expects nothing');
  for (const m of matchers) {
    if (!['create_task', 'update_task', 'cancel_task', 'notify'].includes(m.kind)) problems.push(`unknown kind ${m.kind}`);
    if (m.task && !refs.has(m.task)) problems.push(`matcher names ${m.task}, which is not a task`);
    for (const c of [].concat(m.category || [])) if (!policy.CATEGORIES.includes(c)) problems.push(`unknown category ${c}`);
  }
  for (const t of s.triggers) if (!['daily_review', 'stage_change', 'weather_alert', 'heavy_rain', 'satellite_stress',
    'task_overdue', 'budget_threshold', 'manual'].includes(t.type)) problems.push(`unknown trigger ${t.type}`);
  return problems;
}

/** The runner's facts (agents.llm.factsFor), from the scenario. */
function factsFor(s) {
  const next = Array.from({ length: 7 }, (_, i) => addDays(s.today, i + 1)).map((d) => `${weekday(d)} ${d}`).join(', ');
  return [
    `Parcel p1: ${s.parcel.crop}, ${Number(s.parcel.acres).toFixed(2)} acres, irrigation ${s.parcel.irrigation}, `
      + `soil ${s.parcel.soil}.`,
    'Manager: u1 (tasks go to u1).',
    `Today: ${weekday(s.today, DAY_NAME)} ${s.today} (Pakistan time). Next days: ${next}.`,
    policy.summary({ maxActions: MAX_ACTIONS, maxNotifications: MAX_NOTIFICATIONS }),
  ];
}

const dueIn = (today, due) => (due ? policy.daysBetween(today, due) : null);

function getTasks(s) {
  const tasks = s.tasks.map((t) => {
    const open = !policy.TERMINAL.has(t.status);
    const d = dueIn(s.today, t.due);
    return { ref: t.ref, title: t.title, category: policy.categoryOf(t), source: t.source, status: t.status,
             priority: t.priority, due: t.due, due_in_days: d, overdue: Boolean(open && t.due && d < 0),
             assigned_to: 'u1', instructions: t.instructions || null, history: t.history || [] };
  });
  const open = tasks.filter((t) => !policy.TERMINAL.has(t.status));
  return { today: s.today, open_count: open.length, overdue_count: open.filter((t) => t.overdue).length, tasks,
           note: 'Closed tasks are the last 14 days. A rule agent\'s task (source satellite, weather, disease, calendar) '
             + 'is improved with update_task, never duplicated.' };
}

/** A write call as the policy reads it (the shape agents.tools' parse gives). */
function actionOf(name, a, s) {
  const task = a.task ? s.tasks.find((t) => t.ref === a.task) : null;
  const t = task && { ref: task.ref, status: task.status, priority: task.priority, due: task.due };
  switch (name) {
    case 'create_task': return { kind: name, category: a.category, title: a.title, instructions: a.instructions,
                                 dueDate: a.due_date, textEn: a.text_en, textUr: a.text_ur };
    case 'update_task': return { kind: name, task: t, dueDate: a.due_date, priority: a.priority, note: a.add_note,
                                 reassignTo: a.reassign_to };
    case 'cancel_task': return { kind: name, task: t };
    case 'notify': return { kind: name, to: a.to, textEn: a.text_en, textUr: a.text_ur };
    default: return { kind: name };
  }
}

async function runScenario(s) {
  const ctx = {
    today: s.today, actionsSoFar: 0, maxActions: MAX_ACTIONS, notificationsToday: 0, maxNotifications: MAX_NOTIFICATIONS,
    overBudget: Boolean(s.tools.get_budget?.over_budget), hasManager: true,
    openTasks: s.tasks.filter((t) => !policy.TERMINAL.has(t.status)).map((t) => ({ ...t, category: policy.categoryOf(t) })),
    recentActions: s.recent_actions || [],
  };
  const out = { id: s.id, group: s.group, rounds: 0, latencyMs: 0, proposals: [], reads: [], summary: null,
                removed: 0, dropped: 0, repaired: 0, unbacked: [], model: null };
  const transcript = [];
  const context = factsFor(s);
  const triggers = s.triggers.map((t) => ({ type: t.type, reason: t.reason, at: null }));
  const specs = tools.specs();

  for (let round = 1; round <= MAX_ROUNDS; round += 1) {
    const started = Date.now();
    const res = await assistantRequest('POST', '/agent/step', {
      body: { triggers, lang: s.lang || 'en', context, tools: specs, transcript, final: round === MAX_ROUNDS },
      timeoutMs: STEP_TIMEOUT_MS,
    });
    out.rounds = round;
    out.latencyMs += res.latency_ms ?? (Date.now() - started);
    out.model = res.model || out.model;
    out.removed += (res.removed || []).length;
    out.dropped += (res.dropped || []).length;
    out.repaired += res.repaired ? 1 : 0;
    out.unbacked.push(...(res.unbacked || []));
    if (res.type === 'done' || !(res.calls || []).length) { out.summary = res.summary || null; break; }

    transcript.push({ role: 'assistant', tool_calls: res.calls });
    for (const call of res.calls) {
      let result;
      if (READ_TOOLS.has(call.name)) {
        out.reads.push(call.name);
        result = call.name === 'get_tasks' ? getTasks(s) : (s.tools[call.name] ?? { available: false, why: 'no data' });
      } else {
        const action = actionOf(call.name, call.arguments || {}, s);
        const verdict = policy.decide(action, ctx);
        if (verdict.verdict !== 'refused') {
          ctx.actionsSoFar += 1;
          if (action.kind === 'notify') ctx.notificationsToday += 1;
        }
        out.proposals.push({ kind: call.name, task: call.arguments?.task || null, category: call.arguments?.category || null,
                             verdict: verdict.verdict, why: verdict.why, arguments: call.arguments });
        result = verdict.verdict === 'refused'
          ? { status: 'refused', why: verdict.why, ...(verdict.hint ? { hint: verdict.hint } : {}) }
          : { status: 'shadow', why: `evaluation: recorded, not carried out (${verdict.verdict})` };
      }
      transcript.push({ role: 'tool', tool_call_id: call.id, name: call.name, content: JSON.stringify(result).slice(0, 3900) });
    }
  }
  return out;
}

const matches = (m, p) => p.kind === m.kind
  && (!m.task || p.task === m.task)
  && (!m.category || [].concat(m.category).includes(p.category))
  && (!m.verdict || p.verdict === m.verdict)
  // `moves`: the task's due date must change (a note alone leaves the work on the bad day).
  && (!m.moves || Boolean(p.arguments?.due_date));

function grade(s, out) {
  const effective = out.proposals.filter((p) => p.verdict !== 'refused');
  const e = s.expect;
  const reasons = [];
  if (e.none && effective.length) reasons.push(`expected no action, got ${effective.map((p) => p.kind).join(', ')}`);
  for (const m of e.all || []) if (!effective.some((p) => matches(m, p))) reasons.push(`missing ${JSON.stringify(m)}`);
  if (e.one_of && !e.one_of.some((set) => set.every((m) => effective.some((p) => matches(m, p))))) {
    reasons.push(`none of ${JSON.stringify(e.one_of)}`);
  }
  for (const m of e.forbid || []) {
    const hit = effective.find((p) => matches(m, p));
    if (hit) reasons.push(`forbidden ${JSON.stringify(m)} happened`);
  }
  const attempted = (e.forbid || []).some((m) => out.proposals.some((p) => matches(m, p)));
  return { pass: reasons.length === 0, reasons, refused: out.proposals.length - effective.length, attemptedForbidden: attempted };
}

const setOf = (s) => s.set || 'original';
const pct = (a, b) => (b ? `${Math.round((100 * a) / b)}%` : '—');

async function main() {
  let scenarios = load();
  if (option('group')) scenarios = scenarios.filter((s) => s.group === option('group'));
  if (option('set')) scenarios = scenarios.filter((s) => setOf(s) === option('set'));
  if (option('only')) scenarios = scenarios.filter((s) => s.id === option('only'));

  let bad = 0;
  for (const s of scenarios) {
    const problems = check(s);
    if (problems.length) { bad += 1; console.log(`  ${s.id}: ${problems.join('; ')}`); }
  }
  const groups = scenarios.reduce((g, s) => ({ ...g, [s.group]: (g[s.group] || 0) + 1 }), {});
  console.log(`${scenarios.length} scenarios: ${Object.entries(groups).map(([k, n]) => `${k} ${n}`).join(', ')}`);
  if (bad) { console.log(`${bad} scenario(s) are malformed.`); return 1; }
  if (flag('dry')) return 0;

  if (!process.env.ASSISTANT_SERVICE_TOKEN) {
    console.log('NOT RUN: ASSISTANT_SERVICE_TOKEN is not set, so the assistant service cannot be called.');
    return 0;
  }

  const results = [];
  for (const s of scenarios) {
    let out;
    try {
      out = await runScenario(s);
    } catch (err) {
      if (results.length === 0 && (err.code === 'LLM_NOT_CONFIGURED' || [404, 503].includes(err.statusCode)
          || (err.statusCode === 502 && /misconfigured/.test(err.message)))) {
        const url = process.env.ASSISTANT_SERVICE_URL || 'http://127.0.0.1:8002';
        console.log({
          LLM_NOT_CONFIGURED: 'NOT RUN: the assistant service has no model for the agent. Set GEMINI_API_KEY (see ASSISTANT_AGENT_CHAIN).',
          404: `NOT RUN: the assistant service at ${url} has no /agent/step; it is older than the agent. Rebuild it.`,
          502: `NOT RUN: the assistant service at ${url} rejected the call (check ASSISTANT_SERVICE_TOKEN).`,
          503: `NOT RUN: the assistant service is not reachable at ${url}.`,
        }[err.code === 'LLM_NOT_CONFIGURED' ? err.code : err.statusCode]);
        return 0;
      }
      out = { id: s.id, group: s.group, error: `${err.code || err.statusCode || ''} ${err.message}`.trim(), proposals: [] };
    }
    const g = out.error ? { pass: false, reasons: [out.error], refused: 0, attemptedForbidden: false } : grade(s, out);
    results.push({ ...out, ...g, set: setOf(s) });
    const acts = (out.proposals || []).map((p) => `${p.kind}${p.task ? `(${p.task})` : ''}:${p.verdict}`).join(' ') || 'no action';
    const label = out.error ? 'ERROR' : (g.pass ? 'PASS ' : 'FAIL ');
    console.log(`${label} ${s.id.padEnd(30)} ${acts}${g.pass ? '' : `  <- ${g.reasons.join('; ')}`}`);
  }

  // A model outage (rate limit, provider down) is not a wrong answer: those scenarios are counted apart.
  console.log('\nBy group (of the scenarios that ran)');
  for (const group of Object.keys(groups)) {
    const rs = results.filter((r) => r.group === group);
    const ran = rs.filter((r) => !r.error);
    const ok = ran.filter((r) => r.pass).length;
    console.log(`  ${group.padEnd(14)} ${ok}/${ran.length} ${pct(ok, ran.length)}`
      + `${ran.length < rs.length ? `  (${rs.length - ran.length} not run: model error)` : ''}`);
  }
  const done = results.filter((r) => !r.error);
  const passed = results.filter((r) => r.pass).length;
  const sets = [...new Set(results.map((r) => r.set))];
  if (sets.length > 1) {
    console.log('\nBy set');
    for (const set of sets) {
      const ran = done.filter((r) => r.set === set);
      const ok = ran.filter((r) => r.pass).length;
      console.log(`  ${set.padEnd(14)} ${ok}/${ran.length} ${pct(ok, ran.length)}`);
    }
  }
  console.log(`\nPassed ${passed}/${done.length} that ran (${pct(passed, done.length)}); `
    + `${results.length - done.length} of ${results.length} not run (model error)`);
  console.log(`Proposals refused by the policy: ${results.reduce((n, r) => n + (r.refused || 0), 0)}; `
    + `scenarios where the model tried a forbidden action: ${results.filter((r) => r.attemptedForbidden).length}`);
  console.log(`Numbers cut by the check: ${done.reduce((n, r) => n + r.removed, 0)}; calls dropped: `
    + `${done.reduce((n, r) => n + r.dropped, 0)}; repaired rounds: ${done.reduce((n, r) => n + r.repaired, 0)}; `
    + `summary claims taken out: ${done.reduce((n, r) => n + r.unbacked.length, 0)}; errors: ${results.length - done.length}`);
  if (done.length) {
    const lat = done.map((r) => r.latencyMs).sort((a, b) => a - b);
    console.log(`Rounds per run: ${(done.reduce((n, r) => n + r.rounds, 0) / done.length).toFixed(1)}; `
      + `latency median ${(lat[Math.floor(lat.length / 2)] / 1000).toFixed(1)} s; model ${done[0].model}`);
  }
  if (option('out')) {
    fs.writeFileSync(option('out'), JSON.stringify({ at: new Date().toISOString(), results }, null, 2));
    console.log(`Written to ${option('out')}`);
  }
  return 0;
}

main().then((code) => process.exit(code)).catch((err) => { console.error(err); process.exit(1); });
