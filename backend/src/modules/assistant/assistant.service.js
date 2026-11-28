/**
 * The AI assistant (SRS Module 9): one conversation turn at a time.
 *
 *   1. classify    the agro service's trained classifier: intent and language
 *                  (ur / roman_ur / en). Below 0.5 confidence the turn is treated as
 *                  a knowledge-base question - the route that can do least harm.
 *   2. route       greeting / out_of_scope          canned reply, no model call
 *                  farm_status, finance, market_price the farm's own figures (FE-3, FE-7),
 *                                                   phrased by the model, numbers checked
 *                  kb_question, diagnosis           rewrite -> hybrid search -> grounded,
 *                                                   cited answer (FE-4), streamed
 *   3. enforce     doses only from Pakistani passages, the safety line on anything
 *                  about spraying, citations kept as snapshots (assistant.prompt)
 *   4. store       both turns, with intent, citations, warnings, model and latency
 *
 * The conversation, its parcel and its state are the server's: a session another
 * user owns is 404, and nothing the client sends decides which figures are read.
 */
const repo = require('./assistant.repository');
const prompt = require('./assistant.prompt');
const context = require('./assistant.context');
const llm = require('../../utils/llm.client');
const { agroRequest } = require('../../utils/agro.client');
const { assertParcelAccess } = require('../parcels/parcel.access');
const settings = require('../settings/settings.service');
const diagnosis = require('./assistant.diagnosis');

const LOW_CONFIDENCE = 0.5;
const HISTORY_TURNS = 8;
const PASSAGES = 6;
const DAILY_LIMIT = () => parseInt(process.env.ASSISTANT_DAILY_LIMIT || '100', 10);
const FIGURE_ROLES = new Set(['landowner', 'manager']);

function notFound() {
  return Object.assign(new Error('Conversation not found'), { statusCode: 404 });
}

// ---------------------------------------------------------------------------
// Sessions
// ---------------------------------------------------------------------------

async function createSession(user, { parcelId, cropId, title } = {}) {
  if (parcelId) await assertParcelAccess(user.sub, parcelId, 'read');
  return repo.createSession({ userId: user.sub, parcelId, cropId, title });
}

const listSessions = (user) => repo.listSessions(user.sub);

async function getSession(user, sessionId) {
  const session = await repo.findSession(user.sub, sessionId);
  if (!session) throw notFound();
  return session;
}

async function listMessages(user, sessionId, { limit, before } = {}) {
  await getSession(user, sessionId);
  return repo.listMessages(sessionId, { limit, before });
}

async function archiveSession(user, sessionId) {
  if (!(await repo.archiveSession(user.sub, sessionId))) throw notFound();
}

// ---------------------------------------------------------------------------
// Calls to the agro service (classifier, search) - each degrades, never fails the turn
// ---------------------------------------------------------------------------

const urduShare = (text) => {
  const letters = [...text].filter((ch) => /\p{L}/u.test(ch));
  return letters.length ? letters.filter((ch) => /[؀-ۿݐ-ݿ]/.test(ch)).length / letters.length : 0;
};

async function classify(text) {
  try {
    const { data } = await agroRequest('POST', '/nlp/classify', { body: { text }, timeoutMs: 8000 });
    return data;
  } catch (err) {
    console.error('[assistant] classifier unavailable:', err.message);
    return { intent: 'kb_question', confidence: 0, low_confidence: true,
             lang: urduShare(text) >= 0.5 ? 'ur' : 'en', features: 'none' };
  }
}

async function searchKnowledge(query, rewrites) {
  try {
    const { data } = await agroRequest('POST', '/kb/search', {
      body: { query, rewrites: rewrites || undefined, limit: PASSAGES }, timeoutMs: 15000 });
    return data;
  } catch (err) {
    if (err.statusCode === 422) return { results: [], warnings: [] };   // only filler words
    throw Object.assign(new Error('The knowledge base is unavailable. Please try again shortly.'),
      { statusCode: 503, expose: true });
  }
}

/** The English and Urdu search phrasings of this turn, or none if the call fails. */
async function rewrite(text, history, cropHint) {
  try {
    const out = await llm.chat({
      purpose: 'rewrite', json: true, maxTokens: 120, temperature: 0,
      messages: [
        { role: 'system', content: prompt.rewritePrompt({ cropHint }) },
        ...history.slice(-4).map((m) => ({ role: m.role, content: m.content.slice(0, 500) })),
        { role: 'user', content: text },
      ],
    });
    return prompt.parseRewrite(out.text);
  } catch (err) {
    console.error('[assistant] rewrite failed, searching the question as asked:', err.message);
    return null;
  }
}

// ---------------------------------------------------------------------------
// One turn
// ---------------------------------------------------------------------------

function startOfPakistanDay(now = new Date()) {
  const pkt = new Date(now.getTime() + 5 * 3600 * 1000);
  return new Date(Date.UTC(pkt.getUTCFullYear(), pkt.getUTCMonth(), pkt.getUTCDate()) - 5 * 3600 * 1000);
}

