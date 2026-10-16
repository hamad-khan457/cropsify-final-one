-- =============================================================================
-- Migration 038: a season can wait for its manager
--
--   Accepting a crop on a parcel with nobody to run it used to start the season
--   anyway, and every activity that became a task had no one to do it. The plan
--   is now saved as 'awaiting_manager' and starts - activities due in the next
--   fortnight turned into tasks for the manager - the moment a manager is
--   assigned, accepts an invitation, or registers with an invited address.
--
--   A waiting plan still holds the parcel: the landowner chose this crop, and a
--   second acceptance must not quietly replace it.
--
--   migrate.js replays every file on each run, so each step checks first.
-- =============================================================================

BEGIN;

ALTER TABLE seasonal_plans ADD COLUMN IF NOT EXISTS activated_at TIMESTAMPTZ;

-- Plans that were live before this migration started when they were created.
UPDATE seasonal_plans SET activated_at = created_at
WHERE activated_at IS NULL AND status IN ('active','completed');

DO $$
DECLARE
  old_check text;
BEGIN
  SELECT conname INTO old_check
  FROM pg_constraint
  WHERE conrelid = 'seasonal_plans'::regclass
    AND contype = 'c'
    AND pg_get_constraintdef(oid) LIKE '%''abandoned''%'
    AND pg_get_constraintdef(oid) NOT LIKE '%awaiting_manager%';
  IF old_check IS NOT NULL THEN
    EXECUTE format('ALTER TABLE seasonal_plans DROP CONSTRAINT %I', old_check);
    ALTER TABLE seasonal_plans ADD CONSTRAINT seasonal_plans_status_check
      CHECK (status IN ('active','awaiting_manager','completed','abandoned'));
  END IF;
END $$;

-- One live season per parcel, where "live" now includes one waiting to start.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE indexname = 'idx_seasonal_plans_one_active'
      AND indexdef LIKE '%awaiting_manager%'
  ) THEN
    DROP INDEX IF EXISTS idx_seasonal_plans_one_active;
    CREATE UNIQUE INDEX idx_seasonal_plans_one_active
      ON seasonal_plans (parcel_id) WHERE status IN ('active','awaiting_manager');
  END IF;
END $$;

COMMIT;
