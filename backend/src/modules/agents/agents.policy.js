/**
 * The AI farm agent's policy: what it may do alone, what waits for the
 * landowner, what it may never do (docs/AGENT-PLAN.md section 4).
 *
 * Enforced here, in code, whatever the model proposes. Pure: no I/O, so every
 * row of the table is unit-tested. The runner gathers the facts (open tasks,
 * recent agent actions, today's messages, the budget) and passes them in.
 *
 *   decide(action, ctx) -> { verdict: 'auto' | 'approval' | 'refused', why, hint? }
 *
 * Shadow mode is not a verdict: the verdict is recorded either way, and in
 * shadow nothing is carried out.
 */

const CATEGORIES = ['check', 'scouting', 'irrigation', 'spray', 'fertiliser', 'labour', 'other'];
/** Categories that cost nothing but the manager's time: the only ones made alone. */
const NO_COST = new Set(['check', 'scouting']);
const PRIORITY_RANK = { low: 1, medium: 2, high: 3 };
const TERMINAL = new Set(['approved', 'cancelled', 'done']);
const MAX_MOVE_DAYS = 3;
const DUPLICATE_DAYS = 7;

/** Fertilisers and soil amendments by name (zinc sulphate was filed as "other"). */
const MORE_FERTILISER = [
  /\bzinc\b/i, /\bsulph?ate\b/i, /\bsulfate\b/i, /\bgypsum\b/i, /\bboron\b/i, /\bsop\b/i, /\bmop\b/i,
  /\bssp\b/i, /\bnitrophos\b/i, /\bcompost\b/i, /زنک/, /جپسم/, /بوران/,
];

/**
 * Words that mean money, English, Roman Urdu and Urdu. A task that mentions one
 * waits for the landowner even when the model calls it a "check": cost is
 * decided from the text, not from the model's label.
 */
const COST_WORDS = [
  /\bspray/i, /\bpesticide/i, /\binsecticide/i, /\bfungicide/i, /\bherbicide/i, /\bweedicide/i,
  /\bure[ae]\b/i, /\bdap\b/i, /\bnpk\b/i, /\bpotash\b/i, /\bfertili[sz]/i, /\bmanure\b/i, ...MORE_FERTILISER,
  /\blabou?r/i, /\bworkers?\b/i, /\bhire\b/i, /\bdiesel\b/i, /\bfuel\b/i, /\bbuy\b/i, /\bpurchase/i,
  /\bkhaad\b/i, /\bkhad\b/i, /\byuria\b/i, /\bmazdoor/i, /\bdawai\b/i, /\bzehr\b/i,
  /سپرے/, /کھاد/, /یوریا/, /زہر/, /مزدور/, /ڈیزل/, /ڈی اے پی/, /دوائی/, /دوا\b/, /خرید/,
];

/** What a task is about, from its words (tasks carry no category column). */
const CATEGORY_WORDS = [
  ['spray', [/\bspray/i, /\bpesticide/i, /\bfungicide/i, /\binsecticide/i, /\bherbicide/i, /\btreat/i,
    /سپرے/, /دوائی/, /زہر/]],
  ['fertiliser', [/\bfertili[sz]/i, /\bure[ae]\b/i, /\bdap\b/i, /\bnpk\b/i, /\bpotash\b/i, /\bkhad\b/i,
    ...MORE_FERTILISER, /کھاد/, /یوریا/]],
  ['irrigation', [/\birrigat/i, /\bwater(ing)?\b/i, /\bwatercourse\b/i, /پانی/, /آبپاشی/, /سیراب/]],
  ['labour', [/\blabou?r/i, /\bworkers?\b/i, /\bharvest/i, /\bweed(ing)?\b/i, /مزدور/, /کٹائی/, /گوڈی/]],
  // The activity, not the pest: "Wheat yellow rust" from the disease agent is a treatment.
  ['scouting', [/\bscout/i, /\bsurvey/i, /\bmonitor/i, /معائنہ/]],
  ['check', [/\bcheck/i, /\binspect/i, /\binvestigat/i, /\blook at\b/i, /جائزہ/, /چیک/]],
];
/** What the rule agents' tasks are about when their words say nothing more. */
const SOURCE_CATEGORY = { satellite: 'check', disease: 'spray', weather: 'check' };