async function assertAllowed(user) {
  if (!(await settings.get('assistant_enabled'))) {
    throw Object.assign(new Error('The assistant is switched off by the administrator.'),
      { statusCode: 503, expose: true, details: { code: 'ASSISTANT_DISABLED' } });
  }
  if (!llm.configured()) {
    throw Object.assign(new Error('The assistant is not configured yet.'),
      { statusCode: 503, expose: true, details: { code: 'ASSISTANT_NOT_CONFIGURED' } });
  }
  const used = await repo.countUserMessagesSince(user.sub, startOfPakistanDay());
  if (used >= DAILY_LIMIT()) {
    throw Object.assign(new Error(`You have asked ${used} questions today, the daily limit. `
      + 'Please continue tomorrow.'), { statusCode: 429, details: { code: 'ASSISTANT_DAILY_LIMIT' } });
  }
}

async function loadScan(user, scanId) {
  if (!scanId) return null;
  const scan = await require('../scan/scan.service').getScanById(scanId, user.sub);
  const threshold = await settings.get('scan_low_confidence_pct');
  const label = scan.status === 'healthy' ? `healthy ${scan.crop || 'crop'}` : `${scan.disease || scan.raw_label} on ${scan.crop || 'the crop'}`;
  return { id: scan.id, crop: scan.crop, disease: scan.disease, status: scan.status, label,
           confidencePct: Math.round(scan.confidence), lowConfidence: scan.confidence < threshold };
}

/** Knowledge base: rewrite, search, answer from the passages. Streams. */
/**
 * Knowledge base: rewrite, search, answer from the passages. Streams. `searchFor`
 * replaces the rewrite with a known search (a concluded diagnosis's cause).
 */
async function answerFromKnowledge({ text, lang, history, session, scan, symptoms, likely, searchFor,
  onToken }) {
  const query = searchFor?.query
    || (scan && scan.status !== 'healthy' ? `${scan.disease || scan.label} ${text}` : text);
  const rewrites = searchFor ? searchFor.rewrites : await rewrite(query, history, session.crop_id);
  const search = await searchKnowledge(query, rewrites);
  const hits = search.results || [];
  const warnings = [...(search.warnings || [])];

  const system = prompt.knowledgePrompt({ lang, hits, warnings, diagnosis: symptoms, likely, scan });
  const out = await llm.chat({
    messages: [
      { role: 'system', content: system },
      ...history.map((m) => ({ role: m.role, content: m.content })),
      { role: 'user', content: text },
    ],
    onToken,
  });

  const cited = prompt.citedNumbers(out.text, hits.length);
  const citations = cited.map((n) => prompt.citationOf(hits[n - 1], n));
  if (hits.length && !cited.length) {
    warnings.push('This answer did not cite the knowledge base; treat it with care.');
  }
  const pesticide = prompt.mentionsPesticides(out.text, ...cited.map((n) => hits[n - 1].content));
  let content = out.text.trim();
  if (pesticide) {
    const safe = prompt.withSafety(content, lang, { force: true });
    if (safe !== content && onToken) onToken(safe.slice(content.length));
    content = safe;
  }
  return { content, citations, warnings, model: out.model, usage: out.usage,
           rewrites: rewrites || [], crops: search.crops_named || [] };
}

/** The farm's own figures, phrased by the model; replaced by the figures if it changed a number. */
async function answerFromFigures({ text, lang, topic, facts, onToken }) {
  const out = await llm.chat({
    messages: [{ role: 'system', content: prompt.factsPrompt({ lang, facts, topic }) },
               { role: 'user', content: text }],
    maxTokens: 400,
  });
  const faithful = prompt.numbersAreFromFacts(out.text, facts);
  const content = faithful ? out.text.trim() : facts.map((f) => `• ${f}`).join('\n');
  if (onToken) onToken(content);          // checked before it is shown, so not streamed
  return { content, citations: [], model: out.model, usage: out.usage,
           warnings: faithful ? [] : ['The figures are shown as recorded, not rephrased.'] };
}

/**
 * One step of a guided diagnosis: the next question, a referral, or - once one cause
 * clearly leads - its treatment from the knowledge base. `state` is returned to store.
 */
async function diagnosisTurn({ key, state, lang, history, session, onToken }) {
  const standing = diagnosis.standing(key, state);
  const question = standing.confident ? null : diagnosis.nextQuestion(key, state);
  const plain = (content, nextState) => {
    if (onToken) onToken(content);
    return { content, citations: [], warnings: [], model: null, usage: {}, state: nextState };
  };
  if (question) {
    const r = diagnosis.render(question, lang);
    return { ...plain(r.text, { diagnosis: { ...state, pending: question.id } }), diagnosis: r.question };
  }
  if (!standing.confident) return plain(diagnosis.referral(key, state, lang, prompt.HELPLINE), {});

  const cause = standing.top;
  const name = diagnosis.textOf(cause.name, lang);
  const out = await answerFromKnowledge({
    text: `${state.description}\n(${diagnosis.textOf(key.name, 'en')}: ${cause.name.en})`,
    lang, history, session, likely: name, symptoms: true,
    searchFor: { query: cause.search.en, rewrites: [cause.search.ur] }, onToken,
  });
  return { ...out, state: {}, diagnosed: { crop: key.crop, cause: cause.id, name } };
}

