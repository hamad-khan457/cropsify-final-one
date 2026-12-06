/**
 * The AI assistant (SRS M9) at the gateway: conversations, routing, what is sent to
 * the assistant microservice and what is stored from it.
 *
 * The assistant service (ml/assistant-service) is a stub HTTP server speaking its
 * real protocol - JSON for the classifier and figures, server-sent events for a
 * knowledge answer - and every call to it is recorded, so the tests assert what
 * would have been sent. The rules the service enforces on an answer (dose
 * redaction, citations, the safety line, the figures check) are tested there, in
 * ml/assistant-service/tests.
 */
const http = require('http');
const request = require('supertest');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let app; let stub; let calls; let classifyReply; let knowledgeReply; let figuresReply;
let owner; let worker; let stranger;

const CITATION = {
  n: 1, chunkId: 'pb-pp-wheat-2023-24:0012', document: 'pb-pp-wheat-2023-24',
  title: 'Production plan for wheat 2023-24', publisher: 'Agriculture Department, Punjab', country: 'PK',
  edition: '2023-24', pageStart: 14, pageEnd: 14, section: 'Aphid', lang: 'ur',
};
const ANSWER = 'Spray when there are 15 aphids per tiller [1].';
const SAFETY = '\n\nSafety: wear gloves, a mask and full clothing when spraying. Agriculture helpline: 0800-17000.';

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} ai`, `ai-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  post: (p, body) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(body),
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  delete: (p) => request(app).delete(p).set('Authorization', `Bearer ${u.token}`),
});

async function newSession(u, body = {}) {
  const res = await as(u).post('/api/v1/assistant/sessions', body);
  expect(res.status).toBe(201);
  return res.body.data.id;
}

const ask = (u, sessionId, text, extra = {}) => as(u)
  .post(`/api/v1/assistant/sessions/${sessionId}/messages`, { text, ...extra });

const callsTo = (path) => calls.filter((c) => c.url === `/api/v1${path}`);
const knowledgeCalls = () => callsTo('/answer/knowledge');
const classify = (intent, extra = {}) => () => [200, { intent, confidence: 0.95, low_confidence: false,
  lang: 'en', features: 'text+embedding', alternatives: [], ...extra }];

/** The service's SSE answer: `tokens`, then `done` - or an `error` event instead. */
function writeKnowledge(res, reply) {
  if (Array.isArray(reply)) {
    res.writeHead(reply[0], { 'Content-Type': 'application/json' });
    return res.end(JSON.stringify(reply[1]));
  }
  res.writeHead(200, { 'Content-Type': 'text/event-stream' });
  for (const text of reply.tokens) res.write(`event: token\ndata: ${JSON.stringify({ text })}\n\n`);
  if (reply.error) res.write(`event: error\ndata: ${JSON.stringify(reply.error)}\n\n`);
  else res.write(`event: done\ndata: ${JSON.stringify(reply.done)}\n\n`);
  return res.end();
}

beforeAll(async () => {
  stub = http.createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => {
      const parsed = body ? JSON.parse(body) : undefined;
      calls.push({ url: req.url, body: parsed, token: req.headers['x-service-token'],
                   requestId: req.headers['x-request-id'] });
      if (req.url === '/api/v1/answer/knowledge') return writeKnowledge(res, knowledgeReply(parsed));
      const [status, payload] = req.url === '/api/v1/nlp/classify' ? classifyReply(parsed)
        : req.url === '/api/v1/answer/figures' ? figuresReply(parsed) : [404, { detail: 'no' }];
      res.writeHead(status, { 'Content-Type': 'application/json' });
      return res.end(JSON.stringify(payload));
    });
  });
  await new Promise((resolve) => stub.listen(0, '127.0.0.1', resolve));
  process.env.ASSISTANT_SERVICE_URL = `http://127.0.0.1:${stub.address().port}`;
  // One user asks more than the per-minute limit in this file (that limit does work:
  // it is what answered 429 before this line). Read when the routes load.
  process.env.ASSISTANT_RATE_PER_MINUTE = '1000';
  app = require('../src/app');
  [owner, worker, stranger] = await Promise.all(['landowner', 'worker', 'landowner'].map(makeUser));
});

