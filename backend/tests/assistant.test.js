/**
 * The AI assistant (SRS M9): conversations, routing, grounding and the rules the
 * gateway enforces whatever the language model does.
 *
 * The agro service is a stub HTTP server (classifier and search), and the language
 * model is the deterministic fake (tests/setup.js sets ASSISTANT_LLM=fake), whose
 * every prompt is recorded - so the tests assert what would have been sent.
 */
const http = require('http');
const request = require('supertest');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let app; let stub; let agroCalls; let classifyReply; let searchReply;
let llm; let llmCalls; let llmAnswer;
let owner; let worker; let stranger;

const PK_HIT = {
  id: 'pb-pp-wheat-2023-24:0012', score: 0.03, lang: 'ur', crops: ['wheat'],
  content: 'گندم پر سست تیلے کا حملہ ہو تو 15 تیلے فی ٹلر پر سپرے کریں۔', meta: {},
  citation: { document: 'pb-pp-wheat-2023-24', title: 'Production plan for wheat 2023-24',
              publisher: 'Agriculture Department, Punjab', country: 'PK', edition: '2023-24',
              doc_type: 'production_plan', page_start: 14, page_end: 14, section: 'Aphid' },
};
const IN_HIT = {
  id: 'in-pau-kharif-2026:0101', score: 0.02, lang: 'en', crops: ['wheat'],
  content: 'Spray thiamethoxam 25 WG at 40 g per acre when aphids exceed the threshold.', meta: {},
  citation: { document: 'in-pau-kharif-2026', title: 'Package of practices', publisher: 'PAU',
              country: 'IN', edition: '2026', doc_type: 'package_of_practices',
              page_start: 7, page_end: 7, section: 'Insect pests' },
};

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

const answerCalls = () => llmCalls.filter((c) => !c.json);
const systemOf = (call) => call.messages.find((m) => m.role === 'system').content;

beforeAll(async () => {
  stub = http.createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => {
      const parsed = body ? JSON.parse(body) : undefined;
      agroCalls.push({ url: req.url, body: parsed });
      const [status, payload] = req.url.endsWith('/nlp/classify') ? classifyReply(parsed)
        : req.url.endsWith('/kb/search') ? searchReply(parsed) : [404, { detail: 'no' }];
      res.writeHead(status, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(payload));
    });
  });
  await new Promise((resolve) => stub.listen(0, '127.0.0.1', resolve));
  process.env.AGRO_SERVICE_URL = `http://127.0.0.1:${stub.address().port}`;
  // One user asks more than the per-minute limit in this file (that limit does work:
  // it is what answered 429 before this line). Read when the routes load.
  process.env.ASSISTANT_RATE_PER_MINUTE = '1000';
  app = require('../src/app');
  llm = require('../src/utils/llm.client');
  [owner, worker, stranger] = await Promise.all(['landowner', 'worker', 'landowner'].map(makeUser));
});

beforeEach(() => {
  agroCalls = [];
  llmCalls = [];
  classifyReply = () => [200, { intent: 'kb_question', confidence: 0.93, low_confidence: false,
                               lang: 'en', features: 'text+embedding', alternatives: [] }];
  searchReply = () => [200, { query: 'q', rewrites: [], terms: ['aphid'], crops_named: ['wheat'],
                             mode: 'hybrid', results: [PK_HIT, IN_HIT],
                             warnings: ['Results from IN are foreign guidance.'] }];
  llmAnswer = () => 'Spray when there are 15 aphids per tiller [1].';
  llm.setFakeResponder(({ messages, json }) => {
    llmCalls.push({ messages, json });
    if (json) return JSON.stringify({ en: 'wheat aphid control', ur: 'گندم سست تیلا' });
    return llmAnswer({ messages });
  });
});

afterAll(async () => {
  llm.setFakeResponder(null);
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
    expect(agroCalls).toEqual([]);            // refused before anything left the server
  });

  it('refuses a parcel the user cannot reach', async () => {
    const res = await as(owner).post('/api/v1/assistant/sessions',
      { parcelId: '00000000-0000-4000-8000-000000000000' });
    expect(res.status).toBe(404);
  });
});

