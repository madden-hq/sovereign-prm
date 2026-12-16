-- SYSA-805. Offline migration only. No configuration is registered here.
BEGIN ISOLATION LEVEL READ COMMITTED READ WRITE;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
SET LOCAL search_path = pg_catalog;

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc p JOIN pg_roles r ON p.proowner=r.oid
    WHERE p.oid='prm.guard_contact_classification()'::regprocedure AND p.prosecdef
      AND r.rolname=current_user AND (r.rolsuper OR r.rolbypassrls)
      AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')=
        '598a3f1e87c1bb3c9857b141a293718ee4ee18393f5fac3c611f2eb8c44ad7cc'
      AND EXISTS (SELECT FROM pg_trigger WHERE tgrelid='prm.contacts'::regclass
        AND tgfoid=p.oid AND tgname='contacts_classification_and_clock'
        AND tgenabled IN ('O','A') AND tgtype=23))
    OR EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated' AND
       (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication))
    OR EXISTS (SELECT FROM pg_class WHERE relnamespace='prm'::regnamespace AND relkind='r'
       AND (NOT relrowsecurity OR NOT relforcerowsecurity))
    OR EXISTS (SELECT FROM pg_roles r WHERE rolname='prm_pat' AND
      (rolcanlogin OR rolinherit OR rolbypassrls OR rolsuper OR rolcreaterole OR rolcreatedb
       OR rolreplication OR EXISTS (SELECT FROM pg_auth_members WHERE member=r.oid)))
  THEN RAISE EXCEPTION 'Expected reviewed Wave 1 owner and restricted roles'; END IF;
  IF EXISTS (SELECT FROM prm.computed_warm_paths)
     OR EXISTS (SELECT FROM prm.computed_pitch_resonance)
     OR EXISTS (SELECT FROM prm.pitch_atoms) THEN
    RAISE EXCEPTION 'Legacy rows need a separately reviewed retained generation and deck provenance';
  END IF;
END $$;