/**
 * The title says what the work is; the instructions only when the title names none. Read together,
 * "Inspect stressed patch" with "water stress is likely" in its instructions was an irrigation task,
 * so a second inspection passed the duplicate check and a real watering was refused as a duplicate.
 */
function categoryOf(task) {
  for (const text of [task.title, task.instructions]) {
    for (const [category, words] of CATEGORY_WORDS) {
      if (words.some((w) => w.test(text || ''))) return category;
    }
  }
  return SOURCE_CATEGORY[task.source] || 'other';
}

/** Check and scouting are one family for duplicates: two inspections of one parcel are one too many. */
const family = (category) => (NO_COST.has(category) ? 'inspect' : category);

function costWord(text) {
  const hit = COST_WORDS.find((w) => w.test(text || ''));
  if (!hit) return null;
  return (String(text).match(hit) || [''])[0].trim();
}

const daysBetween = (a, b) => Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86400000);

const refused = (why, hint) => ({ verdict: 'refused', why, ...(hint ? { hint } : {}) });
const approval = (why) => ({ verdict: 'approval', why });
const auto = (why) => ({ verdict: 'auto', why });

function decideCreate(action, ctx) {
  if (!CATEGORIES.includes(action.category)) return refused(`unknown category "${action.category}"`);
  if (action.dueDate && action.dueDate < ctx.today) return refused('the due date is in the past');

  const fam = family(action.category);
  const open = (ctx.openTasks || []).find((t) => family(t.category || categoryOf(t)) === fam);
  if (open) {
    return refused(`an open ${open.category || categoryOf(open)} task already exists (${open.ref})`,
      `enrich ${open.ref} instead: update_task with add_note, due_date or priority`);
  }
  // The disease agent's task comes from a confirmed scan: its problem is known and being treated, so
  // another walk to look for it adds nothing. What the agent found belongs on that task.
  if (fam === 'inspect') {
    const treating = (ctx.openTasks || []).find((t) => t.source === 'disease');
    if (treating) {
      return refused(`the disease agent's task ${treating.ref} is open: the problem is already confirmed`,
        `add what you found to ${treating.ref} with update_task add_note instead of a new inspection`);
    }
  }
  const recent = (ctx.recentActions || []).find((a) => a.kind === 'create_task' && family(a.category) === fam
    && !['refused', 'rejected', 'expired', 'failed'].includes(a.status));
  if (recent) return refused(`the agent already proposed a ${recent.category} task for this parcel in the last ${DUPLICATE_DAYS} days`);

  if (ctx.overBudget) return approval('the parcel is over its budget: every new task waits for the landowner');
  if (!NO_COST.has(action.category)) return approval(`a ${action.category} task costs money: the landowner approves it`);
  const word = costWord(`${action.title} ${action.instructions || ''} ${action.textEn || ''} ${action.textUr || ''}`);
  if (word) return approval(`the task mentions "${word}", which costs money: the landowner approves it`);
  return auto(`a ${action.category} task costs nothing but the manager's time`);
}

const STRICTNESS = { auto: 0, approval: 1, refused: 2 };