describe('a knowledge-base question', () => {
  it('is rewritten, searched with the rewrites, answered from the passages and stored with citations', async () => {
    const id = await newSession(owner);
    const res = await ask(owner, id, 'How do I control aphids in wheat?');
    expect(res.status).toBe(201);
    const { data } = res.body;
    expect(data.route).toBe('knowledge');

    const search = agroCalls.find((c) => c.url.endsWith('/kb/search'));
    expect(search.body).toMatchObject({ query: 'How do I control aphids in wheat?',
                                        rewrites: ['wheat aphid control', 'گندم سست تیلا'] });
    expect(data.citations).toEqual([expect.objectContaining({
      n: 1, chunkId: PK_HIT.id, title: PK_HIT.citation.title, pageStart: 14, country: 'PK' })]);
    expect(data.warnings).toContain('Results from IN are foreign guidance.');

    const stored = await as(owner).get(`/api/v1/assistant/sessions/${id}/messages`);
    expect(stored.body.data.map((m) => m.role)).toEqual(['user', 'assistant']);
    expect(stored.body.data[1].citations[0].chunkId).toBe(PK_HIT.id);
    expect(stored.body.data[0]).toMatchObject({ intent: 'kb_question', lang: 'en' });
  });

  it('never shows the model a dose from a foreign passage', async () => {
    const id = await newSession(owner);
    await ask(owner, id, 'aphid spray dose for wheat');
    const system = systemOf(answerCalls()[0]);
    expect(system).toContain('thiamethoxam 25 WG at [rate removed: not a Pakistani source]');
    expect(system).not.toContain('40 g per acre');
    expect(system).toContain('15 تیلے');           // the Pakistani passage is sent as written
    expect(system).toContain('Results from IN are foreign guidance.');
  });

  it('adds the protective-equipment line and the helpline to an answer about spraying', async () => {
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'aphid spray in wheat')).body;
    expect(data.message.content).toMatch(/Safety: wear gloves/);
    expect(data.message.content).toContain('0800-17000');
  });

  it('flags an answer that cites nothing', async () => {
    llmAnswer = () => 'Wheat likes cool weather.';
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'tell me about wheat')).body;
    expect(data.citations).toEqual([]);
    expect(data.warnings).toContain('This answer did not cite the knowledge base; treat it with care.');
  });

  it('sends earlier turns as history, so a follow-up keeps its subject', async () => {
    const id = await newSession(owner);
    await ask(owner, id, 'How do I control aphids in wheat?');
    llmCalls = [];
    await ask(owner, id, 'and what about rust?');
    const rewriteCall = llmCalls.find((c) => c.json);
    expect(rewriteCall.messages.map((m) => m.content)).toEqual(expect.arrayContaining([
      'How do I control aphids in wheat?', 'and what about rust?']));
  });

  it('still answers when the classifier is down, as a knowledge question', async () => {
    classifyReply = () => [500, { detail: 'boom' }];
    const id = await newSession(owner);
    const res = await ask(owner, id, 'How do I control aphids in wheat?');
    expect(res.status).toBe(201);
    expect(res.body.data.route).toBe('knowledge');
  });

  it('treats a low-confidence intent as a knowledge question', async () => {
    classifyReply = () => [200, { intent: 'finance', confidence: 0.41, low_confidence: true, lang: 'roman_ur',
                                 features: 'text+embedding', alternatives: [] }];
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'gandum ka kharcha aur spray')).body;
    expect(data.route).toBe('knowledge');
    expect(systemOf(answerCalls()[0])).toContain('Reply in Roman Urdu');
  });
});

describe('streaming', () => {
  it('sends meta, the answer in tokens, then done with the envelope', async () => {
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
    const text = events.filter((e) => e.event === 'token').map((e) => e.data.text).join('');
    const done = events[events.length - 1];
    expect(done.event).toBe('done');
    expect(done.data.success).toBe(true);
    expect(text.trim()).toBe(done.data.data.message.content);
  });

  it('refuses with a normal JSON error before anything is streamed', async () => {
    const res = await ask(stranger, await newSession(owner), 'hello').set('Accept', 'text/event-stream');
    expect(res.status).toBe(404);
    expect(res.body.success).toBe(false);
  });
});

describe('routes that need no knowledge base', () => {
  it('greets without a model call or a search', async () => {
    classifyReply = () => [200, { intent: 'greeting', confidence: 0.97, low_confidence: false, lang: 'ur',
                                 features: 'text+embedding', alternatives: [] }];
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'السلام علیکم')).body;
    expect(data.route).toBe('greeting');
    expect(data.message.content).toMatch(/^السلام علیکم/);
    expect(llmCalls).toEqual([]);
    expect(agroCalls.map((c) => c.url)).toEqual(['/api/v1/nlp/classify']);
  });

  it('declines an off-topic question in the user\'s language', async () => {
    classifyReply = () => [200, { intent: 'out_of_scope', confidence: 0.9, low_confidence: false,
                                 lang: 'roman_ur', features: 'text+embedding', alternatives: [] }];
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'cricket match ka score')).body;
    expect(data.message.content).toMatch(/^Main sirf kheti bari/);
    expect(llmCalls).toEqual([]);
  });
});

