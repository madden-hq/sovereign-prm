-- SYSA-805. Pat-only append operations with no application writes to ledgers.
BEGIN ISOLATION LEVEL READ COMMITTED READ WRITE;
SET LOCAL statement_timeout='30s';
SET LOCAL lock_timeout='5s';
SET LOCAL search_path=pg_catalog;

ALTER TABLE prm.dedupe_decisions
  ADD COLUMN survivor_contact_id bigint REFERENCES prm.contacts(id),
  ADD CHECK (decision='accept' OR survivor_contact_id IS NULL);
-- Historical v1 accepts remain unresolved. NOT VALID still enforces all new rows.
ALTER TABLE prm.dedupe_decisions ADD CONSTRAINT decision_direction
  CHECK ((decision='accept')=(survivor_contact_id IS NOT NULL)) NOT VALID;
ALTER TABLE prm.dismissed_paths
  ADD COLUMN path_id uuid UNIQUE,
  ADD COLUMN generation_id uuid,
  ADD COLUMN ordered_contact_ids bigint[],
  ADD COLUMN ordered_edge_types text[],
  ADD FOREIGN KEY(path_id,generation_id) REFERENCES prm.computed_warm_paths(id,generation_id);
ALTER TABLE prm.dismissed_paths ADD CONSTRAINT exact_dismissal
  CHECK (path_id IS NOT NULL AND generation_id IS NOT NULL AND ordered_contact_ids IS NOT NULL
    AND ordered_edge_types IS NOT NULL AND path_signature=jsonb_build_array(
      ordered_contact_ids,ordered_edge_types)::text) NOT VALID;

CREATE VIEW prm.approval_input WITH (security_invoker=true) AS
 SELECT NULL::uuid atom_id,NULL::text content_sha256,NULL::text source_deck_sha256,
        NULL::text action,NULL::uuid idempotency_key,NULL::prm.pitch_atom_approval_events receipt WHERE false;
CREATE VIEW prm.decision_input WITH (security_invoker=true) AS
 SELECT NULL::uuid candidate_id,NULL::integer candidate_version,NULL::text decision,NULL::text note,
        NULL::uuid idempotency_key,NULL::bigint survivor_contact_id,NULL::prm.dedupe_decisions receipt WHERE false;
CREATE VIEW prm.dismissal_input WITH (security_invoker=true) AS
 SELECT NULL::uuid path_id,NULL::uuid expected_generation_id,NULL::text reason,
        NULL::prm.dismissed_paths receipt WHERE false;

CREATE FUNCTION prm.guard_approval() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog SET lock_timeout='5s' AS $$
DECLARE
  e prm.pitch_atom_approval_events;
BEGIN
  IF TG_RELID<>'prm.approval_input'::regclass OR TG_OP<>'INSERT'
     OR prm.current_capability() IS DISTINCT FROM 'pat'
     OR current_setting('transaction_isolation')<>'read committed'
     OR (SELECT setting::integer FROM pg_settings WHERE name='statement_timeout') NOT BETWEEN 1 AND 30000
     OR NEW.action IS NULL OR NEW.action NOT IN ('approve','revoke') OR NEW.idempotency_key IS NULL
  THEN RAISE EXCEPTION 'Invalid approval request'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('prm:approval:'||NEW.idempotency_key::text,0));
  SELECT ev.* INTO e FROM prm.pitch_atom_requests r JOIN prm.pitch_atom_approval_events ev
    ON ev.id=r.event_id WHERE r.idempotency_key=NEW.idempotency_key;
  IF FOUND THEN
    IF (e.actor_id,e.atom_id,e.content_sha256,e.source_deck_sha256,e.action)
       IS DISTINCT FROM (auth.uid(),NEW.atom_id,NEW.content_sha256,NEW.source_deck_sha256,NEW.action)
    THEN RAISE EXCEPTION 'Conflicting approval key'; END IF;
  ELSE
    PERFORM id FROM prm.pitch_atoms WHERE id=NEW.atom_id AND content_sha256=NEW.content_sha256
      AND source_deck_sha256=NEW.source_deck_sha256 FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Unknown atom content or deck'; END IF;
    SELECT * INTO e FROM prm.pitch_atom_approval_events WHERE atom_id=NEW.atom_id
      ORDER BY revision DESC LIMIT 1;
    IF NOT FOUND OR NEW.action<>'approve' OR e.action<>'approve' OR e.actor_id<>auth.uid() THEN
      INSERT INTO prm.pitch_atom_approval_events(
        actor_id,atom_id,content_sha256,source_deck_sha256,action,idempotency_key,revision)
      VALUES(auth.uid(),NEW.atom_id,NEW.content_sha256,NEW.source_deck_sha256,
             NEW.action,NEW.idempotency_key,coalesce(e.revision,0)+1) RETURNING * INTO e;
    END IF;
    INSERT INTO prm.pitch_atom_requests VALUES(NEW.idempotency_key,e.id);
  END IF;
  NEW.receipt:=e;
  RETURN NEW;