beforeEach(() => {
  calls = [];
  require('../src/utils/assistant.client').breaker.reset();
  classifyReply = classify('kb_question');
  knowledgeReply = () => ({
    tokens: ['Spray when there are ', '15 aphids per tiller [1].', SAFETY],
    done: { content: ANSWER + SAFETY, citations: [CITATION], warnings: ['Results from IN are foreign guidance.'],
            rewrites: ['wheat aphid control', 'گندم سست تیلا'], crops_named: ['wheat'], model: 'test/model',
            usage: { prompt: 120, completion: 30 } },
  });
  figuresReply = (body) => [200, { content: body.facts.join('; '), warnings: [], model: 'test/model',
                                   usage: { prompt: 50, completion: 10 } }];
});

afterAll(async () => {
  for (const u of [owner, worker, stranger]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await new Promise((resolve) => stub.close(resolve));
  await pool.end();
});

describe('conversations', () => {
  it('are listed for their owner only, and another user gets 404, not 403', async () => {
    const id = await newSession(owner, { cropId: 'wheat' });
    const mine = await as(owner).get('/api/v1/assistant/sessions');
    expect(mine.body.data.map((s) => s.id)).toContain(id);
    const theirs = await as(stranger).get('/api/v1/assistant/sessions');
    expect(theirs.body.data.map((s) => s.id)).not.toContain(id);

    expect((await as(stranger).get(`/api/v1/assistant/sessions/${id}/messages`)).status).toBe(404);
    expect((await ask(stranger, id, 'hello')).status).toBe(404);
    expect((await as(stranger).delete(`/api/v1/assistant/sessions/${id}`)).status).toBe(404);
    expect(calls).toEqual([]);            // refused before anything left the server
  });

  it('refuses a parcel the user cannot reach', async () => {
    const res = await as(owner).post('/api/v1/assistant/sessions',
      { parcelId: '00000000-0000-4000-8000-000000000000' });
    expect(res.status).toBe(404);
  });
});

describe('a knowledge-base question', () => {
  it('is answered by the service, and stored with its citations, warnings and model', async () => {
    const id = await newSession(owner, { cropId: 'wheat' });
    const res = await ask(owner, id, 'How do I control aphids in wheat?');
    expect(res.status).toBe(201);
    const { data } = res.body;
    expect(data.route).toBe('knowledge');
    expect(data.message.content).toBe(ANSWER + SAFETY);
    expect(data.citations).toEqual([CITATION]);
    expect(data.warnings).toEqual(['Results from IN are foreign guidance.']);
    expect(data.rewrites).toEqual(['wheat aphid control', 'گندم سست تیلا']);

    const [sent] = knowledgeCalls();
    expect(sent.body).toEqual({ question: 'How do I control aphids in wheat?', lang: 'en', history: [],
                                crop_hint: 'wheat', scan: null, symptoms: false, likely: null, search_for: null });
    expect(sent.token).toBe('test-assistant-token');

    const stored = await as(owner).get(`/api/v1/assistant/sessions/${id}/messages`);
    expect(stored.body.data.map((m) => m.role)).toEqual(['user', 'assistant']);
    expect(stored.body.data[1].citations[0].chunkId).toBe(CITATION.chunkId);
    expect(stored.body.data[0]).toMatchObject({ intent: 'kb_question', lang: 'en' });
  });

  it('sends earlier turns as history, so a follow-up keeps its subject', async () => {
    const id = await newSession(owner);
    await ask(owner, id, 'How do I control aphids in wheat?');
    calls = [];
    await ask(owner, id, 'and what about rust?');
    expect(knowledgeCalls()[0].body.history).toEqual([
      { role: 'user', content: 'How do I control aphids in wheat?' },
      { role: 'assistant', content: ANSWER + SAFETY }]);
  });

  it('still answers when the classifier is down, as a knowledge question', async () => {
    classifyReply = () => [500, { detail: 'boom' }];
    const id = await newSession(owner);
    const res = await ask(owner, id, 'How do I control aphids in wheat?');
    expect(res.status).toBe(201);
    expect(res.body.data.route).toBe('knowledge');
  });

  it('treats a low-confidence intent as a knowledge question, in the language detected', async () => {
    classifyReply = classify('finance', { confidence: 0.41, low_confidence: true, lang: 'roman_ur' });
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'gandum ka kharcha aur spray')).body;
    expect(data.route).toBe('knowledge');
    expect(knowledgeCalls()[0].body.lang).toBe('roman_ur');
  });

  it('stores a failed turn when the model fails mid-answer, and says why', async () => {
    knowledgeReply = () => ({ tokens: ['Spray'], error: {
      message: 'The assistant\'s answer was cut off.', code: 'LLM_FAILED', status: 502 } });
    const id = await newSession(owner);
    const res = await ask(owner, id, 'How do I control aphids in wheat?');
    expect(res.status).toBe(502);
    expect(res.body.message).toBe('The assistant\'s answer was cut off.');
    const stored = await as(owner).get(`/api/v1/assistant/sessions/${id}/messages`);
    expect(stored.body.data[1]).toMatchObject({ role: 'assistant', status: 'failed' });
  });

  it('answers 503 ASSISTANT_NOT_CONFIGURED when the service has no language model', async () => {
    knowledgeReply = () => [503, { detail: { message: 'The assistant is not configured yet.',
                                             code: 'LLM_NOT_CONFIGURED' } }];
    const id = await newSession(owner);
    const res = await ask(owner, id, 'How do I control aphids?');
    expect(res.status).toBe(503);
    expect(res.body.code).toBe('ASSISTANT_NOT_CONFIGURED');
  });

  it('answers 503 when the service is unreachable', async () => {
    const before = process.env.ASSISTANT_SERVICE_URL;
    process.env.ASSISTANT_SERVICE_URL = 'http://127.0.0.1:9';
    try {
      const id = await newSession(owner);
      const res = await ask(owner, id, 'How do I control aphids?');
      expect(res.status).toBe(503);
      expect(res.body.message).toBe('The assistant is unavailable. Please try again shortly.');
    } finally { process.env.ASSISTANT_SERVICE_URL = before; }
  });
});

