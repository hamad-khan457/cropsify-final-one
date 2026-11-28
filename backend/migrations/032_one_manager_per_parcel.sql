-- ============================================================================
-- 032_one_manager_per_parcel.sql
--
-- A parcel has at most one manager at a time. A manager may still run any
-- number of parcels — the rule is on the parcel side only.
--
-- 013 only stopped the *same* manager being assigned to a parcel twice, so a
-- parcel could collect several. Before the index can exist, any parcel with more
-- than one live assignment keeps its most recent one and the older ones are
-- closed the way a landowner's revocation closes them (is_active = FALSE,
-- revoked_at set) — soft, so who was responsible when stays answerable.
--
-- Idempotent: once the index exists there are no duplicates for the UPDATE to
-- touch, and the index is IF NOT EXISTS.
-- ============================================================================

UPDATE parcel_managers pm
   SET is_active = FALSE, revoked_at = NOW()
 WHERE pm.is_active
   AND EXISTS (
     SELECT 1 FROM parcel_managers newer
      WHERE newer.parcel_id = pm.parcel_id
        AND newer.is_active
        AND (newer.assigned_at, newer.id) > (pm.assigned_at, pm.id)
   );

CREATE UNIQUE INDEX IF NOT EXISTS idx_parcel_managers_one_per_parcel
  ON parcel_managers (parcel_id) WHERE is_active;
