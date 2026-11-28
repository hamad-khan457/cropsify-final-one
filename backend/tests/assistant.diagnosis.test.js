/**
 * Guided diagnosis (FE-5): the crop keys are well formed, and the engine asks,
 * concludes and refers as specified. Pure - no database.
 */
const fs = require('fs');
const path = require('path');
const d = require('../src/modules/assistant/assistant.diagnosis');

const DIR = path.join(__dirname, '..', 'src', 'modules', 'assistant', 'diagnosis');
const LANGS = ['en', 'ur', 'roman_ur'];
const files = fs.readdirSync(DIR).filter((f) => f.endsWith('.json'));

describe('the crop keys', () => {
  it('cover the main crops', () => {
    expect(d.crops().sort()).toEqual(['cotton', 'maize', 'potato', 'rice', 'sugarcane', 'tomato', 'wheat']);
    expect(d.keyFor(['rice_basmati']).crop).toBe('rice');
    expect(d.keyFor(['banana', 'wheat']).crop).toBe('wheat');
    expect(d.keyFor(['banana'])).toBeNull();
  });

  it.each(files)('%s names only its own causes and says everything in all three languages', (file) => {
    const key = JSON.parse(fs.readFileSync(path.join(DIR, file), 'utf8'));
    const ids = new Set(key.causes.map((c) => c.id));
    for (const lang of LANGS) expect(key.name[lang]).toBeTruthy();
    for (const c of key.causes) {
      for (const lang of LANGS) expect(c.name[lang]).toBeTruthy();
      expect(c.search.en).toBeTruthy();
      expect(c.search.ur).toMatch(/[؀-ۿ]/);
      expect(c.signs.length).toBeGreaterThan(0);
    }
    for (const q of key.questions) {
      for (const lang of LANGS) expect(q.text[lang]).toBeTruthy();
      q.for.forEach((id) => expect(ids).toContain(id));
      expect(q.options.length).toBeGreaterThanOrEqual(2);
      for (const o of q.options) {
        for (const lang of LANGS) expect(o.label[lang]).toBeTruthy();
        Object.keys(o.adds).forEach((id) => expect(ids).toContain(id));
      }
    }
    // Every cause can be reached: some option adds enough to make it the diagnosis.
    for (const id of ids) {
      const best = key.questions.reduce((sum, q) => sum + Math.max(0, ...q.options.map((o) => o.adds[id] || 0)), 0);
      expect(best).toBeGreaterThanOrEqual(d.CONFIDENT_SCORE);
    }
  });
});

describe('the engine', () => {
  const wheat = d.keyFor(['wheat']);

  it('asks the broadest question first, then the one that separates the leaders, then concludes', () => {
    let state = d.start(wheat, 'my wheat leaves have yellow powder', 'en');
    let q = d.nextQuestion(wheat, state);
    expect(q.id).toBe('what_seen');
    state = { ...state, pending: q.id };
    state = d.answer(wheat, state, '1');                     // powder: both rusts
    q = d.nextQuestion(wheat, state);
    expect(q.id).toBe('rust_pattern');
    state = d.answer(wheat, { ...state, pending: q.id }, '1');  // stripes
    const s = d.standing(wheat, state);
    expect(s.confident).toBe(true);
    expect(s.top.id).toBe('yellow_rust');
  });

  it('reads a reply as a number, an Urdu digit or the option label', () => {
    const q = wheat.questions[0];
    expect(d.chosenOption(q, '2')).toBe(1);
    expect(d.chosenOption(q, '۲')).toBe(1);
    expect(d.chosenOption(q, q.options[3].label.ur)).toBe(3);
    expect(d.chosenOption(q, 'what is the price of wheat')).toBe(-1);
  });

  it('refers to the scan and the helpline when no cause clearly leads', () => {
    const state = { crop: 'wheat', lang: 'ur', scores: { nitrogen: 3, waterlogging: 2 },
                    asked: wheat.questions.map((q) => q.id), pending: null };
    expect(d.nextQuestion(wheat, state)).toBeNull();
    expect(d.standing(wheat, state).confident).toBe(false);
    const text = d.referral(wheat, state, 'ur', '0800-17000');
    expect(text).toContain('نائٹروجن کی کمی');
    expect(text).toContain('پانی کھڑا رہنا');
    expect(text).toContain('0800-17000');
  });

  it('stops asking after three questions', () => {
    const state = { crop: 'wheat', scores: { nitrogen: 1 }, asked: ['a', 'b', 'c'], pending: null };
    expect(d.nextQuestion(wheat, state)).toBeNull();
  });

  it('renders the question with numbered options in the farmer\'s language', () => {
    const r = d.render(wheat.questions[0], 'roman_ur');
    expect(r.text.split('\n')[0]).toBe('Paudon par aap ko kya nazar aata hai?');
    expect(r.question.options[0]).toEqual({ n: 1, label: wheat.questions[0].options[0].label.roman_ur });
    expect(r.text).toContain('4. Jagah jagah');
  });
});