-- Restricted JCS domain. All object keys in admitted documents are fixed ASCII.
-- Rank/count are the only numbers. Bigints, fractional scores and clocks use strings.
CREATE FUNCTION prm.phase3_bytes(j jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE STRICT SET search_path=pg_catalog AS $$
BEGIN
  CASE jsonb_typeof(j)
    WHEN 'object' THEN RETURN (SELECT '{'||coalesce(string_agg(
      to_jsonb(key)::text||':'||prm.phase3_bytes(value),',' ORDER BY key COLLATE "C"),'')||'}'
      FROM jsonb_each(j));
    WHEN 'array' THEN RETURN (SELECT '['||coalesce(string_agg(
      prm.phase3_bytes(value),',' ORDER BY ordinality),'')||']'
      FROM jsonb_array_elements(j) WITH ORDINALITY);
    WHEN 'number' THEN
      IF j::text !~ '^[0-5]$' THEN RAISE EXCEPTION 'Noncanonical number'; END IF;
      RETURN j::text;
    ELSE RETURN j::text;
  END CASE;
END $$;
CREATE FUNCTION prm.phase3_hash(j jsonb) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog AS $$
  SELECT encode(sha256(convert_to(prm.phase3_bytes(j),'UTF8')),'hex')
$$;
CREATE FUNCTION prm.utc_stamp(t timestamptz) RETURNS text
LANGUAGE sql STABLE STRICT SET search_path=pg_catalog AS $$
  SELECT to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
$$;
CREATE FUNCTION prm.clean_claim(s text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
  SELECT length(s) BETWEEN 1 AND 280 AND btrim(s)<>''
    AND s !~* '([[:cntrl:]]|@|://|(^|[[:space:]])(private|confidential)([[:space:]:]|$)|(^|[[:space:]])(body|from|subject|message|to)[[:space:]]*:)'
$$;
ALTER TABLE prm.pitch_atoms
  ADD COLUMN source_deck_sha256 text NOT NULL CHECK (source_deck_sha256 COLLATE "C" ~ '^[a-f0-9]{64}$'),
  ADD COLUMN content_sha256 text NOT NULL,
  ADD UNIQUE(id,content_sha256,source_deck_sha256);
DROP POLICY pitch_atoms_update ON prm.pitch_atoms;
REVOKE INSERT,UPDATE ON prm.pitch_atoms FROM authenticated;
GRANT INSERT(id,slug,category,title,claim_summary,proof_points,source_deck_sha256)
  ON prm.pitch_atoms TO authenticated;
CREATE FUNCTION prm.stamp_atom() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog SET lock_timeout='5s' AS $$
BEGIN
  IF TG_RELID <> 'prm.pitch_atoms'::regclass OR TG_OP <> 'INSERT'
    OR prm.current_capability() IS DISTINCT FROM 'engine'
    OR current_setting('transaction_isolation')<>'read committed'
    OR (SELECT setting::integer FROM pg_settings WHERE name='statement_timeout') NOT BETWEEN 1 AND 30000
    OR NEW.slug COLLATE "C" !~ '^[a-z0-9][a-z0-9-]{0,119}$'
    OR length(NEW.title)>120 OR NOT prm.clean_claim(NEW.title)
    OR NOT prm.clean_claim(NEW.claim_summary) OR cardinality(NEW.proof_points)>8
    OR EXISTS (SELECT FROM unnest(NEW.proof_points) s WHERE NOT prm.clean_claim(s))
  THEN RAISE EXCEPTION 'Invalid atom draft'; END IF;
  NEW.computed_at := clock_timestamp();
  NEW.content_sha256 := prm.phase3_hash(jsonb_build_object(
    'schema_version','prm.pitch-atom.v1','id',NEW.id,'slug',NEW.slug,'category',NEW.category,
    'title',NEW.title,'claim_summary',NEW.claim_summary,'ordered_proof_points',NEW.proof_points,
    'source_deck_sha256',NEW.source_deck_sha256));
  RETURN NEW;
END $$;
CREATE TRIGGER atom_stamp BEFORE INSERT OR UPDATE ON prm.pitch_atoms
  FOR EACH ROW EXECUTE FUNCTION prm.stamp_atom();

CREATE TABLE prm.pitch_atom_approval_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id uuid NOT NULL REFERENCES prm.trusted_identities(user_id),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  atom_id uuid NOT NULL,
  content_sha256 text NOT NULL,
  source_deck_sha256 text NOT NULL,
  action text NOT NULL CHECK (action IN ('approve','revoke')),
  idempotency_key uuid NOT NULL UNIQUE,
  revision bigint NOT NULL CHECK (revision>0),
  UNIQUE(atom_id,revision), UNIQUE(id,atom_id,content_sha256),
  FOREIGN KEY(atom_id,content_sha256,source_deck_sha256)
    REFERENCES prm.pitch_atoms(id,content_sha256,source_deck_sha256)
);
CREATE TABLE prm.pitch_atom_requests (
  idempotency_key uuid PRIMARY KEY,
  event_id uuid NOT NULL REFERENCES prm.pitch_atom_approval_events(id)
);

-- Installation pins actual membership and event IDs alongside opaque manifest
-- digests. Public URI+excerpt must be explicitly admitted as a pair.
CREATE TABLE prm.publication_authorizations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  installation bigint GENERATED ALWAYS AS IDENTITY UNIQUE NOT NULL,
  stream_key text NOT NULL CHECK (stream_key='phase3-v1'),
  actor_id uuid NOT NULL REFERENCES prm.trusted_identities(user_id),
  publisher_commit_sha text NOT NULL CHECK (publisher_commit_sha COLLATE "C" ~ '^[a-f0-9]{40}$'),
  schema_commit_sha text NOT NULL CHECK (schema_commit_sha COLLATE "C" ~ '^[a-f0-9]{40}$'),
  identity_manifest_sha256 text NOT NULL CHECK (identity_manifest_sha256 COLLATE "C" ~ '^[a-f0-9]{64}$'),
  cohort_manifest_sha256 text NOT NULL CHECK (cohort_manifest_sha256 COLLATE "C" ~ '^[a-f0-9]{64}$'),
  approval_manifest_sha256 text NOT NULL CHECK (approval_manifest_sha256 COLLATE "C" ~ '^[a-f0-9]{64}$'),
  review_receipt_sha256 text NOT NULL CHECK (review_receipt_sha256 COLLATE "C" ~ '^[a-f0-9]{64}$'),
  evidence_permalink text NOT NULL CHECK (length(evidence_permalink)<512 AND evidence_permalink
    COLLATE "C" ~ '^https://github[.]com/madden-hq/[A-Za-z0-9_-]+/blob/[a-f0-9]{40}/[A-Za-z0-9_./-]+$'),
  ego_contact_id bigint NOT NULL REFERENCES prm.contacts(id),
  target_ids bigint[] NOT NULL CHECK (prm.valid_array(target_ids,true) AND cardinality(target_ids)<=189),
  member_ids bigint[] NOT NULL CHECK (prm.valid_array(member_ids,true) AND cardinality(member_ids)<=10000),
  approval_ids uuid[] NOT NULL CHECK (prm.valid_array(approval_ids,true) AND cardinality(approval_ids)<=4096),
  public_evidence_sha256 text[] NOT NULL DEFAULT '{}' CHECK (prm.valid_array(public_evidence_sha256,true)),
  max_database_bytes bigint NOT NULL CHECK (max_database_bytes BETWEEN 1 AND 99999999),
  max_revision bigint NOT NULL CHECK (max_revision>0),
  CHECK (ego_contact_id=ANY(member_ids) AND NOT ego_contact_id=ANY(target_ids)
         AND target_ids <@ member_ids AND 0<ALL(member_ids))
);
CREATE TABLE prm.snapshot_generations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  stream_key text NOT NULL CHECK (stream_key='phase3-v1'),
  revision bigint NOT NULL CHECK (revision>0),
  expected_generation_id uuid REFERENCES prm.snapshot_generations(id),
  idempotency_key uuid UNIQUE NOT NULL,
  authorization_id uuid NOT NULL REFERENCES prm.publication_authorizations(id),
  payload_sha256 text NOT NULL CHECK (payload_sha256 COLLATE "C" ~ '^[a-f0-9]{64}$'),
  publisher_commit_sha text NOT NULL,
  schema_commit_sha text NOT NULL,
  identity_manifest_sha256 text NOT NULL,
  cohort_manifest_sha256 text NOT NULL,
  approval_manifest_sha256 text NOT NULL,
  source_at timestamptz NOT NULL CHECK (isfinite(source_at)),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  actor_id uuid NOT NULL REFERENCES prm.trusted_identities(user_id),
  sealed_at timestamptz,
  activated_at timestamptz,
  UNIQUE(stream_key,revision), UNIQUE(stream_key,id,revision)
);
CREATE TABLE prm.snapshot_targets (
  generation_id uuid NOT NULL REFERENCES prm.snapshot_generations(id),
  target_contact_id bigint NOT NULL REFERENCES prm.contacts(id),
  path_count smallint NOT NULL CHECK (path_count BETWEEN 0 AND 5),
  resonance_count smallint NOT NULL CHECK (resonance_count BETWEEN 0 AND 3),
  PRIMARY KEY(generation_id,target_contact_id)
);
CREATE TABLE prm.snapshot_head (
  stream_key text PRIMARY KEY,
  generation_id uuid NOT NULL,
  revision bigint NOT NULL,
  activated_at timestamptz NOT NULL,
  FOREIGN KEY(stream_key,generation_id,revision) REFERENCES prm.snapshot_generations(stream_key,id,revision)
);
ALTER TABLE prm.computed_warm_paths
  DROP CONSTRAINT computed_warm_paths_target_contact_id_path_rank_key,
  ADD COLUMN generation_id uuid NOT NULL,
  ADD FOREIGN KEY(generation_id,target_contact_id) REFERENCES prm.snapshot_targets,
  ADD UNIQUE(generation_id,target_contact_id,path_rank),
  ADD UNIQUE(generation_id,target_contact_id,ordered_contact_ids,ordered_edge_types),
  ADD UNIQUE(id,generation_id);
