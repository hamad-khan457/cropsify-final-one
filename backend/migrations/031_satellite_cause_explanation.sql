-- Migration 031: store each satellite zone's likely-cause explanation.
--
-- The rules that judge a zone (severity, likely cause, confirmation) moved into
-- the satellite microservice, ml/satellite-service. GET /satellite/zones/:id used
-- to recompute the explanation in Node; now the service writes it once and it is
-- stored with the zone, so there is a single source for that text.
--
-- Idempotent: the column is added only if missing, and the backfill touches only
-- rows still without a value.

ALTER TABLE satellite_zones ADD COLUMN IF NOT EXISTS cause_explanation TEXT;

-- Zones drawn before this migration: the same three sentences the rules produce,
-- built from what those rows already store. New rows are written by the service.
UPDATE satellite_zones
   SET cause_explanation = CASE likely_cause
     WHEN 'water_stress' THEN
       'Low canopy moisture (NDMI ' || round(mean_ndmi, 2)::text || ') with sparse vegetation — '
       || 'likely water stress. Check that irrigation is reaching this patch.'
     WHEN 'rapid_decline' THEN
       'Vegetation fell ' || round(ndvi_drop_pct)::int::text || '% since the last pass while moisture '
       || 'is not low — check for pest or disease damage.'
     ELSE
       'Persistently weak growth — possible nutrient deficiency, poor germination or waterlogging.'
   END
 WHERE cause_explanation IS NULL;
