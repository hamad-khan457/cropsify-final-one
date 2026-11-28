/**
 * What the assistant tells the language model, and the rules enforced in code
 * whatever the model does. Pure functions: no I/O, so each rule is unit-tested.
 *
 *  - Grounding. Knowledge-base answers come only from numbered passages, cited [n].
 *    An answer citing none is flagged, not silently stored as if it were grounded.
 *  - Doses only from Pakistan. Passages from international (ZZ) or foreign (IN)
 *    guides reach the model with every dose and rate removed, so it cannot repeat
 *    one - telling it not to is not enough.
 *  - Pesticides. Any answer about spraying carries the protective-equipment line and
 *    the Punjab agriculture helpline, appended here rather than left to the model.
 *  - Numbers about the farm. Finance, price and farm figures come from code; an answer
 *    stating a number that is not among them is replaced by the figures themselves.
 */

const HELPLINE = '0800-17000';

const LANGUAGE_NAME = {
  en: 'English',
  ur: 'Urdu, in Urdu script',
  roman_ur: 'Roman Urdu (Urdu written in English letters, as the farmer wrote)',
};

// ---------------------------------------------------------------------------
// Canned replies: no model needed, so none is spent
// ---------------------------------------------------------------------------

const CANNED = {
  greeting: {
    en: 'Assalam o alaikum! I am the Cropsify farm assistant. Ask me about sowing, irrigation, '
      + 'fertilizer, pests and diseases, your farm, your expenses or market rates.',
    ur: 'السلام علیکم! میں کراپسیفائی کا زرعی معاون ہوں۔ کاشت، آبپاشی، کھاد، کیڑوں اور بیماریوں، '
      + 'اپنے فارم، اخراجات یا منڈی کے ریٹ کے بارے میں پوچھیں۔',
    roman_ur: 'Assalam o alaikum! Main Cropsify ka zarai muawin hun. Kasht, aabpashi, khad, keeron '
      + 'aur bimariyon, apne farm, akhrajat ya mandi ke rate ke bare mein poochen.',
  },
  out_of_scope: {
    en: 'I can only help with farming: crops, soil, water, pests, your farm and market prices.',
    ur: 'میں صرف کھیتی باڑی میں مدد کر سکتا ہوں: فصلیں، زمین، پانی، کیڑے، آپ کا فارم اور منڈی کے ریٹ۔',
    roman_ur: 'Main sirf kheti bari mein madad kar sakta hun: faslen, zameen, pani, keere, aap ka farm '
      + 'aur mandi ke rate.',
  },
  not_for_role: {
    en: 'Farm finances and market rates are shown to the landowner and the manager. Please ask them.',
    ur: 'فارم کے اخراجات اور منڈی کے ریٹ مالک اور منیجر کو دکھائے جاتے ہیں۔ براہ کرم ان سے پوچھیں۔',
    roman_ur: 'Farm ke akhrajat aur mandi ke rate maalik aur manager ko dikhaye jate hain. Unse poochen.',
  },
  no_farm: {
    en: 'You have no parcels yet, so there is nothing about your farm to report. Add a parcel first.',
    ur: 'آپ کا ابھی کوئی کھیت درج نہیں، اس لیے فارم کے بارے میں بتانے کو کچھ نہیں۔ پہلے کھیت شامل کریں۔',
    roman_ur: 'Aap ka abhi koi khet darj nahi, is liye farm ke bare mein batane ko kuch nahi. '
      + 'Pehle khet shamil karen.',
  },
};

const SAFETY_LINE = {
  en: `Safety: wear gloves, a mask and full clothing when spraying, follow the label, and keep `
    + `children and animals away. Agriculture helpline: ${HELPLINE}.`,
  ur: `احتیاط: سپرے کرتے وقت دستانے، ماسک اور پورا لباس پہنیں، لیبل کی ہدایات پر عمل کریں اور `
    + `بچوں اور جانوروں کو دور رکھیں۔ زرعی ہیلپ لائن: ${HELPLINE}`,
  roman_ur: `Ehtiyat: spray karte waqt dastane, mask aur poora libas pehnen, label ki hidayat par `
    + `amal karen aur bachon aur janwaron ko door rakhen. Zarai helpline: ${HELPLINE}.`,
};

function canned(kind, lang) {
  const set = CANNED[kind] || CANNED.out_of_scope;
  return set[lang] || set.en;
}

// ---------------------------------------------------------------------------
// Passages
// ---------------------------------------------------------------------------

