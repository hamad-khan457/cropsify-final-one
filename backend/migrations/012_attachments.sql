-- =============================================================================
-- Migration 012: uploaded files (task photo proof, expense receipts, documents)
--
--   Built once, for every module that needs a file. Task proof (FR5.14, FR5.20)
--   and expense receipts (FR7.12, CON-9) have the same requirements, so they get
--   the same table rather than one blob column each.
--
--   On trust: `client_*` columns are what the device *claimed*. `created_at` is
--   when the server received the bytes, and it is the only timestamp here that is
--   evidence. A phone's clock and GPS can both be set by hand, so the two are
--   kept apart rather than collapsed into one "taken at" column that would read
--   as proof it is not. Where it matters, compare client_point against the
--   parcel's PostGIS boundary instead of believing the claim.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS attachments (
  id            UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  uploaded_by   UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  -- What the file is for. Drives the read-access rule and the storage folder.
  kind          VARCHAR(30)   NOT NULL
                CHECK (kind IN ('task_proof','expense_receipt','parcel_document','profile_photo')),
  mime_type     VARCHAR(100)  NOT NULL,
  size_bytes    INTEGER       NOT NULL CHECK (size_bytes > 0),
  -- Relative to the uploads root, never an absolute path: the root differs
  -- between the container and a host-side run, and an absolute path stored in the
  -- database would pin the rows to one machine.
  storage_path  TEXT          NOT NULL UNIQUE,
  -- Kept for display only. Never used to build a path -- a client-supplied
  -- filename is an attacker-supplied path.
  original_name VARCHAR(255),

  -- Device claims. All nullable: a gallery upload has no GPS.
  client_lat         DECIMAL(9,6),
  client_lng         DECIMAL(9,6),
  client_point       geometry(Point, 4326),
  client_captured_at TIMESTAMPTZ,

  created_at    TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_attachments_uploaded_by
  ON attachments (uploaded_by, created_at DESC);

-- For "is this proof photo actually inside the parcel?" checks in later phases.
CREATE INDEX IF NOT EXISTS idx_attachments_client_point
  ON attachments USING GIST (client_point)
  WHERE client_point IS NOT NULL;

COMMIT;
