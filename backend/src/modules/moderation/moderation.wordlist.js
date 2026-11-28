/**
 * The word list behind auto-flagging (SRS M10 FE-2).
 *
 * A stated rule, not "AI": a message or comment containing one of these terms
 * goes into the moderation queue labelled "flagged by word list", and an admin
 * decides. Nothing is hidden automatically — a false match costs an admin one
 * click, a false hide would cost a user their message.
 *
 * Kept deliberately to unambiguous abuse. Words that are also ordinary farm
 * vocabulary are left out on purpose: کتا / kutta ("dog") and ullu ("owl") are
 * insults in some sentences and livestock in others, and a list that flags
 * "the dog chased the goats" teaches admins to ignore it.
 *
 * Maintaining it: add the Urdu-script form, the common Roman-Urdu spellings, and
 * any spaced/unspaced variant. Matching is on whole words after normalising
 * case, Urdu diacritics and stretched letters ("fuuuck"), so do not add those
 * variants by hand.
 */

const TERMS = [
  // English
  'fuck', 'fucking', 'fucker', 'motherfucker', 'shit', 'bullshit', 'bitch', 'bastard',
  'asshole', 'cunt', 'whore', 'slut', 'retard',
  // Roman Urdu
  'harami', 'haramzada', 'haramzadi', 'haram zada', 'haram zadi',
  'kamina', 'kameena', 'kamine', 'kameeny', 'kanjar', 'kanjri',
  'bhenchod', 'behenchod', 'bahenchod', 'bhen chod', 'behen chod', 'bahen chod',
  'madarchod', 'maderchod', 'madar chod', 'mader chod',
  'chutiya', 'chutia', 'gandu', 'bharwa', 'bharwe', 'randi',
  // Urdu script
  'حرامی', 'حرامزادہ', 'حرام زادہ', 'حرامزادی', 'حرام زادی',
  'کمینہ', 'کمینے', 'کمینی', 'کنجر', 'کنجری',
  'بہن چود', 'بہنچود', 'مادر چود', 'مادرچود',
  'چوتیا', 'گانڈو', 'بھڑوا', 'بھڑوے', 'رنڈی',
];

// Urdu/Arabic diacritics (zabar, zer, pesh, shadd, jazm …) and the tatweel.
const DIACRITICS = /[ً-ٰٟـ]/g;

function normalise(text) {
  return String(text || '')
    .normalize('NFKC')
    .toLowerCase()
    .replace(DIACRITICS, '')
    // Three or more of the same letter in a row is emphasis, not spelling.
    .replace(/(\p{L})\1{2,}/gu, '$1');
}

const tokens = (text) => normalise(text).match(/[\p{L}\p{M}\p{N}]+/gu) || [];

const COMPILED = TERMS.map((term) => ({ term, parts: tokens(term) }));

/** The listed terms that occur in [text] as whole words, in list order. */
function match(text) {
  const words = tokens(text);
  if (!words.length) return [];
  const found = [];
  for (const { term, parts } of COMPILED) {
    for (let i = 0; i + parts.length <= words.length; i += 1) {
      if (parts.every((p, j) => words[i + j] === p)) {
        found.push(term);
        break;
      }
    }
  }
  return found;
}

module.exports = { match, TERMS };