describe('a plant photo attached in the chat (M9 FE-1)', () => {
  const RUST = { disease: 'Wheat Yellow Rust', rawLabel: 'wheat__yellow_rust', confidence: 91.4,
                 status: 'danger', crop: 'wheat', top5: [] };

  it('sends the service the phone\'s scan result, never a photo, and answers as a diagnosis', async () => {
    classifyReply = classify('kb_question', { lang: 'roman_ur' });
    const scanId = (await as(owner).post('/api/v1/scan/predict', RUST)).body.id;
    const id = await newSession(owner);
    const res = await ask(owner, id, 'What is wrong with this plant, and what should I do?', { scanId });
    expect(res.status).toBe(201);
    // Classified only for its language; a scan makes the turn a diagnosis whatever the intent.
    expect(res.body.data.route).toBe('diagnosis');
    expect(res.body.data.lang).toBe('roman_ur');
    const [sent] = knowledgeCalls();
    expect(sent.body.symptoms).toBe(true);
    expect(sent.body.scan).toEqual({ label: 'Wheat Yellow Rust on wheat', status: 'danger',
                                     disease: 'Wheat Yellow Rust', confidence_pct: 91, low_confidence: false });
    const stored = await as(owner).get(`/api/v1/assistant/sessions/${id}/messages`);
    expect(stored.body.data[0].scan_id).toBe(scanId);
  });

  it('flags a low-confidence scan for the service', async () => {
    const scanId = (await as(owner).post('/api/v1/scan/predict', { ...RUST, confidence: 41 })).body.id;
    const id = await newSession(owner);
    await ask(owner, id, 'what is this?', { scanId });
    expect(knowledgeCalls()[0].body.scan).toMatchObject({ confidence_pct: 41, low_confidence: true });
  });

  it('refuses another user\'s scan with 404 and sends nothing', async () => {
    const scanId = (await as(stranger).post('/api/v1/scan/predict', RUST)).body.id;
    const id = await newSession(owner);
    const res = await ask(owner, id, 'what is this?', { scanId });
    expect(res.status).toBe(404);
    expect(knowledgeCalls()).toEqual([]);
  });
});

