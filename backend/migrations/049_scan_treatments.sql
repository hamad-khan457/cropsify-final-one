-- =============================================================================
-- Migration 049: treatment record and follow-up for disease scans (M6 FE-5)
--
--   A scan says what was wrong. These say what was done about it and whether it
--   worked: scan → treatment → follow-up rating, the chain the history screen and
--   the recurrence insights read.
--
--   scan_treatments   what was applied, by whom, when (server UTC). parcel_id is
--                     copied from the scan by the server, never sent by a client.
--   scan_followups    an effectiveness rating of 1–5, optionally against a new
--                     scan of the same spot and an opt-in before/after photo.
--   scan_rescan_requests
--                     which treatments the daily job has already raised a
--                     "re-scan this spot" task for. Kept apart so the two tables
--                     above never need an UPDATE.
--
--   APPEND ONLY, like the task trail — and enforced here, not only by the API
--   having no edit route: a trigger refuses UPDATE and DELETE issued directly.
--   Foreign-key actions (an account or a parcel removed) still cascade; those run
--   from inside the referential trigger, at a trigger depth above one.
--
--   tasks.scan_id links a task raised from a scan back to it, which is what makes
--   the task source 'disease' and lets the app ask "what was applied?" when the
--   task is completed.
--
--   attachments gains the 'treatment_photo' kind. Every scan stays on the phone;
--   a treatment photo is uploaded only when the user chooses to add one.
--
--   Numbered 049, not 044 as first planned: 044–048 are taken by the work that
--   landed alongside it. migrate.js replays every file on each run, so each step
--   checks first.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- tasks.scan_id
-- ---------------------------------------------------------------------------
ALTER TABLE tasks ADD COLUMN IF NOT EXISTS scan_id UUID REFERENCES scans(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_tasks_scan ON tasks (scan_id) WHERE scan_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- scan_treatments
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS scan_treatments (
  id          UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  scan_id     UUID          NOT NULL REFERENCES scans(id) ON DELETE CASCADE,
  parcel_id   UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  applied_by  UUID          REFERENCES users(id) ON DELETE SET NULL,
  applied_at  TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  method      VARCHAR(12)   NOT NULL CHECK (method IN ('cultural','biological','chemical')),
  product     VARCHAR(150),
  dose_text   VARCHAR(150),
  notes       TEXT,
  -- Set when the treatment was recorded from the task raised off this scan.
  task_id     UUID          REFERENCES tasks(id) ON DELETE SET NULL,
  -- A chemical treatment that does not say which chemical is no record at all.
  CHECK (method <> 'chemical' OR char_length(trim(product)) > 0)
);

CREATE INDEX IF NOT EXISTS idx_scan_treatments_scan   ON scan_treatments (scan_id, applied_at);
CREATE INDEX IF NOT EXISTS idx_scan_treatments_parcel ON scan_treatments (parcel_id, applied_at DESC);

-- ---------------------------------------------------------------------------
-- scan_followups
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS scan_followups (
  id                UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  treatment_id      UUID         NOT NULL REFERENCES scan_treatments(id) ON DELETE CASCADE,
  follow_up_scan_id UUID         REFERENCES scans(id) ON DELETE SET NULL,
  effectiveness     SMALLINT     NOT NULL CHECK (effectiveness BETWEEN 1 AND 5),
  -- Opt-in only: a 'treatment_photo' attachment the rater chose to upload.
  photo_id          UUID         REFERENCES attachments(id) ON DELETE SET NULL,
  notes             TEXT,
  rated_by          UUID         REFERENCES users(id) ON DELETE SET NULL,
  rated_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_scan_followups_treatment ON scan_followups (treatment_id, rated_at);

-- ---------------------------------------------------------------------------
-- scan_rescan_requests  (the daily job's claim, one per treatment)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS scan_rescan_requests (
  treatment_id  UUID         PRIMARY KEY REFERENCES scan_treatments(id) ON DELETE CASCADE,
  task_id       UUID         REFERENCES tasks(id) ON DELETE SET NULL,
  requested_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- Append-only enforcement
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION scan_record_immutable() RETURNS trigger AS $$
BEGIN
  -- Depth 1 is a statement aimed at this table. Deeper means a foreign-key
  -- action (a user, parcel or scan removed) is cascading into it, which is allowed.
  IF pg_trigger_depth() <= 1 THEN
    RAISE EXCEPTION '% is append-only (% refused)', TG_TABLE_NAME, TG_OP
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_scan_treatments_immutable ON scan_treatments;
CREATE TRIGGER trg_scan_treatments_immutable
  BEFORE UPDATE OR DELETE ON scan_treatments
  FOR EACH ROW EXECUTE FUNCTION scan_record_immutable();

DROP TRIGGER IF EXISTS trg_scan_followups_immutable ON scan_followups;
CREATE TRIGGER trg_scan_followups_immutable
  BEFORE UPDATE OR DELETE ON scan_followups
  FOR EACH ROW EXECUTE FUNCTION scan_record_immutable();

-- ---------------------------------------------------------------------------
-- attachments.kind gains 'treatment_photo'
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'attachments_kind_check'
       AND pg_get_constraintdef(oid) LIKE '%treatment_photo%'
  ) THEN
    ALTER TABLE attachments DROP CONSTRAINT IF EXISTS attachments_kind_check;
    ALTER TABLE attachments ADD CONSTRAINT attachments_kind_check CHECK (
      kind IN ('task_proof', 'expense_receipt', 'parcel_document', 'profile_photo',
               'voice_message', 'support_photo', 'salary_receipt', 'treatment_photo')
    );
  END IF;
END $$;

COMMIT;