ALTER TABLE prm.computed_pitch_resonance
  DROP CONSTRAINT computed_pitch_resonance_target_contact_id_resonance_rank_key,
  DROP CONSTRAINT computed_pitch_resonance_target_contact_id_category_key,
  DROP CONSTRAINT computed_pitch_resonance_target_contact_id_pitch_atom_id_key,
  ADD COLUMN generation_id uuid NOT NULL,
  ADD COLUMN content_sha256 text NOT NULL,
  ADD COLUMN approval_event_id uuid NOT NULL,
  ADD FOREIGN KEY(approval_event_id,pitch_atom_id,content_sha256)
    REFERENCES prm.pitch_atom_approval_events(id,atom_id,content_sha256),
  ADD FOREIGN KEY(generation_id,target_contact_id) REFERENCES prm.snapshot_targets,
  ADD UNIQUE(generation_id,target_contact_id,resonance_rank),
  ADD UNIQUE(generation_id,target_contact_id,category),
  ADD UNIQUE(generation_id,target_contact_id,pitch_atom_id);
REVOKE INSERT,UPDATE ON prm.computed_warm_paths,prm.computed_pitch_resonance FROM authenticated;
DROP POLICY computed_warm_paths_insert ON prm.computed_warm_paths;
DROP POLICY computed_warm_paths_update ON prm.computed_warm_paths;
DROP POLICY computed_pitch_resonance_insert ON prm.computed_pitch_resonance;
DROP POLICY computed_pitch_resonance_update ON prm.computed_pitch_resonance;

-- All-contact locking precedes any atom lock. Only migration-owned triggers
-- can call these private invoker functions.
CREATE FUNCTION prm.lock_professional(ids bigint[]) RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog AS $$
DECLARE n integer;
BEGIN
  PERFORM id FROM prm.contacts WHERE id=ANY(ids) ORDER BY id FOR UPDATE;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>cardinality(ids) OR EXISTS (SELECT FROM prm.contacts
      WHERE id=ANY(ids) AND classification IS DISTINCT FROM 'professional')
  THEN RAISE EXCEPTION 'Missing or nonprofessional identity'; END IF;
END $$;
CREATE FUNCTION prm.guard_installation() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog SET lock_timeout='5s' AS $$
BEGIN
  IF TG_RELID<>'prm.publication_authorizations'::regclass OR TG_OP<>'INSERT'
    OR (SELECT setting::integer FROM pg_settings WHERE name='statement_timeout') NOT BETWEEN 1 AND 30000
    OR current_setting('transaction_isolation')<>'read committed'
  THEN RAISE EXCEPTION 'Immutable authorization'; END IF;
  PERFORM pg_advisory_xact_lock(805,1);
  PERFORM prm.lock_professional(NEW.member_ids);
  PERFORM id FROM prm.pitch_atoms WHERE id IN (SELECT atom_id
    FROM prm.pitch_atom_approval_events WHERE id=ANY(NEW.approval_ids)) ORDER BY id FOR UPDATE;
  IF NOT EXISTS (SELECT FROM prm.trusted_identities WHERE user_id=NEW.actor_id AND capability='engine')
    OR NEW.installation <= (SELECT max(installation) FROM prm.publication_authorizations)
    OR cardinality(NEW.public_evidence_sha256)>4096
    OR EXISTS (SELECT FROM unnest(NEW.public_evidence_sha256) h WHERE h COLLATE "C" !~ '^[a-f0-9]{64}$')
    OR NEW.target_ids<>ARRAY(SELECT unnest(NEW.target_ids) ORDER BY 1)
    OR EXISTS (SELECT FROM unnest(NEW.approval_ids) e WHERE NOT EXISTS
       (SELECT FROM prm.pitch_atom_approval_events ev WHERE ev.id=e AND ev.action='approve'
         AND NOT EXISTS (SELECT FROM prm.pitch_atom_approval_events later
           WHERE later.atom_id=ev.atom_id AND later.revision>ev.revision)))
    OR EXISTS (SELECT FROM prm.publication_authorizations a WHERE
       (a.cohort_manifest_sha256=NEW.cohort_manifest_sha256 AND a.target_ids<>NEW.target_ids)
       OR (a.identity_manifest_sha256=NEW.identity_manifest_sha256 AND
           (a.ego_contact_id<>NEW.ego_contact_id OR a.member_ids<>NEW.member_ids))
       OR (a.approval_manifest_sha256=NEW.approval_manifest_sha256 AND
           (a.approval_ids<>NEW.approval_ids OR a.public_evidence_sha256<>NEW.public_evidence_sha256)))
  THEN RAISE EXCEPTION 'Invalid or conflicting installation'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER guard_installation BEFORE INSERT OR UPDATE OR DELETE ON prm.publication_authorizations
  FOR EACH ROW EXECUTE FUNCTION prm.guard_installation();
CREATE FUNCTION prm.guard_snapshot_identity() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
  IF TG_RELID<>'prm.contacts'::regclass OR (NEW.classification<>'professional' AND
    (EXISTS (SELECT FROM prm.publication_authorizations WHERE OLD.id=ANY(member_ids))
     OR EXISTS (SELECT FROM prm.snapshot_targets WHERE target_contact_id=OLD.id)))
  THEN RAISE EXCEPTION 'Contact classification blocked by retained snapshot'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER snapshot_identity BEFORE UPDATE OF classification ON prm.contacts
  FOR EACH ROW EXECUTE FUNCTION prm.guard_snapshot_identity();