describe('the request id', () => {
  it('is returned to the client and sent on every call to the service', async () => {
    const id = await newSession(owner);
    const res = await ask(owner, id, 'How do I control aphids in wheat?').set('X-Request-ID', 'req-test-0001');
    expect(res.headers['x-request-id']).toBe('req-test-0001');
    expect(calls.map((c) => [c.url, c.requestId])).toEqual([
      ['/api/v1/nlp/classify', 'req-test-0001'], ['/api/v1/answer/knowledge', 'req-test-0001']]);
  });

  it('is made when the caller sent none or a malformed one', async () => {
    const id = await newSession(owner);
    const res = await ask(owner, id, 'hello').set('X-Request-ID', 'bad id with spaces');
    expect(res.headers['x-request-id']).toMatch(/^[0-9a-f-]{36}$/);
    expect(calls[0].requestId).toBe(res.headers['x-request-id']);
  });
});

describe('streaming', () => {
  it('sends meta, the service\'s tokens as they come, then done with the envelope', async () => {
    const id = await newSession(owner);
    const res = await ask(owner, id, 'How do I control aphids in wheat?')
      .set('Accept', 'text/event-stream')
      .buffer(true).parse((r, cb) => { let t = ''; r.on('data', (c) => { t += c; }); r.on('end', () => cb(null, t)); });
    expect(res.status).toBe(200);
    expect(res.headers['content-type']).toMatch(/text\/event-stream/);
    const events = res.body.trim().split('\n\n').map((block) => {
      const [ev, data] = block.split('\n');
      return { event: ev.slice(7), data: JSON.parse(data.slice(6)) };
    });
    expect(events[0]).toMatchObject({ event: 'meta', data: { route: 'knowledge', lang: 'en' } });
    const tokens = events.filter((e) => e.event === 'token').map((e) => e.data.text);
    expect(tokens).toEqual(['Spray when there are ', '15 aphids per tiller [1].', SAFETY]);
    const done = events[events.length - 1];
    expect(done.event).toBe('done');
    expect(done.data.success).toBe(true);
    expect(tokens.join('')).toBe(done.data.data.message.content);
  });

  it('refuses with a normal JSON error before anything is streamed', async () => {
    const res = await ask(stranger, await newSession(owner), 'hello').set('Accept', 'text/event-stream');
    expect(res.status).toBe(404);
    expect(res.body.success).toBe(false);
  });
});

describe('routes that need no knowledge base', () => {
  it('greets without an answer call', async () => {
    classifyReply = classify('greeting', { lang: 'ur' });
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'السلام علیکم')).body;
    expect(data.route).toBe('greeting');
    expect(data.message.content).toMatch(/^السلام علیکم/);
    expect(calls.map((c) => c.url)).toEqual(['/api/v1/nlp/classify']);
  });

  it('declines an off-topic question in the user\'s language', async () => {
    classifyReply = classify('out_of_scope', { lang: 'roman_ur' });
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'cricket match ka score')).body;
    expect(data.message.content).toMatch(/^Main sirf kheti bari/);
    expect(calls.map((c) => c.url)).toEqual(['/api/v1/nlp/classify']);
  });
});