END $$;

CREATE FUNCTION prm.guard_decision() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog SET lock_timeout='5s' AS $$
DECLARE
  d prm.dedupe_decisions;
  c prm.dedupe_candidates;
BEGIN
  IF TG_RELID<>'prm.decision_input'::regclass OR TG_OP<>'INSERT'
     OR prm.current_capability() IS DISTINCT FROM 'pat'
     OR current_setting('transaction_isolation')<>'read committed'
     OR (SELECT setting::integer FROM pg_settings WHERE name='statement_timeout') NOT BETWEEN 1 AND 30000
     OR NEW.idempotency_key IS NULL OR NEW.decision IS NULL OR NEW.decision NOT IN ('accept','reject')
     OR length(NEW.note)>4000
  THEN RAISE EXCEPTION 'Invalid decision request'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('prm:decision:'||NEW.idempotency_key::text,0));
  SELECT * INTO d FROM prm.dedupe_decisions WHERE idempotency_key=NEW.idempotency_key;
  IF FOUND THEN
    IF (d.actor_id,d.candidate_id,d.candidate_version,d.decision,d.note,d.survivor_contact_id)
       IS DISTINCT FROM (auth.uid(),NEW.candidate_id,NEW.candidate_version,NEW.decision,
                         NEW.note,NEW.survivor_contact_id)
    THEN RAISE EXCEPTION 'Conflicting decision key'; END IF;
  ELSE
    SELECT * INTO c FROM prm.dedupe_candidates WHERE id=NEW.candidate_id
      AND candidate_version=NEW.candidate_version;
    IF NOT FOUND OR (NEW.decision='accept')<>(NEW.survivor_contact_id IS NOT NULL)
       OR NEW.survivor_contact_id NOT IN (c.left_contact_id,c.right_contact_id)
    THEN RAISE EXCEPTION 'Unknown candidate or invalid survivor'; END IF;
    -- Candidate BEFORE INSERT triggers take the pair lock before contact locks.
    PERFORM pg_advisory_xact_lock(hashtextextended(
      'prm:pair:'||c.left_contact_id::text||':'||c.right_contact_id::text,0));
    PERFORM prm.lock_professional(ARRAY[c.left_contact_id,c.right_contact_id]);
    IF NEW.candidate_version IS DISTINCT FROM (SELECT max(candidate_version)
        FROM prm.dedupe_candidates WHERE left_contact_id=c.left_contact_id AND right_contact_id=c.right_contact_id)
    THEN RAISE EXCEPTION 'Stale candidate version'; END IF;
    INSERT INTO prm.dedupe_decisions(candidate_id,candidate_version,decision,note,idempotency_key,survivor_contact_id)
    VALUES(NEW.candidate_id,NEW.candidate_version,NEW.decision,NEW.note,NEW.idempotency_key,NEW.survivor_contact_id)
    RETURNING * INTO d;
  END IF;
  NEW.receipt:=d;
  RETURN NEW;
END $$;

CREATE FUNCTION prm.guard_dismissal() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog SET lock_timeout='5s' AS $$
DECLARE
  d prm.dismissed_paths;
  p prm.computed_warm_paths;
BEGIN
  IF TG_RELID<>'prm.dismissal_input'::regclass OR TG_OP<>'INSERT'
     OR prm.current_capability() IS DISTINCT FROM 'pat'
     OR current_setting('transaction_isolation')<>'read committed'
     OR (SELECT setting::integer FROM pg_settings WHERE name='statement_timeout') NOT BETWEEN 1 AND 30000
     OR NEW.path_id IS NULL OR NEW.expected_generation_id IS NULL OR length(NEW.reason)>4000
  THEN RAISE EXCEPTION 'Invalid dismissal request'; END IF;
  PERFORM pg_advisory_xact_lock(805,1);
  SELECT * INTO d FROM prm.dismissed_paths WHERE path_id=NEW.path_id;
  IF FOUND THEN
    IF (d.actor_id,d.generation_id,d.reason)
       IS DISTINCT FROM (auth.uid(),NEW.expected_generation_id,NEW.reason)
    THEN RAISE EXCEPTION 'Conflicting dismissal'; END IF;
  ELSE
    SELECT w.* INTO p FROM prm.computed_warm_paths w JOIN prm.snapshot_head h USING(generation_id)
      WHERE w.id=NEW.path_id AND w.generation_id=NEW.expected_generation_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Stale dismissal'; END IF;
    PERFORM prm.lock_professional(p.ordered_contact_ids);
    INSERT INTO prm.dismissed_paths(target_contact_id,path_signature,reason,path_id,generation_id,
      ordered_contact_ids,ordered_edge_types)
    VALUES(p.target_contact_id,jsonb_build_array(p.ordered_contact_ids,p.ordered_edge_types)::text,
           NEW.reason,p.id,p.generation_id,p.ordered_contact_ids,p.ordered_edge_types)
    RETURNING * INTO d;
  END IF;
  NEW.receipt:=d;
  RETURN NEW;