CREATE FUNCTION prm.guard_snapshot_child() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(805,1);
  IF TG_OP<>'INSERT' OR TG_RELID NOT IN ('prm.snapshot_targets'::regclass,
     'prm.computed_warm_paths'::regclass,'prm.computed_pitch_resonance'::regclass)
     OR NOT EXISTS (SELECT FROM prm.snapshot_generations WHERE id=NEW.generation_id AND sealed_at IS NULL)
  THEN RAISE EXCEPTION 'Immutable or sealed snapshot'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER snapshot_target_guard BEFORE INSERT OR UPDATE OR DELETE ON prm.snapshot_targets
  FOR EACH ROW EXECUTE FUNCTION prm.guard_snapshot_child();
CREATE TRIGGER snapshot_path_guard BEFORE INSERT OR UPDATE OR DELETE ON prm.computed_warm_paths
  FOR EACH ROW EXECUTE FUNCTION prm.guard_snapshot_child();
CREATE TRIGGER snapshot_resonance_guard BEFORE INSERT OR UPDATE OR DELETE ON prm.computed_pitch_resonance
  FOR EACH ROW EXECUTE FUNCTION prm.guard_snapshot_child();

-- One canonical reconstruction from typed rows. This independently binds
-- counts, order, IDs, all nullable fields, and the complete allowed key set.
CREATE FUNCTION prm.snapshot_body(g prm.snapshot_generations, ego bigint) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
  SELECT jsonb_build_object(
    'expected_generation_id',g.expected_generation_id,'authorization_id',g.authorization_id,
    'idempotency_key',g.idempotency_key,
    'manifest',jsonb_build_object(
      'stream_key',g.stream_key,'publisher_commit_sha',g.publisher_commit_sha,
      'schema_commit_sha',g.schema_commit_sha,'identity_manifest_sha256',g.identity_manifest_sha256,
      'cohort_manifest_sha256',g.cohort_manifest_sha256,
      'approval_manifest_sha256',g.approval_manifest_sha256,'source_at',prm.utc_stamp(g.source_at),
      'ego_contact_id',ego::text,'targets',coalesce((SELECT jsonb_agg(jsonb_build_object(
        'target_contact_id',target_contact_id::text,'path_count',path_count,'resonance_count',resonance_count)
        ORDER BY target_contact_id) FROM prm.snapshot_targets WHERE generation_id=g.id),'[]')),
    'paths',coalesce((SELECT jsonb_agg(jsonb_build_object(
      'target_contact_id',target_contact_id::text,'path_rank',path_rank,
      'ordered_contact_ids',ordered_contact_ids::text[],'ordered_edge_types',ordered_edge_types,
      'path_score',trim_scale(path_score)::text) ORDER BY target_contact_id,path_rank)
      FROM prm.computed_warm_paths WHERE generation_id=g.id),'[]'),
    'resonance',coalesce((SELECT jsonb_agg(jsonb_build_object(
      'target_contact_id',target_contact_id::text,'resonance_rank',resonance_rank,
      'category',category,'pitch_atom_id',pitch_atom_id,'content_sha256',content_sha256,
      'approval_event_id',approval_event_id,'hybrid_rrf_score',trim_scale(hybrid_rrf_score)::text,
      'source_badge',source_badge,'public_excerpt',public_excerpt,'source_uri',source_uri,
      'evidence_blob_id',evidence_blob_id) ORDER BY target_contact_id,resonance_rank)
      FROM prm.computed_pitch_resonance WHERE generation_id=g.id),'[]'))
$$;
CREATE FUNCTION prm.check_generation(g prm.snapshot_generations) RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog AS $$
DECLARE
  a prm.publication_authorizations;
  h prm.snapshot_head;
BEGIN
  PERFORM pg_advisory_xact_lock(805,1);
  SELECT * INTO STRICT a FROM prm.publication_authorizations ORDER BY installation DESC LIMIT 1;
  SELECT * INTO h FROM prm.snapshot_head WHERE stream_key='phase3-v1';
  IF prm.current_capability() IS DISTINCT FROM 'engine'
     OR current_setting('transaction_isolation')<>'read committed'
     OR auth.uid() IS DISTINCT FROM g.actor_id
     OR (g.authorization_id,g.stream_key,g.actor_id,g.publisher_commit_sha,g.schema_commit_sha,
         g.identity_manifest_sha256,g.cohort_manifest_sha256,g.approval_manifest_sha256)
       IS DISTINCT FROM (a.id,a.stream_key,a.actor_id,a.publisher_commit_sha,a.schema_commit_sha,
         a.identity_manifest_sha256,a.cohort_manifest_sha256,a.approval_manifest_sha256)
     OR h.generation_id IS DISTINCT FROM g.expected_generation_id
     OR g.revision<>coalesce(h.revision,0)+1 OR g.activated_at IS NOT NULL
     OR g.source_at>clock_timestamp()
     OR g.source_at<=(SELECT source_at FROM prm.snapshot_generations WHERE id=h.generation_id)
  THEN RAISE EXCEPTION 'Authorization, predecessor or freshness mismatch'; END IF;
  -- Leave space for growth, indexes and aborted writes as well as the revision ceiling.
  IF g.revision>a.max_revision OR pg_database_size(current_database())+8388608>=a.max_database_bytes
  THEN RAISE EXCEPTION 'Snapshot capacity exhausted'; END IF;
END $$;