// "40 g/acre", "1.5-2 kg per ha", "250 ml in 100 litres", "0.5%", "2 bags per acre".
const DOSE = new RegExp(
  String.raw`\b\d+(?:[.,]\d+)?(?:\s*(?:-|–|to)\s*\d+(?:[.,]\d+)?)?\s*`
  + String.raw`(?:%|(?:ml|mL|cc|g|gm|grams?|kg|kgs|l|L|lit(?:re|er)s?|lbs?|oz|bags?|ppm|t)(?![A-Za-z]))`
  + String.raw`(?:\s*(?:\/|per|in|a|an)\s*(?:\d+\s*)?(?:acres?|ha|hectares?|kanals?|lit(?:re|er)s?|L|l|plants?|trees?)(?![A-Za-z]))?`,
  'g',
);
const DOSE_REMOVED = '[rate removed: not a Pakistani source]';

/** A foreign or international passage, with every dose and rate taken out. */
function redactDoses(text) {
  return text.replace(DOSE, DOSE_REMOVED);
}

function citationLabel(hit) {
  const c = hit.citation;
  const pages = c.page_start ? `, p. ${c.page_start}${c.page_end && c.page_end !== c.page_start ? `-${c.page_end}` : ''}` : '';
  return `${c.country} · ${c.title}${c.edition ? ` (${c.edition})` : ''}${pages}${c.section ? ` · ${c.section}` : ''}`;
}

/**
 * The passages as the model sees them, numbered from 1. Non-Pakistani text is
 * redacted here; what is returned is exactly what is sent.
 */
function formatPassages(hits) {
  return hits.map((hit, i) => {
    const body = hit.citation.country === 'PK' ? hit.content : redactDoses(hit.content);
    return `[${i + 1}] (${citationLabel(hit)})\n${body.trim()}`;
  }).join('\n\n');
}

/** The citation snapshot stored with an answer. */
function citationOf(hit, n) {
  const c = hit.citation;
  return {
    n, chunkId: hit.id, document: c.document, title: c.title, publisher: c.publisher,
    country: c.country, edition: c.edition, pageStart: c.page_start, pageEnd: c.page_end,
    section: c.section, lang: hit.lang,
  };
}

/** The passage numbers an answer cites, in order of first use, within 1..count. */
function citedNumbers(answer, count) {
  const seen = [];
  for (const m of answer.matchAll(/\[(\d{1,2})(?:\s*[,،]\s*(\d{1,2}))*\]/g)) {
    for (const part of m[0].slice(1, -1).split(/\s*[,،]\s*/)) {
      const n = Number(part);
      if (n >= 1 && n <= count && !seen.includes(n)) seen.push(n);
    }
  }
  return seen;
}

// ---------------------------------------------------------------------------
// Prompts
// ---------------------------------------------------------------------------

function knowledgePrompt({ lang, hits, warnings, farm, diagnosis = false, likely = null, scan = null }) {
  const rules = [
    'You are the Cropsify farm assistant for farmers in Pakistan.',
    `Reply in ${LANGUAGE_NAME[lang] || LANGUAGE_NAME.en}. Be short and practical: at most 150 words, `
      + 'numbered steps when there are steps.',
    'Answer ONLY from the numbered passages below, and cite each fact with its number, like [2]. '
      + 'If they do not answer the question, say so plainly and suggest the local agriculture extension '
      + `office or the helpline ${HELPLINE}. Never answer from general knowledge.`,
    'Varieties, sowing dates, and fertilizer or pesticide doses may only come from passages marked PK. '
      + 'Passages marked ZZ (international) or IN (foreign) are for general principles only; their rates '
      + 'have been removed - never supply one yourself.',
    'If a passage says NOT VERIFIED, repeat that warning with what it applies to.',
  ];
  if (diagnosis) {
    rules.push('The farmer describes symptoms. Name the likely causes the passages support, what to check '
      + 'to tell them apart, and what to do. Suggest a photo scan from the Scan screen for a surer answer. '
      + `If the passages do not fit the symptoms, say you are not sure and refer them to ${HELPLINE}.`);
  }
  if (likely) {
    rules.push(`From the farmer's answers to the diagnosis questions, the likely cause is ${likely}. `
      + 'Say so, say how to confirm it in the field, and give the control measures from the passages.');
  }
  if (scan) {
    rules.push(`The farmer's photo scan says: ${scan.label}, ${scan.confidencePct}% confidence`
      + `${scan.lowConfidence ? ' (LOW - say the scan is unsure and suggest a clearer photo or the helpline)' : ''}.`);
  }
  if (farm) rules.push(`About this farmer's farm (use only if relevant): ${farm}`);
  if (warnings.length) {
    rules.push(`Notes from the search, which you must pass on in your answer: ${warnings.join(' ')}`);
  }
  return `${rules.join('\n')}\n\n## Passages\n\n${hits.length ? formatPassages(hits) : '(none found)'}`;
}

