-- Synthetic identities only. Exercise raw DML under the same RLS as API users.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SET LOCAL search_path = pg_catalog, extensions;
SELECT no_plan();
SELECT is((SELECT count(*) FROM pg_class WHERE oid IN
  ('prm.contact_source_keys'::regclass,'prm.contact_activity_metadata'::regclass)
  AND relrowsecurity AND relforcerowsecurity),2::bigint,'both tables force RLS');
SELECT is((SELECT array_agg(attname::text ORDER BY attnum) FROM pg_attribute
  WHERE attrelid='prm.contact_activity_metadata'::regclass AND attnum>0 AND NOT attisdropped),
  ARRAY['contact_id','channel','observation_basis','first_seen_at','last_seen_at',
        'cadence_days','event_count','source_at','payload_sha256'],'activity allowlist');
SELECT ok(NOT has_table_privilege(r,t,'SELECT,DELETE,TRUNCATE')
          AND NOT has_any_column_privilege(r,t,'INSERT,UPDATE'),r || ' denied ' || t)
  FROM unnest(ARRAY['anon','service_role']) r
  CROSS JOIN unnest(ARRAY['prm.contact_source_keys','prm.contact_activity_metadata']) t;

INSERT INTO auth.users(id,email) VALUES
 ('10000000-0000-4000-8000-000000000798','pat798@prm.invalid'),
 ('20000000-0000-4000-8000-000000000798','engine798@prm.invalid');
INSERT INTO prm.sales(user_id,first_name,last_name,email)
 VALUES ('10000000-0000-4000-8000-000000000798','Test','Owner','pat798@prm.invalid');
INSERT INTO prm.trusted_identities(user_id,capability) VALUES
 ('10000000-0000-4000-8000-000000000798','pat'),
 ('20000000-0000-4000-8000-000000000798','engine');
SET LOCAL request.jwt.claim.sub = '10000000-0000-4000-8000-000000000798';
INSERT INTO prm.contacts(id,first_name,classification) OVERRIDING SYSTEM VALUE
 VALUES (79801,'Synthetic business','professional'),(79802,'Synthetic personal','family');

SET LOCAL ROLE authenticated;
INSERT INTO prm.contact_source_keys VALUES
 ('10000000-0000-4000-8000-000000000001',79801,repeat('a',64)),
 ('10000000-0000-4000-8000-000000000002',79802,repeat('a',64));
INSERT INTO prm.contact_activity_metadata VALUES
 (79801,'sms','direct_message','2026-01-01','2026-01-04',3,2,'2026-01-06',repeat('b',64)),
 (79801,'email','header_or_roster','2026-01-01','2026-01-04',NULL,2,'2026-01-06',repeat('b',64));
DO $test$
BEGIN
  IF (SELECT count(*) FROM prm.contact_source_keys) <> 2 THEN RAISE EXCEPTION 'Pat keys'; END IF;
  BEGIN
    INSERT INTO prm.contact_source_keys VALUES
      ('10000000-0000-4000-8000-000000000001',79802,repeat('a',64));
    RAISE EXCEPTION 'key replay allowed';
  EXCEPTION WHEN unique_violation THEN NULL; END;
  BEGIN
    UPDATE prm.contact_source_keys SET contact_id=79802;
    RAISE EXCEPTION 'key rebinding allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    INSERT INTO prm.contact_activity_metadata VALUES
      (79802,'sms','direct_message',now(),now(),NULL,1,now(),repeat('a',64));
    RAISE EXCEPTION 'personal activity allowed' USING ERRCODE='XX000';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'Activity requires a professional contact' THEN RAISE; END IF;
  END;
  BEGIN
    UPDATE prm.contacts SET classification='friend' WHERE id=79801;
    RAISE EXCEPTION 'demotion allowed' USING ERRCODE='XX000';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'Contact classification blocked by Engine references' THEN RAISE; END IF;
  END;
  BEGIN
    UPDATE prm.contact_activity_metadata SET source_at='2026-01-05';
    RAISE EXCEPTION 'source regression allowed' USING ERRCODE='XX000';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'Activity source clock cannot regress' THEN RAISE; END IF;
  END;
  UPDATE prm.contact_activity_metadata SET source_at='2026-01-07', event_count=3,
    payload_sha256=repeat('c',64) WHERE channel='sms';
  IF NOT FOUND THEN RAISE EXCEPTION 'Pat replacement missing'; END IF;
END;
$test$;
DO $invalid$
DECLARE bad record;
BEGIN
  FOR bad IN SELECT * FROM (VALUES
    ('other','direct_message',now(),now(),NULL,1,repeat('a',64)),
    ('sms','unknown',now(),now(),NULL,1,repeat('a',64)),
    ('sms','header_or_roster',now(),now(),1,1,repeat('a',64)),
    ('sms','header_or_roster','-infinity',now(),NULL,1,repeat('a',64)),
    ('sms','header_or_roster',now(),'infinity',NULL,1,repeat('a',64)),
    ('sms','header_or_roster',now(),now()-interval '1 day',NULL,1,repeat('a',64)),
    ('sms','header_or_roster',now(),now()+interval '1 day',NULL,1,repeat('a',64)),
    ('call','direct_message',now(),now(),3651,1,repeat('a',64)),
    ('call','direct_message',now(),now(),0,1,repeat('a',64)),
    ('call','direct_message',now(),now(),NULL,0,repeat('a',64)),
    ('call','direct_message',now(),now(),NULL,1,repeat('Z',64))
  ) AS x(channel,basis,first_at,last_at,cadence,events,digest) LOOP
    BEGIN
      INSERT INTO prm.contact_activity_metadata VALUES
       (79801,bad.channel,bad.basis,bad.first_at,bad.last_at,bad.cadence,bad.events,now(),bad.digest);
      RAISE EXCEPTION 'invalid activity accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
  END LOOP;
END;
$invalid$;
SET LOCAL request.jwt.claim.sub = '20000000-0000-4000-8000-000000000798';
DO $engine$
BEGIN
  IF (SELECT count(*) FROM prm.contact_source_keys) <> 1
     OR (SELECT count(*) FROM prm.contact_activity_metadata) <> 2
     OR EXISTS (SELECT FROM prm.contact_source_keys WHERE contact_id=79802)
  THEN RAISE EXCEPTION 'Engine scope incorrect'; END IF;
  BEGIN
    INSERT INTO prm.contact_source_keys VALUES (gen_random_uuid(),79801,repeat('a',64));
    RAISE EXCEPTION 'Engine wrote a key' USING ERRCODE='XX000';
  EXCEPTION WHEN insufficient_privilege OR raise_exception THEN NULL; END;
  UPDATE prm.contact_activity_metadata SET event_count=4;
  IF FOUND THEN RAISE EXCEPTION 'Engine updated activity'; END IF;
END;
$engine$;
SET LOCAL request.jwt.claim.sub = '30000000-0000-4000-8000-000000000798';
DO $unknown$
BEGIN
  IF EXISTS (SELECT FROM prm.contact_source_keys) OR EXISTS (SELECT FROM prm.contact_activity_metadata)
  THEN RAISE EXCEPTION 'Unknown user read Wave 1'; END IF;
END;
$unknown$;
RESET ROLE;
SELECT pass('Pat, Engine and unknown caller policies, mutation limits and clock constraints');
SELECT * FROM finish();
ROLLBACK;
