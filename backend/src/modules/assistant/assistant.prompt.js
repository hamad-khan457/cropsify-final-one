/**
 * The assistant's replies that need no language model: a greeting, an out-of-scope
 * refusal, a role or no-farm notice - in English, Urdu and Roman Urdu (the "no land
 * with that name" reply, which names the user's parcels, is in assistant.parcels) - and the
 * agriculture helpline the diagnosis referral names.
 *
 * Everything said to the model, and the rules enforced on what it answers (doses only
 * from Pakistani passages, citations, the spraying safety line, the figures check),
 * lives in the assistant microservice: ml/assistant-service/app/services/prompts.py.
 * The helpline here must stay the one there.
 */

const HELPLINE = '0800-17000';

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

function canned(kind, lang) {
  const set = CANNED[kind] || CANNED.out_of_scope;
  return set[lang] || set.en;
}

module.exports = { HELPLINE, canned };