describe('a land named in the question', () => {
  const SQUARE = [
    { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
    { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
  ];
  beforeAll(async () => {
    const res = await as(owner).post('/api/v1/parcels', { name: 'Chak 12 North', coordinates: SQUARE });
    expect(res.status).toBe(201);
  });

  it('that is not the user\'s gets "no land with that name", with no model call', async () => {
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'When should I irrigate Chak 45?')).body;
    expect(data.route).toBe('no_land');
    expect(data.message.content).toMatch(/^Sorry, there is no land named "Chak 45" in your profile\./);
    expect(data.message.content).toContain('Chak 12 North');
    expect(knowledgeCalls()).toEqual([]);
  });

  it('that is the user\'s is answered as usual', async () => {
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'When should I irrigate Chak 12?')).body;
    expect(data.route).toBe('knowledge');
    expect(knowledgeCalls()).toHaveLength(1);
  });

  it('is not looked for in a question that names no land', async () => {
    const id = await newSession(stranger);
    const { data } = (await ask(stranger, id, 'How do I prepare my field for wheat?')).body;
    expect(data.route).toBe('knowledge');
  });

  it('answers a user with no parcels that none is registered, in their language', async () => {
    classifyReply = classify('kb_question', { lang: 'roman_ur' });
    const id = await newSession(stranger);
    const { data } = (await ask(stranger, id, 'Chak 12 ko pani kab dena hai?')).body;
    expect(data.route).toBe('no_land');
    expect(data.message.content).toMatch(/^Maazrat, aap ki profile mein "Chak 12"/);
    expect(data.message.content).toContain('Pehle khet shamil karen');
  });
});

describe('the farm\'s own figures (FE-7)', () => {
  const finance = require('../src/modules/finance/finance.service');
  const SUMMARY = { approvedPkr: 125000, pendingPkr: 8000, pendingCount: 2, allocatedPkr: 200000,
                    remainingPkr: 75000, byCategory: [{ category: 'fertilizer', amountPkr: 60000, pct: 48 }] };
  let spy;
  beforeEach(() => {
    classifyReply = classify('finance');
    spy = jest.spyOn(finance, 'summary').mockResolvedValue(SUMMARY);
  });
  afterEach(() => spy.mockRestore());

  it('sends the service only the recorded figures, and stores its checked answer', async () => {
    figuresReply = () => [200, { content: 'You have spent PKR 125,000 of PKR 200,000 (63%).', warnings: [],
                                 model: 'test/model', usage: { prompt: 50, completion: 10 } }];
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'How much of my budget is used?')).body;
    expect(data.route).toBe('figures');
    const [sent] = callsTo('/answer/figures');
    expect(sent.body).toMatchObject({ question: 'How much of my budget is used?', lang: 'en', topic: 'finances' });
    expect(sent.body.facts).toEqual(expect.arrayContaining(['Approved spending: PKR 125,000', 'Budget used: 63%']));
    expect(data.message.content).toBe('You have spent PKR 125,000 of PKR 200,000 (63%).');
    expect(knowledgeCalls()).toEqual([]);
  });

  it('passes on the service\'s warning when it fell back to the figures', async () => {
    figuresReply = (body) => [200, { content: body.facts.map((f) => `• ${f}`).join('\n'),
                                     warnings: ['The figures are shown as recorded, not rephrased.'],
                                     model: 'test/model', usage: {} }];
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'How much have I spent?')).body;
    expect(data.message.content).toContain('• Approved spending: PKR 125,000');
    expect(data.warnings).toEqual(['The figures are shown as recorded, not rephrased.']);
  });

  it('does not give a worker the farm\'s finances', async () => {
    const id = await newSession(worker);
    const { data } = (await ask(worker, id, 'How much of the budget is used?')).body;
    expect(data.message.content).toMatch(/shown to the landowner and the manager/);
    expect(spy).not.toHaveBeenCalled();
    expect(calls.map((c) => c.url)).toEqual(['/api/v1/nlp/classify']);
  });
});

