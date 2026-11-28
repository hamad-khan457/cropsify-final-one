-- =============================================================================
-- Migration 030: Help & support (SRS Module 10 FE-8, FR10.11-FR10.13)
--
--   support_faqs     the help centre. Tagged by role so a worker never reads
--                    about budgets; English and Urdu side by side because the
--                    worker app runs in Urdu. Admins edit these from the panel.
--   support_tickets  one request to the Cropsify team. Priority is set by the
--                    server from the topic (support.service), never by the app.
--                    diagnostics is what the phone reported about itself.
--   support_messages the conversation on a request, both directions.
--
--   Starter FAQs are seeded by slug with ON CONFLICT DO NOTHING, so an admin's
--   edit to a seeded answer survives every replay.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS support_faqs (
  id           UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  slug         VARCHAR(80)   NOT NULL UNIQUE,
  category     VARCHAR(30)   NOT NULL
               CHECK (category IN ('getting_started','account','tasks','attendance_wages',
                                   'finance','billing','farm','app')),
  roles        TEXT[]        NOT NULL DEFAULT ARRAY['landowner','manager','worker'],
  question     TEXT          NOT NULL CHECK (char_length(trim(question)) > 0),
  answer       TEXT          NOT NULL CHECK (char_length(trim(answer)) > 0),
  question_ur  TEXT,
  answer_ur    TEXT,
  sort_order   INTEGER       NOT NULL DEFAULT 100,
  is_published BOOLEAN       NOT NULL DEFAULT TRUE,
  updated_by   UUID          REFERENCES users(id) ON DELETE SET NULL,
  created_at   TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at   TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS support_tickets (
  id              UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  -- What people say on the phone: "request #1042", not a UUID.
  ref             BIGSERIAL     UNIQUE,
  user_id         UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  topic           VARCHAR(30)   NOT NULL
                  CHECK (topic IN ('account','billing','app_problem','sync','tasks',
                                   'attendance_wages','finance','farm','feedback','other')),
  subject         VARCHAR(140)  NOT NULL CHECK (char_length(trim(subject)) > 0),
  priority        VARCHAR(10)   NOT NULL CHECK (priority IN ('urgent','medium','low')),
  -- open: waiting on the team · answered: waiting on the user · resolved: closed
  status          VARCHAR(10)   NOT NULL DEFAULT 'open'
                  CHECK (status IN ('open','answered','resolved')),
  diagnostics     JSONB         NOT NULL DEFAULT '{}'::jsonb,
  rating          SMALLINT      CHECK (rating BETWEEN 1 AND 5),
  rating_note     VARCHAR(500),
  resolved_at     TIMESTAMPTZ,
  last_message_at TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  created_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_support_tickets_user
  ON support_tickets (user_id, last_message_at DESC);
CREATE INDEX IF NOT EXISTS idx_support_tickets_queue
  ON support_tickets (status, priority, last_message_at);

CREATE TABLE IF NOT EXISTS support_messages (
  id            UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_id     UUID          NOT NULL REFERENCES support_tickets(id) ON DELETE CASCADE,
  author_id     UUID          REFERENCES users(id) ON DELETE SET NULL,
  from_staff    BOOLEAN       NOT NULL DEFAULT FALSE,
  body          TEXT          NOT NULL CHECK (char_length(trim(body)) > 0),
  attachment_id UUID          REFERENCES attachments(id) ON DELETE SET NULL,
  created_at    TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_support_messages_ticket
  ON support_messages (ticket_id, created_at);
CREATE INDEX IF NOT EXISTS idx_support_messages_attachment
  ON support_messages (attachment_id) WHERE attachment_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- Attachments: allow a photo on a support request. Replaced only while the
-- constraint does not already allow it, so a replay never re-checks the rows.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'attachments_kind_check'
       AND pg_get_constraintdef(oid) LIKE '%support_photo%'
  ) THEN
    ALTER TABLE attachments DROP CONSTRAINT IF EXISTS attachments_kind_check;
    ALTER TABLE attachments ADD CONSTRAINT attachments_kind_check CHECK (
      kind IN ('task_proof', 'expense_receipt', 'parcel_document', 'profile_photo',
               'voice_message', 'support_photo')
    );
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Starter help centre
-- ---------------------------------------------------------------------------
INSERT INTO support_faqs (slug, category, roles, sort_order, question, answer, question_ur, answer_ur) VALUES
-- Getting started — landowner
('start-landowner-parcel', 'getting_started', ARRAY['landowner'], 10,
 'How do I add my first parcel?',
 'Open the Land tab and tap "Register parcel". Walk or tap the corners of your field on the map — at least three points. Add the soil details you know and save. The area is measured by the server from the boundary you drew, so you do not need to type it.',
 NULL, NULL),
('start-landowner-manager', 'getting_started', ARRAY['landowner'], 20,
 'How do I put a manager in charge of a parcel?',
 'Open Menu → Managers. Search for a manager already on Cropsify by name or area, or invite one by phone number or email. Choose the parcel and the permission level. The manager sees the parcel as soon as they accept.',
 NULL, NULL),
('start-landowner-tasks', 'getting_started', ARRAY['landowner'], 30,
 'How do tasks and approvals work?',
 'Create a task from the Tasks tab and assign it to the parcel''s manager. The manager splits it into jobs for workers and submits photo proof when it is done. You approve it, or send it back with a note, from the Tasks tab.',
 NULL, NULL),
('start-landowner-money', 'getting_started', ARRAY['landowner'], 40,
 'How do I control spending?',
 'Set a budget for each parcel in the Ledger tab. Managers submit expenses with a receipt photo; you approve or reject each one. You are alerted when a parcel uses 80% of its budget, and possible duplicate expenses are flagged before you approve.',
 NULL, NULL),
-- Getting started — manager
('start-manager-tasks', 'getting_started', ARRAY['manager'], 10,
 'Where do I see the work I have to do?',
 'The Tasks tab lists everything assigned to you, nearest deadline first. Open a task to split it into jobs for workers, track progress, and submit it with photo proof when it is finished.',
 NULL, NULL),
('start-manager-workers', 'getting_started', ARRAY['manager'], 20,
 'How do I add workers and track attendance?',
 'Open the Workers tab and tap "Register worker" with their name, phone and daily wage. Workers check in with GPS from the field; you see who is present, late or absent, and can correct a day with a reason.',
 NULL, NULL),
('start-manager-expense', 'getting_started', ARRAY['manager'], 30,
 'How do I submit an expense?',
 'In the Ledger tab tap "Submit expense", choose the category, enter the amount and a short description, and take a photo of the receipt. A receipt photo is required. The landowner is notified straight away.',
 NULL, NULL),
-- Getting started — worker (Urdu first: this is what the worker app shows)
('start-worker-checkin', 'getting_started', ARRAY['worker'], 10,
 'How do I mark my attendance?',
 'Open the Attendance tab while you are on the farm and press the big check-in button. Your phone''s location must be on. If you are outside the farm, the app tells you.',
 'میں حاضری کیسے لگاؤں؟',
 'فارم پر پہنچ کر حاضری والے صفحے پر بڑا بٹن دبائیں۔ فون کی لوکیشن آن ہونی چاہیے۔ اگر آپ فارم سے باہر ہیں تو ایپ آپ کو بتا دے گی۔'),
('start-worker-jobs', 'getting_started', ARRAY['worker'], 20,
 'How do I finish a job?',
 'Open the job from the Tasks tab, do each step in order and tick it. At the end take a photo of the finished work and press "Complete". Your manager is told at once.',
 'میں کام مکمل کیسے کروں؟',
 'کام والے صفحے سے کام کھولیں، ہر مرحلہ ترتیب سے کریں اور نشان لگائیں۔ آخر میں کام کی تصویر لیں اور "مکمل" دبائیں۔ آپ کے مینیجر کو فوراً پتا چل جائے گا۔'),
('start-worker-wages', 'getting_started', ARRAY['worker'], 30,
 'Where can I see my wages?',
 'The Wallet tab shows what you earned each day, the month''s total and whether it has been paid. Days present count in full; absent days are not paid.',
 'میری تنخواہ کہاں نظر آتی ہے؟',
 'بٹوے والے صفحے پر ہر دن کی کمائی، مہینے کا کل اور ادائیگی کی صورتحال نظر آتی ہے۔ حاضر دن پورے گنے جاتے ہیں، غیر حاضر دن کی اجرت نہیں ملتی۔'),
-- Account
('account-forgot-password', 'account', ARRAY['landowner','manager','worker'], 10,
 'I forgot my password',
 'On the sign-in screen tap "Forgot password" and enter your email or phone number. You will receive a code to set a new password. After 5 wrong passwords the account is locked for 15 minutes.',
 'میں پاس ورڈ بھول گیا ہوں',
 'سائن اِن والی سکرین پر "پاس ورڈ بھول گئے" دبائیں اور اپنا ای میل یا فون نمبر لکھیں۔ نیا پاس ورڈ بنانے کے لیے کوڈ آئے گا۔'),
('account-other-phone', 'account', ARRAY['landowner','manager','worker'], 20,
 'Someone else may be using my account',
 'Open Menu → Security & devices. You can see every phone logged in to your account and log any of them out. Then change your password.',
 NULL, NULL),
-- App
('app-offline', 'app', ARRAY['landowner','manager','worker'], 10,
 'Does the app work without internet?',
 'Yes. You see your farm as it was at the last sync. Check-ins, job ticks, proof photos, expenses and messages are saved on the phone and sent automatically when the signal returns. Menu → Offline & sync shows what is still waiting.',
 'کیا ایپ انٹرنیٹ کے بغیر چلتی ہے؟',
 'جی ہاں۔ حاضری، کام کے نشان اور تصویریں فون میں محفوظ رہتی ہیں اور سگنل آتے ہی خود بھیج دی جاتی ہیں۔'),
('app-notifications', 'app', ARRAY['landowner','manager','worker'], 20,
 'I am not getting notifications',
 'Check Menu → Notifications in the app, then make sure notifications are allowed for Cropsify in your phone''s settings. Battery saver can also delay them.',
 NULL, NULL),
-- Billing
('billing-pro', 'billing', ARRAY['landowner'], 10,
 'What do I get with Cropsify Pro?',
 'More parcels, unlimited managers and satellite crop-health monitoring with automatic alerts. You can cancel any time from Menu → Billing & plan; your parcels and managers are always kept.',
 NULL, NULL),
-- Farm
('farm-satellite', 'farm', ARRAY['landowner','manager'], 10,
 'How often is the satellite health map updated?',
 'Weekly, when Sentinel-2 passes over and the sky is clear. During cloudy or monsoon weeks the last clear reading is shown. A drop in vegetation creates an investigation task for the manager automatically.',
 NULL, NULL)
ON CONFLICT (slug) DO NOTHING;

COMMIT;
