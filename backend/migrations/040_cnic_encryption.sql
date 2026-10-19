-- NFR-S3: CNIC is encrypted at rest (AES-256-GCM, src/utils/pii.utils.js).
--
-- `cnic` now holds ciphertext, which is longer than the 15-character plaintext,
-- so it becomes TEXT. `cnic_hash` is a keyed HMAC of the digits: the unique index
-- on it is what stops two accounts sharing a CNIC, since ciphertext never repeats.
-- Existing plaintext rows are converted by src/config/encrypt-pii.js, which
-- `npm run migrate` runs after these files (the key is not available to SQL).

DO $$
BEGIN
  IF (SELECT data_type FROM information_schema.columns
       WHERE table_name = 'users' AND column_name = 'cnic') <> 'text' THEN
    ALTER TABLE users ALTER COLUMN cnic TYPE TEXT;
  END IF;
  IF (SELECT data_type FROM information_schema.columns
       WHERE table_name = 'pending_registrations' AND column_name = 'cnic') <> 'text' THEN
    ALTER TABLE pending_registrations ALTER COLUMN cnic TYPE TEXT;
  END IF;
END $$;

ALTER TABLE users                 ADD COLUMN IF NOT EXISTS cnic_hash CHAR(64);
ALTER TABLE pending_registrations ADD COLUMN IF NOT EXISTS cnic_hash CHAR(64);

CREATE UNIQUE INDEX IF NOT EXISTS users_cnic_hash_key                 ON users (cnic_hash);
CREATE UNIQUE INDEX IF NOT EXISTS pending_registrations_cnic_hash_key ON pending_registrations (cnic_hash);
