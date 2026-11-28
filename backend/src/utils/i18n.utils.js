/**
 * Urdu for the messages a worker reads (FR1.34).
 *
 * The app sends `Accept-Language: ur` while a worker uses it in Urdu. The
 * envelope's `message` and each `errors[].message` are looked up here by their
 * exact English text and swapped when there is an Urdu line for them; anything
 * not in the table is sent in English as before. The client never translates
 * server text itself — guessing at a sentence it did not write is how a worker
 * ends up being told the wrong thing about their pay.
 *
 * Only the worker's own paths are covered: check-in, check-out and marking a
 * job done (a worker has no proof upload — the manager files photo proof on the
 * task). A message added to those paths needs a line here, or the worker sees
 * it in English; `tests/i18n.test.js` walks the paths to catch that.
 */

const UR = {
  // ── Shared by every path ──
  'Validation failed': 'معلومات درست نہیں',
  'Invalid value': 'معلومات درست نہیں',
  'Internal server error': 'سرور میں خرابی — تھوڑی دیر بعد دوبارہ کوشش کریں',
  'Profile updated': 'پروفائل محفوظ ہو گئی',

  // ── Check-in / check-out ──
  'Checked in': 'حاضری لگ گئی',
  'Checked in, but outside the farm boundary — your manager has been told':
    'حاضری لگ گئی، مگر کھیت کی حد سے باہر — مینیجر کو اطلاع دے دی گئی',
  'Checked out': 'چھٹی ہو گئی',
  'No worker record not found':
    'آپ ابھی کسی فارم پر رجسٹر نہیں — مینیجر سے کہیں کہ آپ کو اس فون نمبر سے رجسٹر کرے',
  'You work on more than one farm — say which one': 'آپ ایک سے زیادہ فارم پر کام کرتے ہیں — بتائیں کون سا',
  'You have not checked in today, or have already checked out':
    'آج آپ نے حاضری نہیں لگائی، یا چھٹی پہلے ہی ہو چکی ہے',
  'lat must be between -90 and 90': 'جی پی ایس مقام درست نہیں',
  'lng must be between -180 and 180': 'جی پی ایس مقام درست نہیں',
  'occurredAt must be an ISO 8601 time': 'وقت درست نہیں',
  'occurredAt must be a time': 'وقت درست نہیں',
  "That time is in the future — check the phone's clock": 'یہ وقت آگے کا ہے — فون کی گھڑی دیکھیں',
  'Offline records older than 48 hours are not accepted — ask your manager to record the day':
    '۴۸ گھنٹے سے پرانی آف لائن حاضری قبول نہیں — مینیجر سے کہیں کہ یہ دن درج کرے',

  // ── The worker's jobs ──
  'Subtasks fetched': 'کام مل گئے',
  'Subtask updated': 'کام محفوظ ہو گیا',
  'Subtask not found': 'یہ کام نہیں ملا',
  'A valid subtask id is required': 'یہ کام نہیں ملا',
  'isDone must be true or false': 'بتائیں کہ کام مکمل ہوا یا نہیں',
  'You can only mark this job done or not done': 'آپ صرف کام کو مکمل یا نامکمل کر سکتے ہیں',
  'You do not have permission to change this subtask': 'آپ یہ کام تبدیل نہیں کر سکتے',

  // ── Finishing a job: steps in order, then the photo (FR5.18, FR5.20, FR5.21) ──
  'Step done': 'مرحلہ مکمل',
  'Photo saved': 'تصویر محفوظ ہو گئی',
  'Say which step is done': 'بتائیں کون سا مرحلہ مکمل ہوا',
  'Take the photo first': 'پہلے تصویر لیں',
  'There is no such step in this job': 'اس کام میں یہ مرحلہ نہیں ہے',
  'Finish the earlier steps first': 'پہلے پچھلے مراحل مکمل کریں',
  'Finish every step before taking the photo': 'تصویر لینے سے پہلے تمام مراحل مکمل کریں',
  'That photo was not found — take it again': 'تصویر نہیں ملی — دوبارہ لیں',
  'That file was not uploaded as task proof': 'یہ فائل کام کے ثبوت کے طور پر نہیں بھیجی گئی',
  'The photo has no location — turn on GPS and take it again':
    'تصویر میں مقام نہیں — جی پی ایس آن کریں اور دوبارہ تصویر لیں',
  'This job is already marked done': 'یہ کام پہلے ہی مکمل ہو چکا ہے',
  'This task is already with the landowner': 'یہ کام مالک کے پاس جا چکا ہے',
  'Do every step before marking the job done': 'کام مکمل کرنے سے پہلے تمام مراحل کریں',
  'Take the photo of the finished work before marking the job done':
    'کام مکمل کرنے سے پہلے مکمل کام کی تصویر لیں',
  'Do every step and take the photo before marking the job done':
    'کام مکمل کرنے سے پہلے تمام مراحل کریں اور تصویر لیں',
};

/** True when the request asks for Urdu ahead of English. */
function wantsUrdu(req) {
  return !!req?.get?.('Accept-Language') && req.acceptsLanguages('en', 'ur') === 'ur';
}

/** [message] in the language [req] asked for, when there is a translation. */
function localize(req, message) {
  if (typeof message !== 'string' || !wantsUrdu(req)) return message;
  return UR[message] ?? message;
}

module.exports = { localize, wantsUrdu, UR };