-- Only the nested publication and head triggers can advance a receipt.
-- Physical columns outside the two stamps never change, even after retirement.
CREATE FUNCTION prm.guard_generation() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(805,1);
  IF TG_RELID<>'prm.snapshot_generations'::regclass OR pg_trigger_depth()<2 OR TG_OP='DELETE'
  THEN RAISE EXCEPTION 'Immutable generation'; END IF;
  IF TG_OP='INSERT' THEN
    PERFORM prm.check_generation(NEW);
    IF NEW.sealed_at IS NULL AND NEW.activated_at IS NULL THEN RETURN NEW; END IF;
  ELSIF (to_jsonb(NEW)-'sealed_at'-'activated_at')=(to_jsonb(OLD)-'sealed_at'-'activated_at') THEN
    IF OLD.sealed_at IS NULL AND NEW.sealed_at IS NOT NULL
       AND OLD.activated_at IS NULL AND NEW.activated_at IS NULL THEN RETURN NEW; END IF;
    IF pg_trigger_depth()>=3 AND OLD.sealed_at IS NOT NULL AND OLD.sealed_at=NEW.sealed_at
       AND OLD.activated_at IS NULL AND NEW.activated_at IS NOT NULL THEN RETURN NEW; END IF;
  END IF;
  RAISE EXCEPTION 'Immutable generation';
END $$;
CREATE TRIGGER generation_transition BEFORE INSERT OR UPDATE OR DELETE ON prm.snapshot_generations
  FOR EACH ROW EXECUTE FUNCTION prm.guard_generation();

CREATE FUNCTION prm.guard_snapshot_head() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
  g prm.snapshot_generations;
  a prm.publication_authorizations;
BEGIN
  IF TG_RELID<>'prm.snapshot_head'::regclass OR TG_OP NOT IN ('INSERT','UPDATE')
  THEN RAISE EXCEPTION 'Invalid activation'; END IF;
  PERFORM pg_advisory_xact_lock(805,1);
  SELECT * INTO STRICT g FROM prm.snapshot_generations WHERE id=NEW.generation_id;
  PERFORM prm.check_generation(g);
  SELECT * INTO STRICT a FROM prm.publication_authorizations WHERE id=g.authorization_id;
  IF g.sealed_at IS NULL OR NEW.stream_key<>g.stream_key OR NEW.revision<>g.revision
     OR (TG_OP='INSERT')<>(g.expected_generation_id IS NULL)
     OR a.target_ids<>ARRAY(SELECT target_contact_id FROM prm.snapshot_targets
                            WHERE generation_id=g.id ORDER BY target_contact_id)
     OR EXISTS (SELECT FROM prm.snapshot_targets t WHERE t.generation_id=g.id
       AND (t.path_count<>(SELECT count(*) FROM prm.computed_warm_paths p
              WHERE p.generation_id=g.id AND p.target_contact_id=t.target_contact_id)
       OR t.resonance_count<>(SELECT count(*) FROM prm.computed_pitch_resonance r
              WHERE r.generation_id=g.id AND r.target_contact_id=t.target_contact_id)))
     OR prm.phase3_hash(prm.snapshot_body(g,a.ego_contact_id))<>g.payload_sha256
  THEN RAISE EXCEPTION 'Snapshot is incomplete or noncanonical'; END IF;
  PERFORM prm.lock_professional(a.member_ids);
  PERFORM id FROM prm.pitch_atoms WHERE id IN (SELECT pitch_atom_id
    FROM prm.computed_pitch_resonance WHERE generation_id=g.id) ORDER BY id FOR UPDATE;
  IF EXISTS (SELECT FROM prm.computed_warm_paths p JOIN prm.snapshot_targets t
       USING(generation_id,target_contact_id) WHERE p.generation_id=g.id AND (
       p.path_rank>t.path_count OR p.ordered_contact_ids[1]<>a.ego_contact_id
       OR NOT p.ordered_contact_ids <@ a.member_ids OR scale(p.path_score)>12
       OR p.computed_at<>g.source_at OR EXISTS (SELECT FROM prm.dismissed_paths d
         WHERE d.target_contact_id=p.target_contact_id AND d.path_signature=
           jsonb_build_array(p.ordered_contact_ids,p.ordered_edge_types)::text)))
  THEN RAISE EXCEPTION 'Path invalid or dismissed'; END IF;
  IF EXISTS (SELECT FROM prm.computed_pitch_resonance r JOIN prm.snapshot_targets t
       USING(generation_id,target_contact_id) WHERE r.generation_id=g.id AND (
       r.resonance_rank>t.resonance_count OR scale(r.hybrid_rrf_score)>12
       OR r.computed_at<>g.source_at OR NOT r.approval_event_id=ANY(a.approval_ids)
       OR r.approval_event_id IS DISTINCT FROM
          (SELECT CASE WHEN e.action='approve' THEN e.id END FROM prm.pitch_atom_approval_events e
            WHERE e.atom_id=r.pitch_atom_id ORDER BY revision DESC LIMIT 1)
       OR (r.source_badge='approved_deck' AND r.source_uri IS NOT NULL)
       OR (r.source_badge='public_source' AND (
          r.source_uri COLLATE "C" !~ '^https://[A-Za-z0-9.-]+(/[A-Za-z0-9_./-]*)?$'
          OR length(r.source_uri)>512 OR NOT prm.clean_claim(r.public_excerpt)
          OR NOT prm.phase3_hash(jsonb_build_array(r.source_uri,r.public_excerpt))
            =ANY(a.public_evidence_sha256)))))
  THEN RAISE EXCEPTION 'Resonance evidence or approval invalid'; END IF;
  NEW.activated_at:=clock_timestamp();
  UPDATE prm.snapshot_generations SET activated_at=NEW.activated_at
    WHERE id=g.id AND activated_at IS NULL;
  RETURN NEW;
END $$;
CREATE TRIGGER activate_snapshot BEFORE INSERT OR UPDATE OR DELETE ON prm.snapshot_head
  FOR EACH ROW EXECUTE FUNCTION prm.guard_snapshot_head();