END $$;
CREATE TRIGGER approval_request INSTEAD OF INSERT ON prm.approval_input
  FOR EACH ROW EXECUTE FUNCTION prm.guard_approval();
CREATE TRIGGER decision_request INSTEAD OF INSERT ON prm.decision_input
  FOR EACH ROW EXECUTE FUNCTION prm.guard_decision();
CREATE TRIGGER dismissal_request INSTEAD OF INSERT ON prm.dismissal_input
  FOR EACH ROW EXECUTE FUNCTION prm.guard_dismissal();

CREATE FUNCTION prm.record_pitch_atom_approval_v1(atom_id uuid,content_sha256 text,
  source_deck_sha256 text,action text,idempotency_key uuid)
RETURNS prm.pitch_atom_approval_events LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
  INSERT INTO prm.approval_input(atom_id,content_sha256,source_deck_sha256,action,idempotency_key)
    VALUES($1,$2,$3,$4,$5) RETURNING receipt
$$;
CREATE FUNCTION prm.record_dedupe_decision_v2(candidate_id uuid,candidate_version integer,decision text,
  note text,idempotency_key uuid,survivor_contact_id bigint)
RETURNS prm.dedupe_decisions LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
  INSERT INTO prm.decision_input(candidate_id,candidate_version,decision,note,idempotency_key,survivor_contact_id)
    VALUES($1,$2,$3,$4,$5,$6) RETURNING receipt
$$;
CREATE OR REPLACE FUNCTION prm.record_dedupe_decision(candidate_id uuid,candidate_version integer,
  decision text,note text,idempotency_key uuid)
RETURNS prm.dedupe_decisions LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
  SELECT prm.record_dedupe_decision_v2($1,$2,$3,$4,$5,NULL)
$$;
CREATE FUNCTION prm.dismiss_path_v2(path_id uuid,expected_generation_id uuid,reason text)
RETURNS prm.dismissed_paths LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
  INSERT INTO prm.dismissal_input(path_id,expected_generation_id,reason) VALUES($1,$2,$3) RETURNING receipt
$$;
CREATE OR REPLACE FUNCTION prm.dismiss_path(path_id uuid,reason text)
RETURNS prm.dismissed_paths LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
  RAISE EXCEPTION 'Use dismiss_path_v2 with the displayed generation';
END $$;

REVOKE ALL ON prm.approval_input,prm.decision_input,prm.dismissal_input
  FROM PUBLIC,anon,service_role,authenticated;
REVOKE ALL ON FUNCTION prm.guard_approval(),prm.guard_decision(),prm.guard_dismissal(),
  prm.record_pitch_atom_approval_v1(uuid,text,text,text,uuid),
  prm.record_dedupe_decision_v2(uuid,integer,text,text,uuid,bigint),prm.dismiss_path_v2(uuid,uuid,text)
  FROM PUBLIC,anon,service_role,authenticated;
GRANT EXECUTE ON FUNCTION prm.record_pitch_atom_approval_v1(uuid,text,text,text,uuid),
  prm.record_dedupe_decision_v2(uuid,integer,text,text,uuid,bigint),prm.dismiss_path_v2(uuid,uuid,text)
  TO authenticated;
GRANT INSERT(atom_id,content_sha256,source_deck_sha256,action,idempotency_key),
  SELECT(receipt) ON prm.approval_input TO authenticated;
GRANT INSERT(candidate_id,candidate_version,decision,note,idempotency_key,survivor_contact_id),
  SELECT(receipt) ON prm.decision_input TO authenticated;
GRANT INSERT(path_id,expected_generation_id,reason),SELECT(receipt) ON prm.dismissal_input TO authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT FROM pg_roles WHERE rolname='prm_pat') THEN
    GRANT EXECUTE ON FUNCTION prm.record_pitch_atom_approval_v1(uuid,text,text,text,uuid),
      prm.record_dedupe_decision_v2(uuid,integer,text,text,uuid,bigint),prm.dismiss_path_v2(uuid,uuid,text)
      TO prm_pat;
    GRANT INSERT(atom_id,content_sha256,source_deck_sha256,action,idempotency_key),
      SELECT(receipt) ON prm.approval_input TO prm_pat;
    GRANT INSERT(candidate_id,candidate_version,decision,note,idempotency_key,survivor_contact_id),
      SELECT(receipt) ON prm.decision_input TO prm_pat;
    GRANT INSERT(path_id,expected_generation_id,reason),SELECT(receipt) ON prm.dismissal_input TO prm_pat;
  END IF;
END $$;
COMMIT;