function factsPrompt({ lang, facts, topic }) {
  return [
    'You are the Cropsify farm assistant for farmers in Pakistan.',
    `Reply in ${LANGUAGE_NAME[lang] || LANGUAGE_NAME.en}, at most 120 words.`,
    `Answer the farmer's question about their ${topic} using ONLY these figures, from the farm's own `
      + 'records. Copy every number exactly as written (do not convert, round or total them yourself). '
      + 'If the figures do not answer the question, say what they do show.',
    '',
    '## Figures',
    facts.map((f) => `- ${f}`).join('\n'),
  ].join('\n');
}

function rewritePrompt({ cropHint }) {
  return [
    'You rewrite a farmer\'s latest message for searching an agriculture knowledge base whose passages '
      + 'are in English and Urdu.',
    'Return only JSON: {"en": "...", "ur": "..."} - a short English search query and a short Urdu search '
      + 'query (Urdu script) for what the farmer is asking now.',
    'Use the earlier messages to resolve references ("and its fertilizer?" after a wheat question means '
      + 'wheat fertilizer). Keep crop, pest and disease names. Do not answer the question.',
    cropHint ? `The farmer's current crop is ${cropHint}; use it when the message names no crop.` : '',
  ].filter(Boolean).join('\n');
}

/** {en, ur} from the rewrite call, or null when it is not usable JSON. */
function parseRewrite(text) {
  const match = /\{[\s\S]*\}/.exec(text || '');
  if (!match) return null;
  try {
    const out = JSON.parse(match[0]);
    const clean = (s) => (typeof s === 'string' ? s.trim().slice(0, 300) : '');
    const rewrites = [clean(out.en), clean(out.ur)].filter((s) => s.length >= 2);
    return rewrites.length ? rewrites : null;
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------------------
// After the answer
// ---------------------------------------------------------------------------

const PESTICIDE = /\b(spray|sprays|spraying|pesticides?|insecticides?|fungicides?|herbicides?|weedicides?|zehar|zeher|spre)\b|سپرے|زہر|کیڑے\s*مار|پھپھوندی\s*کش|جڑی\s*بوٹی\s*مار/i;

const mentionsPesticides = (...texts) => texts.some((t) => t && PESTICIDE.test(t));

/** The answer, with the safety line when spraying is involved and it is not already there. */
function withSafety(answer, lang, { force = false } = {}) {
  if (!force && !mentionsPesticides(answer)) return answer;
  if (answer.includes(HELPLINE)) return answer;
  return `${answer.trim()}\n\n${SAFETY_LINE[lang] || SAFETY_LINE.en}`;
}

const URDU_DIGITS = '۰۱۲۳۴۵۶۷۸۹';
const ARABIC_DIGITS = '٠١٢٣٤٥٦٧٨٩';
const toLatinDigits = (s) => s.replace(/[۰-۹٠-٩]/g,
  (d) => String(URDU_DIGITS.includes(d) ? URDU_DIGITS.indexOf(d) : ARABIC_DIGITS.indexOf(d)));

/** Every number written in a text, commas dropped: "PKR 1,250,000" -> "1250000". */
function numbersIn(text) {
  return (toLatinDigits(text).match(/\d[\d,]*(?:\.\d+)?/g) || []).map((n) => n.replace(/,/g, ''));
}

/**
 * True when every number in the answer is one of the facts' numbers. List markers
 * ("1. ", "2) ") and the helpline are not claims about the farm.
 */
function numbersAreFromFacts(answer, facts) {
  const allowed = new Set([...numbersIn(facts.join(' ')), ...numbersIn(HELPLINE)]);
  const body = toLatinDigits(answer).replace(/^\s*\d{1,2}[.)]\s/gm, '');
  return numbersIn(body).every((n) => allowed.has(n));
}

module.exports = {
  HELPLINE, LANGUAGE_NAME, canned, SAFETY_LINE, DOSE_REMOVED,
  redactDoses, formatPassages, citationOf, citedNumbers,
  knowledgePrompt, factsPrompt, rewritePrompt, parseRewrite,
  mentionsPesticides, withSafety, numbersIn, numbersAreFromFacts,
};