-- The input views are empty. INSERT is an operation, never JSON storage.
-- Column privileges exclude the server receipt. Direct INSERT runs the exact
-- same non-callable, statically scoped trigger as the invoker RPC.
CREATE VIEW prm.snapshot_input WITH (security_invoker=true) AS
  SELECT NULL::uuid expected_generation_id,NULL::uuid idempotency_key,NULL::uuid authorization_id,
         NULL::jsonb manifest,NULL::jsonb paths,NULL::jsonb resonance,NULL::jsonb receipt WHERE false;
CREATE FUNCTION prm.publish_snapshot() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog SET timezone='UTC'
  SET lock_timeout='5s' AS $$
DECLARE
  g prm.snapshot_generations;
  a prm.publication_authorizations;
  body jsonb;
  digest text;
BEGIN
  IF TG_RELID<>'prm.snapshot_input'::regclass OR TG_OP<>'INSERT'
    OR prm.current_capability() IS DISTINCT FROM 'engine'
    OR current_setting('transaction_isolation')<>'read committed'
    OR (SELECT setting::integer FROM pg_settings WHERE name='statement_timeout') NOT BETWEEN 1 AND 30000
    OR NEW.idempotency_key IS NULL OR NEW.authorization_id IS NULL
    OR jsonb_typeof(NEW.manifest) IS DISTINCT FROM 'object'
    OR jsonb_typeof(NEW.manifest->'targets') IS DISTINCT FROM 'array'
    OR jsonb_typeof(NEW.paths) IS DISTINCT FROM 'array'
    OR jsonb_typeof(NEW.resonance) IS DISTINCT FROM 'array'
    OR jsonb_array_length(NEW.manifest->'targets')>189 OR jsonb_array_length(NEW.paths)>945
    OR jsonb_array_length(NEW.resonance)>567 OR octet_length(NEW.manifest::text)>65536
    OR octet_length(NEW.paths::text)+octet_length(NEW.resonance::text)>2097152
  THEN RAISE EXCEPTION 'Invalid publication request'; END IF;
  body:=to_jsonb(NEW)-'receipt';
  digest:=prm.phase3_hash(body);
  PERFORM pg_advisory_xact_lock(805,1);
  SELECT * INTO g FROM prm.snapshot_generations WHERE idempotency_key=NEW.idempotency_key;
  IF FOUND THEN
    IF g.actor_id IS DISTINCT FROM auth.uid() OR g.payload_sha256<>digest OR g.activated_at IS NULL
    THEN RAISE EXCEPTION 'Conflicting publication key'; END IF;
  ELSE
    SELECT * INTO STRICT a FROM prm.publication_authorizations WHERE id=NEW.authorization_id;
    g.id:=gen_random_uuid();
    g.authorization_id:=a.id;
    g.actor_id:=auth.uid();
    g.expected_generation_id:=NEW.expected_generation_id;
    g.idempotency_key:=NEW.idempotency_key;
    g.revision:=coalesce((SELECT revision FROM prm.snapshot_head WHERE stream_key='phase3-v1'),0)+1;
    g.created_at:=clock_timestamp();
    g.payload_sha256:=digest;
    g.stream_key:=NEW.manifest->>'stream_key';
    g.publisher_commit_sha:=NEW.manifest->>'publisher_commit_sha';
    g.schema_commit_sha:=NEW.manifest->>'schema_commit_sha';
    g.identity_manifest_sha256:=NEW.manifest->>'identity_manifest_sha256';
    g.cohort_manifest_sha256:=NEW.manifest->>'cohort_manifest_sha256';
    g.approval_manifest_sha256:=NEW.manifest->>'approval_manifest_sha256';
    g.source_at:=(NEW.manifest->>'source_at')::timestamptz;
    PERFORM prm.check_generation(g);
    IF NEW.manifest->>'ego_contact_id' IS DISTINCT FROM a.ego_contact_id::text OR
       EXISTS (SELECT FROM jsonb_array_elements(NEW.paths) p WHERE
          NOT ARRAY(SELECT jsonb_array_elements_text(p->'ordered_contact_ids'))::bigint[] <@ a.member_ids)
    OR a.target_ids<>ARRAY(SELECT (t->>'target_contact_id')::bigint
         FROM jsonb_array_elements(NEW.manifest->'targets') t)
       OR EXISTS (SELECT FROM jsonb_array_elements(NEW.resonance) r
           WHERE NOT (r->>'approval_event_id')::uuid=ANY(a.approval_ids))
    THEN RAISE EXCEPTION 'Unmapped identity or approval'; END IF;
    PERFORM prm.lock_professional(a.member_ids);
    PERFORM id FROM prm.pitch_atoms WHERE id IN (SELECT (r->>'pitch_atom_id')::uuid
      FROM jsonb_array_elements(NEW.resonance) r) ORDER BY id FOR UPDATE;
    INSERT INTO prm.snapshot_generations SELECT g.*;
    INSERT INTO prm.snapshot_targets SELECT g.id,target_contact_id,path_count,resonance_count
      FROM jsonb_to_recordset(NEW.manifest->'targets') AS x(
        target_contact_id bigint,path_count smallint,resonance_count smallint);
    INSERT INTO prm.computed_warm_paths(generation_id,target_contact_id,path_rank,
      ordered_contact_ids,ordered_edge_types,hop_count,path_score,primary_connector_id,computed_at)
      SELECT g.id,target_contact_id,path_rank,ordered_contact_ids,ordered_edge_types,
             cardinality(ordered_edge_types),path_score,ordered_contact_ids[2],g.source_at
      FROM jsonb_to_recordset(NEW.paths) AS x(target_contact_id bigint,path_rank smallint,
        ordered_contact_ids bigint[],ordered_edge_types text[],path_score numeric);
    INSERT INTO prm.computed_pitch_resonance(generation_id,target_contact_id,pitch_atom_id,
      resonance_rank,category,hybrid_rrf_score,source_badge,source_uri,public_excerpt,
      evidence_blob_id,computed_at,content_sha256,approval_event_id)
      SELECT g.id,target_contact_id,pitch_atom_id,resonance_rank,category,hybrid_rrf_score,
             source_badge,source_uri,public_excerpt,evidence_blob_id,g.source_at,content_sha256,approval_event_id
      FROM jsonb_to_recordset(NEW.resonance) AS x(target_contact_id bigint,pitch_atom_id uuid,
        resonance_rank smallint,category text,hybrid_rrf_score numeric,source_badge text,
        source_uri text,public_excerpt text,evidence_blob_id text,content_sha256 text,approval_event_id uuid);
    IF body<>prm.snapshot_body(g,a.ego_contact_id) THEN RAISE EXCEPTION 'Noncanonical request'; END IF;
    UPDATE prm.snapshot_generations SET sealed_at=clock_timestamp() WHERE id=g.id;
    IF g.expected_generation_id IS NULL THEN
      INSERT INTO prm.snapshot_head(stream_key,generation_id,revision) VALUES(g.stream_key,g.id,g.revision);
    ELSE
      UPDATE prm.snapshot_head SET generation_id=g.id,revision=g.revision
        WHERE stream_key=g.stream_key AND generation_id=g.expected_generation_id;
      IF NOT FOUND THEN RAISE EXCEPTION 'Stale predecessor'; END IF;
    END IF;
    SELECT * INTO STRICT g FROM prm.snapshot_generations WHERE id=g.id;
    IF pg_database_size(current_database())>=a.max_database_bytes
    THEN RAISE EXCEPTION 'Snapshot capacity exhausted'; END IF;
  END IF;
  NEW.receipt:=jsonb_build_object('generation_id',g.id,'revision',g.revision::text,
    'authorization_id',g.authorization_id,'idempotency_key',g.idempotency_key,
    'payload_sha256',g.payload_sha256,'identity_manifest_sha256',g.identity_manifest_sha256,
    'cohort_manifest_sha256',g.cohort_manifest_sha256,'approval_manifest_sha256',g.approval_manifest_sha256,
    'source_at',prm.utc_stamp(g.source_at),'activated_at',prm.utc_stamp(g.activated_at),
    'target_count',jsonb_array_length(NEW.manifest->'targets'),
    'path_count',jsonb_array_length(NEW.paths),'resonance_count',jsonb_array_length(NEW.resonance));
  RETURN NEW;