async function figures(user, intent, text) {
  if (intent === 'finance') return { topic: 'finances', data: await context.financeFacts(user.sub) };
  if (intent === 'market_price') return { topic: 'market prices', data: await context.marketFacts(text) };
  return { topic: 'farm', data: await context.farmFacts(user.sub) };
}

/**
 * Answer one message. `onMeta` hears the classification first; `onToken` the
 * answer as it is written. Resolves with both stored turns.
 */
async function sendMessage(user, sessionId, { text, scanId } = {}, { onMeta, onToken } = {}) {
  const session = await getSession(user, sessionId);
  await assertAllowed(user);
  const scan = await loadScan(user, scanId);
  const history = (await repo.listMessages(session.id, { limit: HISTORY_TURNS }))
    .filter((m) => m.status === 'complete');

  const started = Date.now();
  // A reply to the pending diagnosis question continues it, without the classifier:
  // "2" has no intent of its own. Anything else ends the diagnosis and is routed anew.
  const active = !scan && session.state?.diagnosis;
  const activeKey = active ? diagnosis.keyFor([active.crop]) : null;
  let diagState = activeKey ? diagnosis.answer(activeKey, active, text) : null;
  let diagKey = diagState ? activeKey : null;

  const cls = diagState
    ? { intent: 'diagnosis', confidence: 1, low_confidence: false, lang: active.lang, crops: [] }
    : await classify(text);
  const lang = cls.lang || 'en';
  let intent = cls.intent;
  if (cls.low_confidence || cls.confidence < LOW_CONFIDENCE) intent = 'kb_question';
  if (scan) intent = 'diagnosis';
  if (intent === 'diagnosis' && !scan && !diagState) {
    diagKey = diagnosis.keyFor([...(cls.crops || []), session.crop_id].filter(Boolean));
    if (diagKey) diagState = { ...diagnosis.start(diagKey, text, lang), description: text };
  }

  const userTurn = await repo.insertMessage({
    sessionId, role: 'user', content: text, lang, intent: cls.intent,
    intentConfidence: cls.confidence, scanId: scan?.id,
  });

  let route;
  if (intent === 'greeting' || intent === 'out_of_scope') route = intent;
  else if (['farm_status', 'finance', 'market_price'].includes(intent)) route = 'figures';
  else route = intent === 'diagnosis' ? 'diagnosis' : 'knowledge';
  if (onMeta) onMeta({ intent, classified_as: cls.intent, confidence: cls.confidence, lang, route });
  const clearState = active && !diagState;

  let result;
  try {
    if (route === 'greeting' || route === 'out_of_scope') {
      const content = prompt.canned(route, lang);
      if (onToken) onToken(content);
      result = { content, citations: [], warnings: [], model: null, usage: {} };
    } else if (route === 'figures') {
      if (!FIGURE_ROLES.has(user.role)) {
        const content = prompt.canned('not_for_role', lang);
        if (onToken) onToken(content);
        result = { content, citations: [], warnings: [], model: null, usage: {} };
      } else {
        const { topic, data } = await figures(user, intent, text);
        if (!data) {
          const content = prompt.canned('no_farm', lang);
          if (onToken) onToken(content);
          result = { content, citations: [], warnings: [], model: null, usage: {} };
        } else {
          result = await answerFromFigures({ text, lang, topic, facts: data.facts, onToken });
        }
      }
    } else if (route === 'diagnosis' && diagKey) {
      result = await diagnosisTurn({ key: diagKey, state: diagState, lang, history, session, onToken });
    } else {
      result = await answerFromKnowledge({ text, lang, history, session, scan,
                                           symptoms: route === 'diagnosis', onToken });
    }
  } catch (err) {
    await repo.insertMessage({ sessionId, role: 'assistant', content: err.expose || err.statusCode < 500
      ? err.message : 'The assistant could not answer.', lang, intent, route, status: 'failed',
      latencyMs: Date.now() - started });
    await repo.touchSession(sessionId, { title: text.slice(0, 80) });
    throw err;
  }

  const reply = await repo.insertMessage({
    sessionId, role: 'assistant', content: result.content, lang, intent, route,
    citations: result.citations, warnings: result.warnings, scanId: scan?.id, model: result.model,
    promptTokens: result.usage?.prompt, completionTokens: result.usage?.completion,
    latencyMs: Date.now() - started,
  });
  const crop = result.diagnosed?.crop || (result.crops || [])[0] || (cls.crops || [])[0];
  const state = result.state !== undefined ? result.state : (clearState ? {} : undefined);
  await repo.touchSession(sessionId, { title: text.slice(0, 80), cropId: crop, state });
  return { user_message: userTurn, message: reply, intent, lang, route,
           citations: result.citations, warnings: result.warnings, rewrites: result.rewrites || [],
           diagnosis: result.diagnosis || null, diagnosed: result.diagnosed || null };
}

module.exports = {
  createSession, listSessions, getSession, listMessages, archiveSession, sendMessage,
  startOfPakistanDay, LOW_CONFIDENCE,
};
