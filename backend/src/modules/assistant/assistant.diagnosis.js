/**
 * Guided diagnosis (SRS M9 FE-5): a few multiple-choice questions, one per turn,
 * until one cause clearly leads - or a referral when none does.
 *
 * Each crop's key is data (diagnosis/<crop>.json): its likely causes, with names in
 * English, Urdu and Roman Urdu, words that hint at them in a farmer's own description
 * (`signs`), and the search that finds their treatment in the knowledge base; and the
 * questions that tell them apart, each option adding evidence to some causes.
 *
 * The engine decides; no language model is involved in asking. A cause is taken as
 * the diagnosis when it has at least CONFIDENT_SCORE and leads the next by MARGIN.
 * Otherwise, after MAX_QUESTIONS or with no question left that separates the leaders,
 * the farmer is told the two candidates and referred to a photo scan or the helpline.
 * The treatment itself then comes from the knowledge base, cited, like any answer.
 */
const fs = require('fs');
const path = require('path');

const DIR = path.join(__dirname, 'diagnosis');
const CONFIDENT_SCORE = 4;
const MARGIN = 3;
const MAX_QUESTIONS = 3;
const SIGN_CAP = 2;

let keys = null;

function loadKeys() {
  if (keys) return keys;
  keys = new Map();
  for (const file of fs.readdirSync(DIR).filter((f) => f.endsWith('.json'))) {
    const key = JSON.parse(fs.readFileSync(path.join(DIR, file), 'utf8'));
    for (const crop of key.applies_to || [key.crop]) keys.set(crop, key);
  }
  return keys;
}

/** The key for the first of these crops that has one, or null. */
function keyFor(cropIds) {
  const all = loadKeys();
  for (const crop of cropIds || []) if (all.has(crop)) return all.get(crop);
  return null;
}

const crops = () => [...new Set([...loadKeys().values()].map((k) => k.crop))];
const textOf = (obj, lang) => obj[lang] || obj.en;

/** A new diagnosis, scored from the words of the farmer's description. */
function start(key, description, lang) {
  const text = (description || '').toLowerCase();
  const scores = {};
  for (const cause of key.causes) {
    const hits = cause.signs.filter((s) => text.includes(s.toLowerCase())).length;
    scores[cause.id] = Math.min(hits, SIGN_CAP);
  }
  return { crop: key.crop, lang, scores, asked: [], pending: null };
}

function ranked(state) {
  return Object.entries(state.scores).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]));
}

/** Where the evidence stands: the leader, the runner-up, and whether the leader is clear. */
function standing(key, state) {
  const [[topId, top], [secondId, second] = [null, 0]] = ranked(state);
  const cause = (id) => key.causes.find((c) => c.id === id);
  return { top: cause(topId), topScore: top, second: secondId ? cause(secondId) : null,
           secondScore: second, confident: top >= CONFIDENT_SCORE && top - second >= MARGIN };
}

/**
 * The next question worth asking: one not yet asked that bears on a leading cause.
 * With no evidence yet, the broadest one. Null when none is left.
 */
function nextQuestion(key, state) {
  if (state.asked.length >= MAX_QUESTIONS) return null;
  const open = key.questions.filter((q) => !state.asked.includes(q.id));
  const order = ranked(state);
  if (!order.length || order[0][1] === 0) {
    return open.sort((a, b) => b.for.length - a.for.length)[0] || null;
  }
  const leaders = order.filter(([, s]) => s > 0 && s >= order[0][1] - MARGIN).slice(0, 3).map(([id]) => id);
  return open.find((q) => q.for.some((id) => leaders.includes(id))) || null;
}

// Urdu (Extended Arabic-Indic) and Arabic-Indic digits 1-9.
const DIGITS = Object.fromEntries([...'۱۲۳۴۵۶۷۸۹'].map((d, i) => [d, i + 1])
  .concat([...'١٢٣٤٥٦٧٨٩'].map((d, i) => [d, i + 1])));

/** Which option of the pending question a reply chose (0-based), or -1. */
function chosenOption(question, reply) {
  const text = (reply || '').trim().toLowerCase();
  const digit = /^\s*([1-9])\b/.exec(text) || /^\s*([۱-۹١-٩])/.exec(text);
  if (digit) {
    const n = /[1-9]/.test(digit[1]) ? Number(digit[1]) : DIGITS[digit[1]];
    if (n && n <= question.options.length) return n - 1;
  }
  // A quick-reply chip sends the option's label as written, in any of the languages.
  return question.options.findIndex((o) => Object.values(o.label)
    .some((label) => label.toLowerCase() === text || (text.length >= 6 && label.toLowerCase().startsWith(text))));
}

/** Apply a reply to the pending question. Returns the new state, or null if it chose nothing. */
function answer(key, state, reply) {
  const question = key.questions.find((q) => q.id === state.pending);
  if (!question) return null;
  const i = chosenOption(question, reply);
  if (i < 0) return null;
  const scores = { ...state.scores };
  for (const [id, add] of Object.entries(question.options[i].adds)) scores[id] = (scores[id] || 0) + add;
  return { ...state, scores, asked: [...state.asked, question.id], pending: null };
}

/** The question as a message: the text and its numbered options, in the farmer's language. */
function render(question, lang) {
  const options = question.options.map((o, i) => ({ n: i + 1, label: textOf(o.label, lang) }));
  return {
    text: `${textOf(question.text, lang)}\n${options.map((o) => `${o.n}. ${o.label}`).join('\n')}`,
    question: { id: question.id, text: textOf(question.text, lang), options },
  };
}

const REFERRAL = {
  en: (a, b, h) => `I cannot be sure from the description. It may be ${a}${b ? ` or ${b}` : ''}. `
    + `Please take a clear photo of the affected leaves with the Scan screen, or call the agriculture helpline ${h}.`,
  ur: (a, b, h) => `بیان سے یقینی طور پر نہیں کہا جا سکتا۔ یہ ${a}${b ? ` یا ${b}` : ''} ہو سکتا ہے۔ `
    + `متاثرہ پتوں کی صاف تصویر اسکین والی اسکرین سے لیں، یا زرعی ہیلپ لائن ${h} پر رابطہ کریں۔`,
  roman_ur: (a, b, h) => `Bayan se yaqeeni taur par nahi kaha ja sakta. Yeh ${a}${b ? ` ya ${b}` : ''} ho sakta hai. `
    + `Mutasira patton ki saaf tasveer Scan screen se len, ya zarai helpline ${h} par rabta karen.`,
};

function referral(key, state, lang, helpline) {
  const s = standing(key, state);
  const name = (c) => c && textOf(c.name, lang);
  return (REFERRAL[lang] || REFERRAL.en)(name(s.top), s.secondScore > 0 ? name(s.second) : null, helpline);
}

module.exports = {
  keyFor, crops, start, standing, nextQuestion, answer, render, referral, chosenOption, textOf,
  CONFIDENT_SCORE, MARGIN, MAX_QUESTIONS,
};