describe('guided diagnosis (FE-5)', () => {
  beforeEach(() => { classifyReply = classify('diagnosis', { crops: ['wheat'] }); });
  const classifyCalls = () => callsTo('/nlp/classify');

  it('asks one question per turn, then has the service answer the cause', async () => {
    const id = await newSession(owner);
    const first = (await ask(owner, id, 'My wheat leaves have yellow powder on them')).body.data;
    expect(first.route).toBe('diagnosis');
    expect(first.diagnosis.id).toBe('what_seen');
    expect(first.diagnosis.options).toHaveLength(4);
    expect(first.message.content).toContain('1. Yellow or orange powder');
    expect(knowledgeCalls()).toEqual([]);             // the engine asks, not the model

    calls = [];
    const second = (await ask(owner, id, '1')).body.data;
    expect(classifyCalls()).toEqual([]);              // "1" is an answer, not a new question
    expect(second.diagnosis.id).toBe('rust_pattern');

    const third = (await ask(owner, id, '1')).body.data;
    expect(third.diagnosed).toEqual({ crop: 'wheat', cause: 'yellow_rust', name: 'yellow (stripe) rust' });
    expect(knowledgeCalls()[0].body).toMatchObject({
      symptoms: true, likely: 'yellow (stripe) rust',
      search_for: { query: 'wheat yellow rust control', rewrites: ['گندم کی زرد کنگی کا انسداد'] } });
    expect(third.citations[0].chunkId).toBe(CITATION.chunkId);

    calls = [];
    await ask(owner, id, '1');                        // the diagnosis is over: classified anew
    expect(classifyCalls()).toHaveLength(1);
  });

  it('drops the diagnosis when the farmer asks something else', async () => {
    const id = await newSession(owner);
    await ask(owner, id, 'my wheat is turning yellow');
    classifyReply = classify('kb_question', { crops: ['wheat'] });
    const { data } = (await ask(owner, id, 'When should wheat be sown?')).body;
    expect(data.route).toBe('knowledge');
    const { rows } = await pool.query('SELECT state FROM assistant_sessions WHERE id = $1', [id]);
    expect(rows[0].state).toEqual({});
  });

  it('falls back to a knowledge-base answer for a crop with no key', async () => {
    classifyReply = classify('diagnosis', { crops: ['onion'] });
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'my onion leaves have purple spots')).body;
    expect(data.route).toBe('diagnosis');
    expect(data.diagnosis).toBeNull();
    expect(knowledgeCalls()[0].body).toMatchObject({ symptoms: true, search_for: null });
  });
});

describe('limits', () => {
  it('stops at the daily allowance with a machine-readable code', async () => {
    const before = process.env.ASSISTANT_DAILY_LIMIT;
    const u = await makeUser('landowner');
    try {
      process.env.ASSISTANT_DAILY_LIMIT = '2';
      const id = await newSession(u);
      expect((await ask(u, id, 'one')).status).toBe(201);
      expect((await ask(u, id, 'two')).status).toBe(201);
      const third = await ask(u, id, 'three');
      expect(third.status).toBe(429);
      expect(third.body.code).toBe('ASSISTANT_DAILY_LIMIT');
    } finally {
      if (before === undefined) delete process.env.ASSISTANT_DAILY_LIMIT;
      else process.env.ASSISTANT_DAILY_LIMIT = before;
      await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
    }
  });

  it('answers 503 with a code when an admin switched the assistant off', async () => {
    const settings = require('../src/modules/settings/settings.service');
    const spy = jest.spyOn(settings, 'get').mockImplementation(async (key) => key !== 'assistant_enabled');
    try {
      const id = await newSession(owner);
      const res = await ask(owner, id, 'How do I control aphids?');
      expect(res.status).toBe(503);
      expect(res.body.code).toBe('ASSISTANT_DISABLED');
      expect(calls).toEqual([]);
    } finally { spy.mockRestore(); }
  });

  it('answers 503 with a code when the service token is not set', async () => {
    const before = process.env.ASSISTANT_SERVICE_TOKEN;
    process.env.ASSISTANT_SERVICE_TOKEN = '';
    try {
      const id = await newSession(owner);
      const res = await ask(owner, id, 'How do I control aphids?');
      expect(res.status).toBe(503);
      expect(res.body.code).toBe('ASSISTANT_NOT_CONFIGURED');
    } finally { process.env.ASSISTANT_SERVICE_TOKEN = before; }
  });

  it('validates the question before anything else', async () => {
    const id = await newSession(owner);
    const res = await ask(owner, id, '   ');
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('text');
  });
});
