/**
 * Which lands a question names, and which of them are not the user's
 * (src/modules/assistant/assistant.parcels.js). Pure: no database.
 */
const { landReferences, unknownLands, noLandReply } = require('../src/modules/assistant/assistant.parcels');

const phrases = (text) => landReferences(text).map((r) => r.phrase);
const MINE = [{ name: 'Chak 12 North', location: 'Faisalabad' }, { name: 'Field 3', location: null },
  { name: 'Bagh wala', location: 'Chak 7' }];

describe('landReferences', () => {
  it.each([
    ['When should I irrigate Chak 12?', ['Chak 12']],
    ['Chak No. 45-GB mein gandum', ['Chak No. 45-GB']],
    ['Best crop for field 3', ['field 3']],
    ['plot no. 7 needs fertilizer', ['plot no. 7']],
    ['how is parcel "North Block" doing', ['parcel North Block']],
    ['چک 12 کو پانی کب دینا ہے', ['چک 12']],
    ['کھیت نمبر ۳ میں کھاد', ['کھیت نمبر ۳']],
  ])('finds the land in %p', (text, expected) => {
    expect(phrases(text)).toEqual(expected);
  });

  it.each([
    'How do I prepare my field for wheat?',
    'Irrigate the field 2 times in March',
    'Field preparation for cotton',
    'What is the seed rate for 5 acres of land?',
    'گندم کی کاشت کا بہترین وقت',
  ])('finds none in %p', (text) => {
    expect(phrases(text)).toEqual([]);
  });
});

describe('unknownLands', () => {
  it('accepts the user\'s own parcel, by part of its name, its full name or its location', () => {
    expect(unknownLands('When should I irrigate Chak 12?', MINE)).toEqual([]);
    expect(unknownLands('Best crop for field 3', MINE)).toEqual([]);
    expect(unknownLands('چک ۱۲ کو پانی کب دینا ہے', MINE)).toEqual([]);
    expect(unknownLands('Weeds in Chak 7', MINE)).toEqual([]);
    expect(unknownLands('کھیت نمبر ۳ میں کھاد', MINE)).toEqual([]);
    expect(unknownLands('Chak No. 12 mein gandum', MINE)).toEqual([]);
  });

  it('names a land that is not the user\'s', () => {
    expect(unknownLands('When should I irrigate Chak 45?', MINE)).toEqual(['Chak 45']);
    expect(unknownLands('Best crop for field 9', MINE)).toEqual(['field 9']);
    expect(unknownLands('Chak 12 kab?', [])).toEqual(['Chak 12']);
  });

  it('does not mistake Chak 1 for Chak 12', () => {
    expect(unknownLands('Chak 1 ko pani', MINE)).toEqual(['Chak 1']);
    expect(unknownLands('Chak 2 ko pani', MINE)).toEqual(['Chak 2']);
  });
});

describe('noLandReply', () => {
  it('names the user\'s own parcels, or says there are none', () => {
    expect(noLandReply('Chak 45', MINE, 'en')).toBe('Sorry, there is no land named "Chak 45" in your profile. '
      + 'Your registered land: Chak 12 North, Field 3, Bagh wala. Please ask about one of these.');
    expect(noLandReply('Chak 45', [], 'en')).toMatch(/You have not registered any land yet/);
    expect(noLandReply('چک 45', [], 'ur')).toMatch(/^معذرت/);
  });
});
