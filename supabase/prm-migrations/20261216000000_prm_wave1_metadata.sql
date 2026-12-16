-- SYSA-798. Add storage only. No login, identity registration or data import.
BEGIN ISOLATION LEVEL READ COMMITTED READ WRITE;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
SET LOCAL search_path = pg_catalog;

DO $preflight$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_proc p JOIN pg_roles r ON r.oid = p.proowner
    WHERE p.oid = 'prm.guard_contact_classification()'::regprocedure
      AND r.rolname = current_user AND (r.rolsuper OR r.rolbypassrls)
      AND p.prosecdef AND p.provolatile = 'v'
      -- Never overwrite a later revision of the classification checks.
      AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') =
          'e4d49dec5fb925ce95fe6dd75a4a15330a41782a9850fe5123cfb90819cb70ed'
      AND EXISTS (
        SELECT FROM pg_trigger WHERE tgrelid = 'prm.contacts'::regclass
          AND tgfoid = p.oid AND tgname = 'contacts_classification_and_clock'
          AND tgenabled IN ('O','A') AND tgtype = 23
      )
  ) OR NOT EXISTS (
    SELECT FROM pg_class WHERE oid = 'prm.contacts'::regclass
      AND relrowsecurity AND relforcerowsecurity
  ) THEN
    RAISE EXCEPTION 'Expected reviewed guard owner and forced contacts RLS';
  END IF;
END;
$preflight$;

CREATE TABLE prm.contact_source_keys (
  contact_key uuid PRIMARY KEY,
  contact_id bigint NOT NULL REFERENCES prm.contacts(id),
  payload_sha256 text NOT NULL CHECK (payload_sha256 COLLATE "C" ~ '^[a-f0-9]{64}$')
);
CREATE INDEX contact_source_keys_contact_idx ON prm.contact_source_keys(contact_id);

CREATE TABLE prm.contact_activity_metadata (
  contact_id bigint NOT NULL REFERENCES prm.contacts(id),
  channel text NOT NULL CHECK (channel IN ('imessage','sms','email','meeting','call')),
  observation_basis text NOT NULL CHECK (observation_basis IN ('direct_message','header_or_roster')),
  first_seen_at timestamptz NOT NULL CHECK (isfinite(first_seen_at)),
  last_seen_at timestamptz NOT NULL CHECK (isfinite(last_seen_at)),
  cadence_days integer CHECK (cadence_days BETWEEN 1 AND 3650),
  event_count bigint NOT NULL CHECK (event_count > 0),
  source_at timestamptz NOT NULL CHECK (isfinite(source_at)),
  payload_sha256 text NOT NULL CHECK (payload_sha256 COLLATE "C" ~ '^[a-f0-9]{64}$'),
  PRIMARY KEY (contact_id, channel, observation_basis),
  CHECK (first_seen_at <= last_seen_at AND last_seen_at <= source_at),
  CHECK (observation_basis <> 'header_or_roster' OR cadence_days IS NULL)
);

ALTER TABLE prm.contact_source_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE prm.contact_source_keys FORCE ROW LEVEL SECURITY;
ALTER TABLE prm.contact_activity_metadata ENABLE ROW LEVEL SECURITY;
ALTER TABLE prm.contact_activity_metadata FORCE ROW LEVEL SECURITY;
REVOKE ALL ON prm.contact_source_keys, prm.contact_activity_metadata
  FROM PUBLIC, anon, service_role, authenticated;

-- Locking as the caller also applies the existing contact ownership policy.
-- The volatile classification guard below scans again after any lock wait.
CREATE FUNCTION prm.guard_wave1_contact() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog
AS $fn$
DECLARE
  kind text;
BEGIN
  IF prm.current_capability() IS DISTINCT FROM 'pat'
     OR current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Wave 1 requires trusted Pat and READ COMMITTED';
  END IF;
  SELECT classification INTO kind FROM prm.contacts WHERE id = NEW.contact_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Contact missing or unavailable';
  END IF;
  IF TG_TABLE_NAME = 'contact_activity_metadata' THEN
    IF kind IS DISTINCT FROM 'professional' THEN
      RAISE EXCEPTION 'Activity requires a professional contact';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.source_at < OLD.source_at THEN
      RAISE EXCEPTION 'Activity source clock cannot regress';
    END IF;
  END IF;
  RETURN NEW;
END;
$fn$;
REVOKE ALL ON FUNCTION prm.guard_wave1_contact() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER source_key_contact BEFORE INSERT ON prm.contact_source_keys
  FOR EACH ROW EXECUTE FUNCTION prm.guard_wave1_contact();
CREATE TRIGGER activity_contact BEFORE INSERT OR UPDATE ON prm.contact_activity_metadata
  FOR EACH ROW EXECUTE FUNCTION prm.guard_wave1_contact();