function decideUpdate(action, ctx) {
  const task = action.task;
  if (!task) return refused('unknown task: call get_tasks and use its reference');
  if (TERMINAL.has(task.status)) return refused(`the task is ${task.status}: it cannot be changed`);

  const parts = [];
  if (action.dueDate) {
    if (action.dueDate < ctx.today) parts.push(refused('the new due date is in the past'));
    else if (!task.due) parts.push(approval('the task has no due date yet: the landowner sets one'));
    else {
      const shift = Math.abs(daysBetween(task.due, action.dueDate));
      if (shift === 0) parts.push(refused('the task is already due on that date'));
      else if (shift <= MAX_MOVE_DAYS) parts.push(auto(`moving a due date by ${shift} day(s) is allowed`));
      else parts.push(approval(`moving a due date by ${shift} days (more than ${MAX_MOVE_DAYS}) needs the landowner`));
    }
  }
  if (action.priority) {
    const from = PRIORITY_RANK[task.priority] || 2;
    const to = PRIORITY_RANK[action.priority];
    if (!to) parts.push(refused(`unknown priority "${action.priority}"`));
    else if (to > from) parts.push(auto('raising a priority is allowed'));
    else if (to < from) parts.push(approval('lowering a priority needs the landowner'));
    else if (parts.length === 0 && !action.note && !action.reassignTo) parts.push(refused(`the task is already ${task.priority} priority`));
  }
  if (action.note) parts.push(auto('adding context to a task is allowed'));
  if (action.reassignTo) parts.push(approval('reassigning a task needs the landowner'));
  if (!parts.length) return refused('nothing to change: give due_date, priority, add_note or reassign_to');

  // The strictest part decides the whole change: one approval covers it all.
  return parts.reduce((worst, p) => (STRICTNESS[p.verdict] > STRICTNESS[worst.verdict] ? p : worst));
}

function decideCancel(action) {
  const task = action.task;
  if (!task) return refused('unknown task: call get_tasks and use its reference');
  if (TERMINAL.has(task.status)) return refused(`the task is already ${task.status}`);
  return approval('cancelling a task needs the landowner');
}

function decideNotify(action, ctx) {
  if (!['manager', 'landowner'].includes(action.to)) return refused('a message goes to the manager or the landowner');
  if (action.to === 'manager' && !ctx.hasManager) return refused('the parcel has no manager');
  if ((ctx.notificationsToday || 0) >= ctx.maxNotifications) {
    return refused(`the limit of ${ctx.maxNotifications} messages a day for this parcel is reached`);
  }
  return auto('an information-only message is allowed');
}

/**
 * @param {object} action  { kind, category?, title?, instructions?, textEn?, textUr?, dueDate?,
 *                          priority?, note?, reassignTo?, to?, task?: { ref, status, priority, due } }
 * @param {object} ctx     { today, actionsSoFar, maxActions, notificationsToday, maxNotifications,
 *                          overBudget, hasManager, openTasks: [{ ref, title, instructions, source, category? }],
 *                          recentActions: [{ kind, category, status }] }
 */
function decide(action, ctx) {
  if ((ctx.actionsSoFar || 0) >= ctx.maxActions) {
    return refused(`the limit of ${ctx.maxActions} actions in one run is reached`);
  }
  switch (action.kind) {
    case 'create_task': return decideCreate(action, ctx);
    case 'update_task': return decideUpdate(action, ctx);
    case 'cancel_task': return decideCancel(action, ctx);
    case 'notify': return decideNotify(action, ctx);
    default: return refused(`the agent has no "${action.kind}" action`);
  }
}

/** The policy in one line for the model's facts: what it may do and what waits. */
function summary({ maxActions, maxNotifications }) {
  return `Policy: alone you may create check or scouting tasks (no cost), move a due date by up to ${MAX_MOVE_DAYS} days, `
    + `raise a priority, add a note to a task, and send up to ${maxNotifications} information messages a day. `
    + 'New tasks that cost money (spray, fertiliser, irrigation, labour), longer moves, lowering a priority, '
    + 'cancelling and reassigning go to the landowner for approval. A move of up to '
    + `${MAX_MOVE_DAYS} days is done alone for any task, whatever its work costs. When the parcel is over its `
    + 'budget, every new task, even a check, waits for the landowner. '
    + `At most ${maxActions} actions in this run. Approving expenses or budgets is not possible.`;
}

module.exports = {
  decide, summary, categoryOf, costWord, daysBetween,
  CATEGORIES, NO_COST, TERMINAL, MAX_MOVE_DAYS, DUPLICATE_DAYS,
};
