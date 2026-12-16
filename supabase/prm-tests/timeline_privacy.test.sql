-- Hosted ephemeral CI only. Never part of a live activation bundle.
BEGIN;
SELECT plan(5);
CREATE TEMP TABLE sysa_privacy_init (id integer);
CREATE TYPE prm.sysa727_touch_channel AS ENUM ('email','imessage','sms','call','meeting','manual');
CREATE FUNCTION pg_temp.prm_timeline_privacy_violations()
RETURNS TABLE(relation_name text,column_name text)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $privacy$
 SELECT c.relname::text,a.attname::text
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 JOIN pg_attribute a ON a.attrelid=c.oid JOIN pg_type t ON t.oid=a.atttypid
 WHERE n.nspname='prm' AND c.relkind IN ('r','p','v','m')
 AND c.relname ~ '(touch|timeline|interaction)'
 AND a.attnum>0 AND NOT a.attisdropped
 AND (
  a.attname NOT IN ('id','contact_id','occurred_at','channel','cadence_days','created_at','updated_at')
  OR (a.attname='id' AND a.atttypid NOT IN ('uuid'::regtype,'bigint'::regtype))
  OR (a.attname='contact_id' AND a.atttypid<>'bigint'::regtype)
  OR (a.attname IN ('occurred_at','created_at','updated_at') AND a.atttypid<>'timestamptz'::regtype)
  OR (a.attname='cadence_days' AND a.atttypid<>'integer'::regtype)
  OR (a.attname='channel' AND (t.typtype<>'e' OR EXISTS(
   SELECT 1 FROM pg_enum e WHERE e.enumtypid=t.oid
   AND e.enumlabel NOT IN ('email','imessage','sms','call','meeting','manual'))))
 )
 ORDER BY 1,2
$privacy$;
SELECT is((SELECT count(*) FROM pg_temp.prm_timeline_privacy_violations()),0::bigint,
 'Cloud last-touch/timeline relations have only bounded metadata columns');
CREATE TABLE prm.sysa_timeline_privacy_fixture (
 id uuid, contact_id bigint, occurred_at timestamptz,
 channel prm.sysa727_touch_channel, cadence_days integer
);
SELECT is_empty(
 $$SELECT * FROM pg_temp.prm_timeline_privacy_violations() WHERE relation_name='sysa_timeline_privacy_fixture'$$,
 'Valid metadata-only timeline shape is accepted');
ALTER TABLE prm.sysa_timeline_privacy_fixture ADD COLUMN body text;
SELECT results_eq(
 $$SELECT column_name FROM pg_temp.prm_timeline_privacy_violations() WHERE relation_name='sysa_timeline_privacy_fixture'$$,
 ARRAY['body']::text[], 'Private body column is detected');
ALTER TABLE prm.sysa_timeline_privacy_fixture ADD COLUMN content jsonb;
SELECT results_eq(
 $$SELECT column_name FROM pg_temp.prm_timeline_privacy_violations() WHERE relation_name='sysa_timeline_privacy_fixture'$$,
 ARRAY['body','content']::text[], 'Raw content JSON payload is detected');
ALTER TABLE prm.sysa_timeline_privacy_fixture ALTER COLUMN channel TYPE text USING channel::text;
SELECT results_eq(
 $$SELECT column_name FROM pg_temp.prm_timeline_privacy_violations() WHERE relation_name='sysa_timeline_privacy_fixture'$$,
 ARRAY['body','channel','content']::text[], 'Unbounded channel text cannot carry private payloads');
SELECT * FROM finish();
ROLLBACK;