CREATE OR REPLACE FUNCTION prm.guard_contact_classification() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $fn$
BEGIN
  IF TG_TABLE_SCHEMA <> 'prm' OR TG_TABLE_NAME <> 'contacts'
     OR TG_OP NOT IN ('INSERT', 'UPDATE')
     OR prm.current_capability() IS DISTINCT FROM 'pat'
     OR current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Contact writes require trusted Pat and READ COMMITTED';
  END IF;
  -- UPDATE already holds the same contact row lock taken by Engine publishing.
  -- Scan every derived table under the definer, independent of caller RLS.
  IF TG_OP = 'UPDATE' THEN
    IF OLD.classification = 'professional' AND NEW.classification IN ('family', 'friend') THEN
      IF EXISTS (SELECT 1 FROM prm.contact_activity_metadata WHERE contact_id = OLD.id)
         OR EXISTS (SELECT 1 FROM prm.contact_engine_state WHERE contact_id = OLD.id)
         OR EXISTS (SELECT 1 FROM prm.relationships
                    WHERE source_contact_id = OLD.id OR target_contact_id = OLD.id)
         OR EXISTS (SELECT 1 FROM prm.computed_warm_paths
                    WHERE target_contact_id = OLD.id OR primary_connector_id = OLD.id
                       OR OLD.id = ANY(ordered_contact_ids))
         OR EXISTS (SELECT 1 FROM prm.computed_pitch_resonance WHERE target_contact_id = OLD.id)
         OR EXISTS (SELECT 1 FROM prm.dedupe_candidates
                    WHERE left_contact_id = OLD.id OR right_contact_id = OLD.id) THEN
        RAISE EXCEPTION 'Contact classification blocked by Engine references';
      END IF;
    END IF;
  END IF;
  -- Column grants reject caller assignment; this is CRM time, never Engine time.
  NEW.last_seen := clock_timestamp();
  RETURN NEW;
END;
$fn$;

CREATE POLICY keys_read ON prm.contact_source_keys FOR SELECT TO authenticated
  USING (prm.current_capability() = 'pat' OR
         (prm.current_capability() = 'engine' AND EXISTS (
           SELECT FROM prm.contacts c WHERE c.id = contact_id AND c.classification = 'professional')));
CREATE POLICY keys_insert ON prm.contact_source_keys FOR INSERT TO authenticated
  WITH CHECK (prm.current_capability() = 'pat');
CREATE POLICY metadata_read ON prm.contact_activity_metadata FOR SELECT TO authenticated
  USING (prm.current_capability() IN ('pat','engine') AND EXISTS (
    SELECT FROM prm.contacts c WHERE c.id = contact_id AND c.classification = 'professional'));
CREATE POLICY metadata_insert ON prm.contact_activity_metadata FOR INSERT TO authenticated
  WITH CHECK (prm.current_capability() = 'pat');
CREATE POLICY metadata_update ON prm.contact_activity_metadata FOR UPDATE TO authenticated
  USING (prm.current_capability() = 'pat') WITH CHECK (prm.current_capability() = 'pat');

GRANT SELECT ON prm.contact_source_keys, prm.contact_activity_metadata TO authenticated;
GRANT INSERT (contact_key, contact_id, payload_sha256) ON prm.contact_source_keys TO authenticated;
GRANT INSERT (contact_id, channel, observation_basis, first_seen_at, last_seen_at,
              cadence_days, event_count, source_at, payload_sha256),
      UPDATE (first_seen_at, last_seen_at, cadence_days, event_count, source_at, payload_sha256)
  ON prm.contact_activity_metadata TO authenticated;

-- On a fresh installation the activation fragments grant the same rights later.
-- Do not replay role creation or legacy activation on an already active project.
DO $active$
BEGIN
  IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'prm_pat') THEN
    IF EXISTS (SELECT FROM pg_roles r WHERE r.rolname = 'prm_pat' AND
       (r.rolcanlogin OR r.rolinherit OR r.rolsuper OR r.rolbypassrls OR r.rolcreaterole
        OR r.rolcreatedb OR r.rolreplication OR EXISTS (SELECT FROM pg_auth_members WHERE member=r.oid)))
       OR NOT has_table_privilege('prm_pat','prm.contacts','SELECT') THEN
      RAISE EXCEPTION 'Unexpected restricted runtime role';
    END IF;
    REVOKE ALL ON prm.contact_source_keys, prm.contact_activity_metadata FROM prm_pat;
    REVOKE ALL ON FUNCTION prm.guard_wave1_contact() FROM prm_pat;
    GRANT SELECT ON prm.contact_source_keys, prm.contact_activity_metadata TO prm_pat;
    GRANT INSERT (contact_key, contact_id, payload_sha256) ON prm.contact_source_keys TO prm_pat;
    GRANT INSERT (contact_id, channel, observation_basis, first_seen_at, last_seen_at,
                  cadence_days, event_count, source_at, payload_sha256),
          UPDATE (first_seen_at, last_seen_at, cadence_days, event_count, source_at, payload_sha256)
      ON prm.contact_activity_metadata TO prm_pat;
    ALTER POLICY keys_read ON prm.contact_source_keys TO authenticated, prm_pat;
    ALTER POLICY keys_insert ON prm.contact_source_keys TO authenticated, prm_pat;
    ALTER POLICY metadata_read ON prm.contact_activity_metadata TO authenticated, prm_pat;
    ALTER POLICY metadata_insert ON prm.contact_activity_metadata TO authenticated, prm_pat;
    ALTER POLICY metadata_update ON prm.contact_activity_metadata TO authenticated, prm_pat;
  END IF;
END;
$active$;
COMMIT;
