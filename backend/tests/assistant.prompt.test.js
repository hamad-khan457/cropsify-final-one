/**
 * The assistant's rules in code (assistant.prompt): pure functions, no database.
 */
const p = require('../src/modules/assistant/assistant.prompt');

describe('dose redaction for non-Pakistani passages', () => {
  it.each([
    ['Spray at 40 g per acre now', 'Spray at [rate removed: not a Pakistani source] now'],
    ['Apply 1.5-2 kg/ha of zinc', 'Apply [rate removed: not a Pakistani source] of zinc'],
    ['Use 250 ml in 100 litres of water', 'Use [rate removed: not a Pakistani source] of water'],
    ['A 0.5% solution', 'A [rate removed: not a Pakistani source] solution'],
    ['Add 2 bags per acre of urea', 'Add [rate removed: not a Pakistani source] of urea'],
  ])('%s', (input, expected) => {
    expect(p.redactDoses(input)).toBe(expected);
  });

  it('leaves numbers that are not doses alone', () => {
    expect(p.redactDoses('Sow in 2 rows, 15 days after rain, in 2024')).toBe('Sow in 2 rows, 15 days after rain, in 2024');
  });

  it('is applied to IN and ZZ passages but not to PK ones', () => {
    const hit = (country, content) => ({ content, citation: { country, title: 't', page_start: 1 } });
    const text = p.formatPassages([hit('PK', '40 g per acre'), hit('ZZ', '40 g per acre'), hit('IN', '40 g per acre')]);
    expect(text.match(/40 g per acre/g)).toHaveLength(1);
    expect(text).toMatch(/^\[1\] \(PK/);
  });
});

describe('citations', () => {
  it('reads the numbers an answer cites, once each, within range', () => {
    expect(p.citedNumbers('Do this [2]. And that [1, 3]. Again [2]. Not [9].', 3)).toEqual([2, 1, 3]);
    expect(p.citedNumbers('Urdu comma [1، 2]', 2)).toEqual([1, 2]);
    expect(p.citedNumbers('none', 3)).toEqual([]);
  });
});

describe('the safety line', () => {
  it('is added to anything about spraying, in the reply language, once', () => {
    const ur = p.withSafety('سپرے صبح کریں', 'ur');
    expect(ur).toContain(p.SAFETY_LINE.ur);
    expect(p.withSafety(ur, 'ur')).toBe(ur);
    expect(p.withSafety('Spray in the morning', 'en')).toContain('0800-17000');
    expect(p.withSafety('Sow in November', 'en')).toBe('Sow in November');
  });
});

describe('figures check', () => {
  const facts = ['Approved spending: PKR 125,000', 'Budget used: 63%'];
  it('accepts numbers copied from the facts, with or without commas, list markers and the helpline', () => {
    expect(p.numbersAreFromFacts('1. You spent PKR 125000 (63%). Call 0800-17000.', facts)).toBe(true);
    expect(p.numbersAreFromFacts('آپ نے ۱۲۵۰۰۰ روپے خرچ کیے', facts)).toBe(true);
  });
  it('rejects a number the facts do not contain', () => {
    expect(p.numbersAreFromFacts('You spent PKR 130,000.', facts)).toBe(false);
    expect(p.numbersAreFromFacts('About 60% used.', facts)).toBe(false);
  });
});

describe('the rewrite', () => {
  it('takes {en, ur} out of the model\'s reply, tolerating text around it', () => {
    expect(p.parseRewrite('Sure: {"en": "wheat aphid", "ur": "گندم تیلا"}')).toEqual(['wheat aphid', 'گندم تیلا']);
    expect(p.parseRewrite('not json')).toBeNull();
    expect(p.parseRewrite('{"en": ""}')).toBeNull();
  });
});

describe('canned replies', () => {
  it('exist in all three languages and fall back to English', () => {
    for (const kind of ['greeting', 'out_of_scope', 'not_for_role', 'no_farm']) {
      for (const lang of ['en', 'ur', 'roman_ur']) expect(p.canned(kind, lang)).toBeTruthy();
    }
    expect(p.canned('greeting', 'xx')).toBe(p.canned('greeting', 'en'));
  });
});