describe('the farm\'s own figures (FE-7)', () => {
  const finance = require('../src/modules/finance/finance.service');
  const SUMMARY = { approvedPkr: 125000, pendingPkr: 8000, pendingCount: 2, allocatedPkr: 200000,
                    remainingPkr: 75000, byCategory: [{ category: 'fertilizer', amountPkr: 60000, pct: 48 }] };
  let spy;
  beforeEach(() => {
    classifyReply = () => [200, { intent: 'finance', confidence: 0.95, low_confidence: false, lang: 'en',
                                 features: 'text+embedding', alternatives: [] }];
    spy = jest.spyOn(finance, 'summary').mockResolvedValue(SUMMARY);
  });
  afterEach(() => spy.mockRestore());

  it('gives the model only the recorded figures, and keeps an answer that copies them', async () => {
    llmAnswer = () => 'You have spent PKR 125,000 of PKR 200,000, so 63% of the budget is used.';
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'How much of my budget is used?')).body;
    expect(data.route).toBe('figures');
    const system = systemOf(answerCalls()[0]);
    expect(system).toContain('Approved spending: PKR 125,000');
    expect(system).toContain('Budget used: 63%');
    expect(data.message.content).toBe(llmAnswer());
    expect(agroCalls.some((c) => c.url.endsWith('/kb/search'))).toBe(false);
  });

  it('replaces an answer that states a number not in the records with the records', async () => {
    llmAnswer = () => 'You have spent about PKR 130,000.';
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'How much have I spent?')).body;
    expect(data.message.content).toContain('• Approved spending: PKR 125,000');
    expect(data.message.content).not.toContain('130,000');
    expect(data.warnings).toEqual(['The figures are shown as recorded, not rephrased.']);
  });

  it('does not give a worker the farm\'s finances', async () => {
    const id = await newSession(worker);
    const { data } = (await ask(worker, id, 'How much of the budget is used?')).body;
    expect(data.message.content).toMatch(/shown to the landowner and the manager/);
    expect(spy).not.toHaveBeenCalled();
    expect(llmCalls).toEqual([]);
  });
});

describe('guided diagnosis (FE-5)', () => {
  beforeEach(() => {
    classifyReply = () => [200, { intent: 'diagnosis', confidence: 0.96, low_confidence: false, lang: 'en',
                                 features: 'text+embedding', alternatives: [], crops: ['wheat'] }];
  });
  const classifyCalls = () => agroCalls.filter((c) => c.url.endsWith('/nlp/classify'));

  it('asks one question per turn, then answers the cause from the knowledge base', async () => {
    const id = await newSession(owner);
    const first = (await ask(owner, id, 'My wheat leaves have yellow powder on them')).body.data;
    expect(first.route).toBe('diagnosis');
    expect(first.diagnosis.id).toBe('what_seen');
    expect(first.diagnosis.options).toHaveLength(4);
    expect(first.message.content).toContain('1. Yellow or orange powder');
    expect(llmCalls).toEqual([]);                     // the engine asks, not the model

    agroCalls = [];
    const second = (await ask(owner, id, '1')).body.data;
    expect(classifyCalls()).toEqual([]);              // "1" is an answer, not a new question
    expect(second.diagnosis.id).toBe('rust_pattern');

    const third = (await ask(owner, id, '1')).body.data;
    expect(third.diagnosed).toEqual({ crop: 'wheat', cause: 'yellow_rust', name: 'yellow (stripe) rust' });
    const search = agroCalls.find((c) => c.url.endsWith('/kb/search'));
    expect(search.body).toMatchObject({ query: 'wheat yellow rust control',
                                        rewrites: ['گندم کی زرد کنگی کا انسداد'] });
    expect(systemOf(answerCalls()[0])).toContain('the likely cause is yellow (stripe) rust');
    expect(third.citations[0].chunkId).toBe(PK_HIT.id);

    agroCalls = [];
    await ask(owner, id, '1');                        // the diagnosis is over: classified anew
    expect(classifyCalls()).toHaveLength(1);
  });

  it('drops the diagnosis when the farmer asks something else', async () => {
    const id = await newSession(owner);
    await ask(owner, id, 'my wheat is turning yellow');
    classifyReply = () => [200, { intent: 'kb_question', confidence: 0.9, low_confidence: false, lang: 'en',
                                 features: 'text+embedding', alternatives: [], crops: ['wheat'] }];
    const { data } = (await ask(owner, id, 'When should wheat be sown?')).body;
    expect(data.route).toBe('knowledge');
    const { rows } = await pool.query('SELECT state FROM assistant_sessions WHERE id = $1', [id]);
    expect(rows[0].state).toEqual({});
  });

  it('falls back to a knowledge-base answer for a crop with no key', async () => {
    classifyReply = () => [200, { intent: 'diagnosis', confidence: 0.9, low_confidence: false, lang: 'en',
                                 features: 'text+embedding', alternatives: [], crops: ['onion'] }];
    const id = await newSession(owner);
    const { data } = (await ask(owner, id, 'my onion leaves have purple spots')).body;
    expect(data.route).toBe('diagnosis');
    expect(data.diagnosis).toBeNull();
    expect(systemOf(answerCalls()[0])).toContain('The farmer describes symptoms');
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
      expect(llmCalls).toEqual([]);
    } finally { spy.mockRestore(); }
  });

  it('validates the question before anything else', async () => {
    const id = await newSession(owner);
    const res = await ask(owner, id, '   ');
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('text');
  });
});
