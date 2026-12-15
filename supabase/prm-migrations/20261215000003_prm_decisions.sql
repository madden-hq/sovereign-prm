-- SYSA-570: append-only decisions; hosted populated runtime tests remain pending.
BEGIN;

DO $bootstrap$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = current_user
                 AND (rolsuper OR rolbypassrls)) THEN
    RAISE EXCEPTION 'PRM decisions require a controlled BYPASSRLS migration owner';
  END IF;
END;
$bootstrap$;

CREATE FUNCTION prm.record_dedupe_decision(
  candidate_id uuid, candidate_version integer, decision text, note text,
  idempotency_key uuid
) RETURNS prm.dedupe_decisions
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $fn$
DECLARE
  existing prm.dedupe_decisions;
  candidate prm.dedupe_candidates;
BEGIN
  IF prm.current_capability() IS DISTINCT FROM 'pat'
     OR current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Decision requires trusted Pat and READ COMMITTED';
  END IF;
  IF $1 IS NULL OR $2 IS NULL OR $3 IS NULL OR $5 IS NULL
     OR $3 NOT IN ('accept', 'reject') OR length($4) > 4000 THEN
    RAISE EXCEPTION 'Invalid decision parameters';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('prm:decision:' || $5::text, 0));
  -- Replay precedes candidate freshness checks, including after newer publication.
  SELECT d.* INTO existing FROM prm.dedupe_decisions AS d
  WHERE d.idempotency_key = $5;
  IF FOUND THEN
    IF existing.actor_id IS NOT DISTINCT FROM auth.uid()
       AND existing.candidate_id = $1 AND existing.candidate_version = $2
       AND existing.decision = $3 AND existing.note IS NOT DISTINCT FROM $4 THEN
      RETURN existing;
    END IF;
    RAISE EXCEPTION 'Conflicting decision idempotency key';
  END IF;
  SELECT c.* INTO candidate FROM prm.dedupe_candidates AS c
  WHERE c.id = $1 AND c.candidate_version = $2;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Unknown candidate or version';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'prm:pair:' || candidate.left_contact_id::text || ':' || candidate.right_contact_id::text, 0));
  -- Separate VOLATILE statement obtains a fresh READ COMMITTED snapshot after wait.
  IF $2 IS DISTINCT FROM (
    SELECT max(c.candidate_version) FROM prm.dedupe_candidates AS c
    WHERE c.left_contact_id = candidate.left_contact_id
      AND c.right_contact_id = candidate.right_contact_id
  ) THEN
    RAISE EXCEPTION 'Stale candidate version';
  END IF;
  INSERT INTO prm.dedupe_decisions
    (candidate_id, candidate_version, decision, note, idempotency_key)
  VALUES ($1, $2, $3, $4, $5) RETURNING * INTO existing;
  RETURN existing;
END;
$fn$;

CREATE FUNCTION prm.lock_candidate_pair() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $fn$
BEGIN
  IF TG_TABLE_SCHEMA <> 'prm' OR TG_TABLE_NAME <> 'dedupe_candidates'
     OR TG_OP <> 'INSERT'
     OR prm.current_capability() IS DISTINCT FROM 'engine'
     OR current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Candidate publication requires trusted Engine and READ COMMITTED';
  END IF;
  IF NEW.left_contact_id IS NULL OR NEW.right_contact_id IS NULL
     OR NEW.left_contact_id >= NEW.right_contact_id THEN
    RAISE EXCEPTION 'Invalid canonical candidate pair';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'prm:pair:' || NEW.left_contact_id::text || ':' || NEW.right_contact_id::text, 0));
  RETURN NEW;
END;
$fn$;

CREATE TRIGGER dedupe_candidates_pair_lock BEFORE INSERT ON prm.dedupe_candidates
FOR EACH ROW EXECUTE FUNCTION prm.lock_candidate_pair();

CREATE FUNCTION prm.dismiss_path(path_id uuid, reason text)
RETURNS prm.dismissed_paths
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $fn$
DECLARE
  path prm.computed_warm_paths;
  existing prm.dismissed_paths;
  signature text;
  ids bigint[];
  contact_row record;
  locked_count integer := 0;
BEGIN
  IF prm.current_capability() IS DISTINCT FROM 'pat'
     OR current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Dismissal requires trusted Pat and READ COMMITTED';
  END IF;
  IF $1 IS NULL OR length($2) > 4000 THEN
    RAISE EXCEPTION 'Invalid dismissal parameters';
  END IF;
  SELECT p.* INTO path FROM prm.computed_warm_paths AS p
  WHERE p.id = $1 FOR UPDATE OF p;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Unknown path';
  END IF;
  ids := path.ordered_contact_ids || ARRAY[path.target_contact_id, path.primary_connector_id];
  FOR contact_row IN
    SELECT c.id, c.classification FROM prm.contacts AS c
    WHERE c.id = ANY(ids) ORDER BY c.id FOR UPDATE OF c
  LOOP
    locked_count := locked_count + 1;
    IF contact_row.classification IS DISTINCT FROM 'professional' THEN
      RAISE EXCEPTION 'Dismissal requires professional path contacts';
    END IF;
  END LOOP;
  IF locked_count <> (SELECT count(DISTINCT x.id) FROM unnest(ids) AS x(id))
     OR EXISTS (SELECT 1 FROM unnest(ids) AS x(id) WHERE x.id IS NULL) THEN
    RAISE EXCEPTION 'Unknown or null path contact';
  END IF;
  signature := jsonb_build_array(path.ordered_contact_ids, path.ordered_edge_types)::text;
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'prm:dismiss:' || path.target_contact_id::text || ':' || signature, 0));
  SELECT d.* INTO existing FROM prm.dismissed_paths AS d
  WHERE d.target_contact_id = path.target_contact_id AND d.path_signature = signature;
  IF FOUND THEN
    IF existing.actor_id IS NOT DISTINCT FROM auth.uid()
       AND existing.reason IS NOT DISTINCT FROM $2 THEN
      RETURN existing;
    END IF;
    RAISE EXCEPTION 'Conflicting path dismissal';
  END IF;
  INSERT INTO prm.dismissed_paths (target_contact_id, path_signature, reason)
  VALUES (path.target_contact_id, signature, $2) RETURNING * INTO existing;
  RETURN existing;
END;
$fn$;

REVOKE ALL ON FUNCTION prm.record_dedupe_decision(uuid, integer, text, text, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION prm.lock_candidate_pair()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION prm.dismiss_path(uuid, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION prm.record_dedupe_decision(uuid, integer, text, text, uuid)
  TO authenticated;
GRANT EXECUTE ON FUNCTION prm.dismiss_path(uuid, text) TO authenticated;

COMMIT;