END $$;
CREATE TRIGGER snapshot_request INSTEAD OF INSERT ON prm.snapshot_input
  FOR EACH ROW EXECUTE FUNCTION prm.publish_snapshot();
CREATE FUNCTION prm.replace_intelligence_snapshot_v1(expected_generation_id uuid,
  idempotency_key uuid,authorization_id uuid,manifest jsonb,paths jsonb,resonance jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
  INSERT INTO prm.snapshot_input(expected_generation_id,idempotency_key,authorization_id,manifest,paths,resonance)
    VALUES ($1,$2,$3,$4,$5,$6) RETURNING receipt
$$;

ALTER TABLE prm.publication_authorizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE prm.publication_authorizations FORCE ROW LEVEL SECURITY;
ALTER TABLE prm.snapshot_head ENABLE ROW LEVEL SECURITY;
ALTER TABLE prm.snapshot_head FORCE ROW LEVEL SECURITY;
ALTER TABLE prm.snapshot_generations ENABLE ROW LEVEL SECURITY;
ALTER TABLE prm.snapshot_generations FORCE ROW LEVEL SECURITY;
ALTER TABLE prm.snapshot_targets ENABLE ROW LEVEL SECURITY;
ALTER TABLE prm.snapshot_targets FORCE ROW LEVEL SECURITY;
ALTER TABLE prm.pitch_atom_approval_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE prm.pitch_atom_approval_events FORCE ROW LEVEL SECURITY;
ALTER TABLE prm.pitch_atom_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE prm.pitch_atom_requests FORCE ROW LEVEL SECURITY;
CREATE POLICY installations_read ON prm.publication_authorizations FOR SELECT TO authenticated
  USING (prm.current_capability()='engine');
CREATE POLICY head_read ON prm.snapshot_head FOR SELECT TO authenticated
  USING (prm.current_capability() IN ('pat','engine'));
CREATE POLICY generations_read ON prm.snapshot_generations FOR SELECT TO authenticated
  USING (prm.current_capability()='engine' OR (prm.current_capability()='pat'
         AND id IN (SELECT generation_id FROM prm.snapshot_head)));
CREATE POLICY targets_read ON prm.snapshot_targets FOR SELECT TO authenticated
  USING (prm.current_capability() IN ('pat','engine')
    AND generation_id IN (SELECT generation_id FROM prm.snapshot_head)
    AND EXISTS (SELECT FROM prm.contacts WHERE id=target_contact_id AND classification='professional'));
CREATE POLICY approvals_read ON prm.pitch_atom_approval_events FOR SELECT TO authenticated
  USING (prm.current_capability() IN ('pat','engine'));
ALTER POLICY computed_warm_paths_read ON prm.computed_warm_paths USING (
    prm.current_capability() IN ('pat','engine')
    AND generation_id IN (SELECT generation_id FROM prm.snapshot_head)
    AND NOT EXISTS (SELECT FROM unnest(ordered_contact_ids) m(id) WHERE NOT EXISTS (
        SELECT FROM prm.contacts c WHERE c.id=m.id AND c.classification='professional'))
    AND NOT EXISTS (SELECT FROM prm.dismissed_paths d
      WHERE d.target_contact_id=computed_warm_paths.target_contact_id
      AND d.path_signature=jsonb_build_array(computed_warm_paths.ordered_contact_ids,
                                             computed_warm_paths.ordered_edge_types)::text));
ALTER POLICY computed_pitch_resonance_read ON prm.computed_pitch_resonance USING (
    prm.current_capability() IN ('pat','engine')
    AND generation_id IN (SELECT generation_id FROM prm.snapshot_head)
    AND EXISTS (SELECT FROM prm.contacts WHERE id=target_contact_id AND classification='professional')
    AND approval_event_id=(SELECT CASE WHEN e.action='approve' THEN e.id END
       FROM prm.pitch_atom_approval_events e WHERE e.atom_id=pitch_atom_id ORDER BY revision DESC LIMIT 1));

CREATE OR REPLACE VIEW prm.computed_warm_paths_summary WITH (security_invoker=true) AS
 SELECT id,target_contact_id,path_rank,ordered_contact_ids,ordered_edge_types,hop_count,path_score,
        primary_connector_id,computed_at,jsonb_build_array(ordered_contact_ids,ordered_edge_types)::text
        AS path_signature,generation_id FROM prm.computed_warm_paths;
CREATE VIEW prm.computed_pitch_resonance_summary WITH (security_invoker=true) AS
 SELECT * FROM prm.computed_pitch_resonance;

-- A single STABLE query. Preserve empty targets even when both child arrays
-- are empty. The read contract omits the pre-dismissal expected counts.
CREATE FUNCTION prm.read_intelligence_snapshot_v1() RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog SET timezone='UTC' AS $$
  SELECT jsonb_build_object('generation_id',g.id,'revision',g.revision::text,
    'identity_manifest_sha256',g.identity_manifest_sha256,'cohort_manifest_sha256',g.cohort_manifest_sha256,
    'approval_manifest_sha256',g.approval_manifest_sha256,'payload_sha256',g.payload_sha256,
    'targets',coalesce((SELECT jsonb_agg(t.target_contact_id::text ORDER BY t.target_contact_id)
      FROM prm.snapshot_targets t WHERE t.generation_id=g.id),'[]'),
    'paths',coalesce((SELECT jsonb_agg(to_jsonb(p)||jsonb_build_object(
      'target_contact_id',p.target_contact_id::text,'ordered_contact_ids',p.ordered_contact_ids::text[],
      'primary_connector_id',p.primary_connector_id::text) ORDER BY p.target_contact_id,p.path_rank)
      FROM prm.computed_warm_paths_summary p WHERE p.generation_id=g.id),'[]'),
    'resonance',coalesce((SELECT jsonb_agg(to_jsonb(r)||jsonb_build_object(
      'target_contact_id',r.target_contact_id::text) ORDER BY r.target_contact_id,r.resonance_rank)
      FROM prm.computed_pitch_resonance_summary r WHERE r.generation_id=g.id),'[]'))
    FROM prm.snapshot_head h JOIN prm.snapshot_generations g ON g.id=h.generation_id
    WHERE h.stream_key='phase3-v1'
$$;

REVOKE ALL ON FUNCTION prm.phase3_bytes(jsonb),prm.phase3_hash(jsonb),prm.utc_stamp(timestamptz),
  prm.clean_claim(text),prm.stamp_atom(),prm.lock_professional(bigint[]),prm.guard_installation(),
  prm.guard_snapshot_identity(),prm.guard_snapshot_child(),prm.snapshot_body(prm.snapshot_generations,bigint),
  prm.check_generation(prm.snapshot_generations),prm.guard_generation(),prm.guard_snapshot_head(),prm.publish_snapshot(),
  prm.replace_intelligence_snapshot_v1(uuid,uuid,uuid,jsonb,jsonb,jsonb),prm.read_intelligence_snapshot_v1()
 FROM PUBLIC,anon,service_role,authenticated;
REVOKE ALL ON prm.snapshot_head,prm.snapshot_generations,prm.snapshot_targets,prm.publication_authorizations,
  prm.snapshot_input,prm.pitch_atom_approval_events,prm.pitch_atom_requests,prm.computed_pitch_resonance_summary
 FROM PUBLIC,anon,service_role,authenticated;
REVOKE ALL ON SEQUENCE prm.publication_authorizations_installation_seq FROM PUBLIC,anon,service_role,authenticated;
GRANT SELECT ON prm.snapshot_head,prm.snapshot_generations,prm.snapshot_targets,prm.publication_authorizations,
  prm.pitch_atom_approval_events,prm.computed_pitch_resonance_summary TO authenticated;
GRANT INSERT(expected_generation_id,idempotency_key,authorization_id,manifest,paths,resonance),
  SELECT(receipt) ON prm.snapshot_input TO authenticated;
GRANT EXECUTE ON FUNCTION prm.replace_intelligence_snapshot_v1(uuid,uuid,uuid,jsonb,jsonb,jsonb),
  prm.read_intelligence_snapshot_v1() TO authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT FROM pg_roles WHERE rolname='prm_pat') THEN
    ALTER POLICY head_read ON prm.snapshot_head TO authenticated,prm_pat;
    ALTER POLICY generations_read ON prm.snapshot_generations TO authenticated,prm_pat;
    ALTER POLICY targets_read ON prm.snapshot_targets TO authenticated,prm_pat;
    ALTER POLICY approvals_read ON prm.pitch_atom_approval_events TO authenticated,prm_pat;
    GRANT SELECT ON prm.snapshot_head,prm.snapshot_generations,prm.snapshot_targets,
      prm.pitch_atom_approval_events,prm.computed_pitch_resonance_summary TO prm_pat;
    GRANT EXECUTE ON FUNCTION prm.read_intelligence_snapshot_v1() TO prm_pat;
  END IF;
END $$;
COMMIT;
