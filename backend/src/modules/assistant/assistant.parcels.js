/**
 * A land the farmer names in a question ("When should I irrigate Chak 12?") must be
 * one of their own parcels. Otherwise the assistant would answer confidently about a
 * field that is not in their profile, so the turn is answered with a plain "there is
 * no land with that name" instead.
 *
 * Only an explicit name counts: "Chak 12", "field 3", "plot no. 7", "parcel 'North
 * Block'", "چک 12", "کھیت نمبر 3", or the exact name of a parcel. "My field" or
 * "field preparation" name nothing and are left alone. Pure - no database - so the
 * rules are unit-tested (tests/assistant.parcels.test.js).
 */

const URDU_DIGITS = '۰۱۲۳۴۵۶۷۸۹';
const ARABIC_DIGITS = '٠١٢٣٤٥٦٧٨٩';

/** Lower case, Urdu/Arabic digits as 0-9, letters and digits only: "Chak # 12-A" -> "chak12a". */
function normalise(s) {
  return String(s || '')
    .replace(/[۰-۹]/g, (d) => String(URDU_DIGITS.indexOf(d)))
    .replace(/[٠-٩]/g, (d) => String(ARABIC_DIGITS.indexOf(d)))
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, '');
}

const NUM = '[0-9۰-۹]+[a-z]?(?:[-/][0-9۰-۹a-z]+)?';
const NO = '(?:no\\.?|number|num|#)?\\s*';
const KEYWORD = '(?:parcel|plot|field|khet|block|murabba|killa|qila|square|land|zameen|farm)';

const PATTERNS = [
  // Chak 12, Chak No. 45-GB, Chak Jhumra (a chak is a named village land)
  new RegExp(`\\bchak\\s*${NO}(${NUM}|[a-z]{3,}(?:\\s+${NUM})?)`, 'giu'),
  // field 3, plot no. 7, parcel #2, khet number 4
  new RegExp(`\\b${KEYWORD}\\s*(?:no\\.?|number|num|#)\\s*([0-9۰-۹a-z][\\w-]*)`, 'giu'),
  // a bare number only after a word for one piece of land, and not a quantity: "field 2 times"
  new RegExp(`\\b(?:parcel|plot|field|khet|block|murabba|killa|qila)\\s+(${NUM})\\b`
    + `(?!\\s*(?:times?|acres?|kanals?|marlas?|days?|weeks?|months?|inch(?:es)?|feet|ft|kg|bags?|%|x)\\b)`, 'giu'),
  // parcel "North Block", field called 'Bagh'
  new RegExp(`\\b${KEYWORD}\\s+(?:called\\s+|named\\s+)?["“'‘]([^"”'’]{2,40})["”'’]`, 'giu'),
  // چک 12 / چک نمبر 12, کھیت نمبر 3, پلاٹ نمبر 3, مربع نمبر 3
  new RegExp(`چک\\s*(?:نمبر)?\\s*(${NUM})`, 'gu'),
  new RegExp(`(?:کھیت|پلاٹ|مربع|قطعہ|زمین)\\s*نمبر\\s*(${NUM})`, 'gu'),
];

/** The lands a question names, as written: ["Chak 12", "field 3"]. */
function landReferences(text) {
  const found = new Map();
  for (const re of PATTERNS) {
    re.lastIndex = 0;
    for (const m of String(text || '').matchAll(re)) {
      const phrase = m[0].trim().replace(/["“”'‘’]/g, '');
      const key = normalise(phrase);
      if (key && !found.has(key)) found.set(key, { phrase, id: normalise(m[1]) });
    }
  }
  return [...found.values()];
}

/**
 * `needle` inside `hay`, but never splitting a number: "chak1" is not in "chak12north".
 */
function containsWhole(hay, needle) {
  if (!needle) return false;
  for (let i = hay.indexOf(needle); i !== -1; i = hay.indexOf(needle, i + 1)) {
    const before = hay[i - 1];
    const after = hay[i + needle.length];
    const splitsBefore = /\d/.test(needle[0]) && before !== undefined && /\d/.test(before);
    const splitsAfter = /\d/.test(needle[needle.length - 1]) && after !== undefined && /\d/.test(after);
    if (!splitsBefore && !splitsAfter) return true;
  }
  return false;
}

// One spelling for each word for a piece of land, so "چک ۱۲", "chak no. 12" and a parcel
// named "Chak 12" compare equal; "number" / "no." / "#" carry no meaning.
const SYNONYMS = [
  [/چک/g, 'chak'], [/کھیت|\bkhet\b/gi, 'field'], [/پلاٹ/g, 'plot'], [/مربع/g, 'murabba'],
  [/قطعہ/g, 'parcel'], [/\bqila\b/gi, 'killa'], [/نمبر|\bnumber\b|\bnum\b|\bno\b\.?|#/gi, ' '],
];
function canonical(s) {
  let out = String(s || '');
  for (const [re, to] of SYNONYMS) out = out.replace(re, ` ${to} `);
  return normalise(out);
}

/** Does one reference name this parcel? By its name or its location, either way round. */
function refMatches(ref, parcel) {
  const phrase = canonical(ref.phrase);
  for (const field of [parcel.name, parcel.location]) {
    const n = canonical(field);
    if (!n) continue;
    if (containsWhole(n, phrase) || (n.length >= 3 && containsWhole(phrase, n))) return true;
    // "field 3" against a parcel named just "3", or "parcel 'North Block'" against "North Block"
    if (ref.id && n === ref.id) return true;
    if (ref.id && ref.id.length >= 3 && containsWhole(n, ref.id)) return true;
  }
  return false;
}

/**
 * The names in `text` that are none of `parcels` ({ name, location }). Empty when the
 * question names no land, or every land it names is the user's.
 */
function unknownLands(text, parcels) {
  const refs = landReferences(text);
  if (!refs.length) return [];
  return refs.filter((ref) => !parcels.some((p) => refMatches(ref, p))).map((ref) => ref.phrase);
}

const NO_LAND = {
  en: (name, names) => `Sorry, there is no land named "${name}" in your profile.`
    + (names.length ? ` Your registered land: ${names.join(', ')}. Please ask about one of these.`
      : ' You have not registered any land yet. Add a parcel first.'),
  ur: (name, names) => `معذرت، آپ کی پروفائل میں "${name}" نام کی کوئی زمین درج نہیں۔`
    + (names.length ? ` آپ کی درج زمین: ${names.join('، ')}۔ براہ کرم ان میں سے کسی کے بارے میں پوچھیں۔`
      : ' آپ نے ابھی کوئی زمین درج نہیں کی۔ پہلے کھیت شامل کریں۔'),
  roman_ur: (name, names) => `Maazrat, aap ki profile mein "${name}" naam ki koi zameen darj nahi.`
    + (names.length ? ` Aap ki darj zameen: ${names.join(', ')}. In mein se kisi ke bare mein poochen.`
      : ' Aap ne abhi koi zameen darj nahi ki. Pehle khet shamil karen.'),
};

/** The reply for a land that is not the user's, naming the ones that are. */
function noLandReply(name, parcels, lang) {
  const say = NO_LAND[lang] || NO_LAND.en;
  return say(name, parcels.map((p) => p.name).filter(Boolean).slice(0, 10));
}

module.exports = { landReferences, unknownLands, noLandReply, normalise };
