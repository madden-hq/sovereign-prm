-- Executed exclusively by the ephemeral hosted PRM database job.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SET LOCAL search_path = pg_catalog, extensions;
SELECT no_plan();
SELECT is(prm_ci_proof.capture(), (SELECT snapshot FROM prm_ci_proof.before_migration), 'unrelated public definitions/grants/data and Auth triggers preserved');
SELECT is((SELECT count(*)::integer FROM pg_tables WHERE schemaname='prm'), 27, 'all 27 contract tables exist');
SELECT ok(NOT EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_roles r ON r.oid=c.relowner WHERE n.nspname='prm' AND NOT(r.rolsuper OR r.rolbypassrls)), 'controlled BYPASSRLS migration owner');
CREATE FUNCTION pg_temp.visible_rows(rel text) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE n bigint;
BEGIN EXECUTE format('SELECT count(*) FROM prm.%I',rel) INTO n; RETURN n;
EXCEPTION WHEN insufficient_privilege THEN RETURN -1;
END; $$;
CREATE FUNCTION pg_temp.denied(sql text) RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN EXECUTE sql; RETURN false;
EXCEPTION WHEN insufficient_privilege OR raise_exception OR check_violation OR SQLSTATE '428C9' THEN RETURN true;
END; $$;
CREATE FUNCTION pg_temp.affected(sql text) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE n bigint;
BEGIN EXECUTE sql; GET DIAGNOSTICS n=ROW_COUNT; RETURN n;
END; $$;
SET LOCAL request.jwt.claim.sub='11111111-1111-4111-8111-111111111111';
SET LOCAL ROLE authenticated;
SELECT is((SELECT count(*) FROM prm.contacts),0::bigint,'empty allowlist fails closed');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.configuration(id) VALUES (1)$q$),'empty allowlist denies writes');
RESET ROLE;
INSERT INTO auth.users(id,email) VALUES
 ('11111111-1111-4111-8111-111111111111','pat@prm.invalid'),
 ('22222222-2222-4222-8222-222222222222','engine@prm.invalid'),
 ('33333333-3333-4333-8333-333333333333','unrelated@prm.invalid');
INSERT INTO prm.sales(user_id,first_name,last_name,email) VALUES ('11111111-1111-4111-8111-111111111111','Synthetic','Pat','pat@prm.invalid');
INSERT INTO prm.trusted_identities(user_id,capability) VALUES
 ('11111111-1111-4111-8111-111111111111','pat'),('22222222-2222-4222-8222-222222222222','engine');
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
INSERT INTO prm.companies(name) VALUES ('Synthetic Company');
INSERT INTO prm.tags(name,color) VALUES ('Synthetic','blue');
INSERT INTO prm.contacts(first_name,classification) VALUES ('One','professional'),('Two','professional'),('Family','family');
INSERT INTO prm.contact_notes(contact_id,text) VALUES (1,'Synthetic Pat typed note'),(3,'Synthetic family typed note');
INSERT INTO prm.deals(name,company_id,contact_ids) VALUES ('Synthetic Raise',1,ARRAY[1::bigint]);
INSERT INTO prm.deal_notes(deal_id,text) VALUES (1,'Synthetic note');
INSERT INTO prm.tasks(contact_id,text) VALUES (1,'Synthetic task');
INSERT INTO prm.configuration(id) VALUES (1);
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
INSERT INTO prm.contact_engine_state(contact_id,node_id,computed_at) VALUES (1,'person:synthetic-one',now());
INSERT INTO prm.company_engine_state(company_id,node_id,computed_at) VALUES (1,'org:synthetic',now());
INSERT INTO prm.relationships(source_contact_id,target_contact_id,edge_type,weight,source,computed_at) VALUES (1,2,'colleague',0.7,'approved_manual',now());
SET LOCAL statement_timeout='30s';
INSERT INTO prm.pitch_atoms(id,slug,category,title,claim_summary,source_deck_sha256)
VALUES ('44444444-4444-4444-8444-444444444444','synthetic','Commercial_Traction',
        'Synthetic atom','Synthetic claim',repeat('d',64));
SET LOCAL request.jwt.claim.sub='11111111-1111-4111-8111-111111111111';
DO $$
BEGIN
  PERFORM prm.record_pitch_atom_approval_v1(id,content_sha256,source_deck_sha256,'approve',
    'dddddddd-dddd-4ddd-8ddd-dddddddddddd') FROM prm.pitch_atoms;
END $$;
INSERT INTO prm.publication_authorizations(id,stream_key,actor_id,publisher_commit_sha,schema_commit_sha,
  identity_manifest_sha256,cohort_manifest_sha256,approval_manifest_sha256,review_receipt_sha256,
  evidence_permalink,ego_contact_id,target_ids,member_ids,approval_ids,max_database_bytes,max_revision)
SELECT 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','phase3-v1','22222222-2222-4222-8222-222222222222',
  repeat('a',40),repeat('b',40),repeat('1',64),repeat('2',64),repeat('3',64),repeat('4',64),
  'https://github.com/madden-hq/sovereign-prm/blob/'||repeat('a',40)||'/proof.md',
  1,ARRAY[2]::bigint[],ARRAY[1,2]::bigint[],ARRAY[id],99999999,20 FROM prm.pitch_atom_approval_events;
SET LOCAL request.jwt.claim.sub='22222222-2222-4222-8222-222222222222';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  PERFORM prm.replace_intelligence_snapshot_v1(NULL,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    jsonb_build_object('stream_key','phase3-v1','publisher_commit_sha',repeat('a',40),
      'schema_commit_sha',repeat('b',40),'identity_manifest_sha256',repeat('1',64),
      'cohort_manifest_sha256',repeat('2',64),'approval_manifest_sha256',repeat('3',64),
      'ego_contact_id','1','source_at','2025-01-01T00:00:00.000000Z',
      'targets','[{"target_contact_id":"2","path_count":1,"resonance_count":1}]'::jsonb),
    '[{"target_contact_id":"2","path_rank":1,"ordered_contact_ids":["1","2"],
       "ordered_edge_types":["colleague"],"path_score":"0.7"}]',
    jsonb_build_array(jsonb_build_object('target_contact_id','2','pitch_atom_id',atom_id,
      'resonance_rank',1,'category','Commercial_Traction','hybrid_rrf_score','0.02',
      'source_badge','approved_deck','source_uri',NULL,'public_excerpt',NULL,
      'evidence_blob_id',NULL,'content_sha256',content_sha256,'approval_event_id',id)))
    FROM prm.pitch_atom_approval_events;
END $$;
RESET ROLE;
INSERT INTO prm.dedupe_candidates(id,left_contact_id,right_contact_id,candidate_version,method,score,computed_at) VALUES ('55555555-5555-4555-8555-555555555555',1,2,1,'name_company_review',0.9,now());
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
INSERT INTO prm.dedupe_decisions(candidate_id,candidate_version,decision,idempotency_key) VALUES ('55555555-5555-4555-8555-555555555555',1,'reject','66666666-6666-4666-8666-666666666666');
DO $$
BEGIN
  PERFORM prm.dismiss_path_v2(id,generation_id,NULL) FROM prm.computed_warm_paths;
END $$;
SELECT ok((SELECT count(*) FROM prm.companies) > 0, 'populated companies before denials');
SELECT ok((SELECT count(*) FROM prm.contacts) > 0, 'populated contacts before denials');
SELECT ok((SELECT count(*) FROM prm.contact_notes) > 0, 'populated contact_notes before denials');
SELECT ok((SELECT count(*) FROM prm.deals) > 0, 'populated deals before denials');
SELECT ok((SELECT count(*) FROM prm.deal_notes) > 0, 'populated deal_notes before denials');
SELECT ok((SELECT count(*) FROM prm.tags) > 0, 'populated tags before denials');
SELECT ok((SELECT count(*) FROM prm.tasks) > 0, 'populated tasks before denials');
SELECT ok((SELECT count(*) FROM prm.configuration) > 0, 'populated configuration before denials');
SELECT ok((SELECT count(*) FROM prm.sales) > 0, 'populated sales before denials');
SELECT ok((SELECT count(*) FROM prm.trusted_identities) > 0, 'populated trusted_identities before denials');
SELECT ok((SELECT count(*) FROM prm.contact_engine_state) > 0, 'populated contact_engine_state before denials');
SELECT ok((SELECT count(*) FROM prm.company_engine_state) > 0, 'populated company_engine_state before denials');
SELECT ok((SELECT count(*) FROM prm.relationships) > 0, 'populated relationships before denials');
SELECT ok((SELECT count(*) FROM prm.computed_warm_paths) > 0, 'populated computed_warm_paths before denials');
SELECT ok((SELECT count(*) FROM prm.pitch_atoms) > 0, 'populated pitch_atoms before denials');
SELECT ok((SELECT count(*) FROM prm.computed_pitch_resonance) > 0, 'populated computed_pitch_resonance before denials');
SELECT ok((SELECT count(*) FROM prm.dedupe_candidates) > 0, 'populated dedupe_candidates before denials');
SELECT ok((SELECT count(*) FROM prm.dedupe_decisions) > 0, 'populated dedupe_decisions before denials');
SELECT ok((SELECT count(*) FROM prm.dismissed_paths) > 0, 'populated dismissed_paths before denials');
SELECT set_config('request.jwt.claim.sub','',true);
SET LOCAL ROLE anon;
SELECT ok(pg_temp.denied($q$SELECT * FROM prm.global_search('Synthetic',NULL,50)$q$),'anon cannot execute search RPC');
SELECT ok(pg_temp.denied($q$SELECT prm.dismiss_path('99999999-9999-4999-8999-999999999999',NULL)$q$),'anon cannot execute dismissal RPC');
SELECT ok(pg_temp.visible_rows('companies') <= 0, 'anon unrelated has zero accessible rows from companies');
SELECT ok(pg_temp.visible_rows(rel) <= 0, 'anon unrelated denied '||rel)
  FROM unnest(ARRAY['snapshot_generations','snapshot_targets','snapshot_head','publication_authorizations',
      'pitch_atom_approval_events','pitch_atom_requests','computed_pitch_resonance_summary']) rel;
SELECT ok(pg_temp.visible_rows('contacts') <= 0, 'anon unrelated has zero accessible rows from contacts');
SELECT ok(pg_temp.visible_rows('contact_notes') <= 0, 'anon unrelated has zero accessible rows from contact_notes');
SELECT ok(pg_temp.visible_rows('deals') <= 0, 'anon unrelated has zero accessible rows from deals');
SELECT ok(pg_temp.visible_rows('deal_notes') <= 0, 'anon unrelated has zero accessible rows from deal_notes');
SELECT ok(pg_temp.visible_rows('tags') <= 0, 'anon unrelated has zero accessible rows from tags');
SELECT ok(pg_temp.visible_rows('tasks') <= 0, 'anon unrelated has zero accessible rows from tasks');
SELECT ok(pg_temp.visible_rows('configuration') <= 0, 'anon unrelated has zero accessible rows from configuration');
SELECT ok(pg_temp.visible_rows('sales') <= 0, 'anon unrelated has zero accessible rows from sales');
SELECT ok(pg_temp.visible_rows('trusted_identities') <= 0, 'anon unrelated has zero accessible rows from trusted_identities');
SELECT ok(pg_temp.visible_rows('contact_engine_state') <= 0, 'anon unrelated has zero accessible rows from contact_engine_state');
SELECT ok(pg_temp.visible_rows('company_engine_state') <= 0, 'anon unrelated has zero accessible rows from company_engine_state');
SELECT ok(pg_temp.visible_rows('relationships') <= 0, 'anon unrelated has zero accessible rows from relationships');
SELECT ok(pg_temp.visible_rows('computed_warm_paths') <= 0, 'anon unrelated has zero accessible rows from computed_warm_paths');
SELECT ok(pg_temp.visible_rows('pitch_atoms') <= 0, 'anon unrelated has zero accessible rows from pitch_atoms');
SELECT ok(pg_temp.visible_rows('computed_pitch_resonance') <= 0, 'anon unrelated has zero accessible rows from computed_pitch_resonance');
SELECT ok(pg_temp.visible_rows('dedupe_candidates') <= 0, 'anon unrelated has zero accessible rows from dedupe_candidates');
SELECT ok(pg_temp.visible_rows('dedupe_decisions') <= 0, 'anon unrelated has zero accessible rows from dedupe_decisions');
SELECT ok(pg_temp.visible_rows('dismissed_paths') <= 0, 'anon unrelated has zero accessible rows from dismissed_paths');
SELECT ok(pg_temp.visible_rows('contacts_summary') <= 0, 'anon unrelated has zero accessible rows from contacts_summary');
SELECT ok(pg_temp.visible_rows('companies_summary') <= 0, 'anon unrelated has zero accessible rows from companies_summary');
SELECT ok(pg_temp.visible_rows('computed_warm_paths_summary') <= 0, 'anon unrelated has zero accessible rows from computed_warm_paths_summary');
SELECT ok(pg_temp.visible_rows('activity_log') <= 0, 'anon unrelated has zero accessible rows from activity_log');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.companies(name) VALUES ('Denied')$q$), 'untrusted mutation denied');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.trusted_identities(user_id,capability) VALUES ('33333333-3333-4333-8333-333333333333','pat')$q$), 'untrusted mutation denied');
SELECT ok(pg_temp.denied($q$DELETE FROM prm.contacts WHERE id=1$q$), 'untrusted mutation denied');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',true);
SET LOCAL ROLE authenticated;
SELECT ok(pg_temp.visible_rows('companies') <= 0, 'authenticated unrelated has zero accessible rows from companies');
SELECT ok(pg_temp.visible_rows(rel) <= 0, 'authenticated unrelated denied '||rel)
  FROM unnest(ARRAY['snapshot_generations','snapshot_targets','snapshot_head','publication_authorizations',
      'pitch_atom_approval_events','pitch_atom_requests','computed_pitch_resonance_summary']) rel;
SELECT ok(pg_temp.visible_rows('contacts') <= 0, 'authenticated unrelated has zero accessible rows from contacts');
SELECT ok(pg_temp.visible_rows('contact_notes') <= 0, 'authenticated unrelated has zero accessible rows from contact_notes');
SELECT ok(pg_temp.visible_rows('deals') <= 0, 'authenticated unrelated has zero accessible rows from deals');
SELECT ok(pg_temp.visible_rows('deal_notes') <= 0, 'authenticated unrelated has zero accessible rows from deal_notes');
SELECT ok(pg_temp.visible_rows('tags') <= 0, 'authenticated unrelated has zero accessible rows from tags');
SELECT ok(pg_temp.visible_rows('tasks') <= 0, 'authenticated unrelated has zero accessible rows from tasks');
SELECT ok(pg_temp.visible_rows('configuration') <= 0, 'authenticated unrelated has zero accessible rows from configuration');
SELECT ok(pg_temp.visible_rows('sales') <= 0, 'authenticated unrelated has zero accessible rows from sales');
SELECT ok(pg_temp.visible_rows('trusted_identities') <= 0, 'authenticated unrelated has zero accessible rows from trusted_identities');
SELECT ok(pg_temp.visible_rows('contact_engine_state') <= 0, 'authenticated unrelated has zero accessible rows from contact_engine_state');
SELECT ok(pg_temp.visible_rows('company_engine_state') <= 0, 'authenticated unrelated has zero accessible rows from company_engine_state');
SELECT ok(pg_temp.visible_rows('relationships') <= 0, 'authenticated unrelated has zero accessible rows from relationships');
SELECT ok(pg_temp.visible_rows('computed_warm_paths') <= 0, 'authenticated unrelated has zero accessible rows from computed_warm_paths');
SELECT ok(pg_temp.visible_rows('pitch_atoms') <= 0, 'authenticated unrelated has zero accessible rows from pitch_atoms');
SELECT ok(pg_temp.visible_rows('computed_pitch_resonance') <= 0, 'authenticated unrelated has zero accessible rows from computed_pitch_resonance');
SELECT ok(pg_temp.visible_rows('dedupe_candidates') <= 0, 'authenticated unrelated has zero accessible rows from dedupe_candidates');
SELECT ok(pg_temp.visible_rows('dedupe_decisions') <= 0, 'authenticated unrelated has zero accessible rows from dedupe_decisions');
SELECT ok(pg_temp.visible_rows('dismissed_paths') <= 0, 'authenticated unrelated has zero accessible rows from dismissed_paths');
SELECT ok(pg_temp.visible_rows('contacts_summary') <= 0, 'authenticated unrelated has zero accessible rows from contacts_summary');
SELECT ok(pg_temp.visible_rows('companies_summary') <= 0, 'authenticated unrelated has zero accessible rows from companies_summary');
SELECT ok(pg_temp.visible_rows('computed_warm_paths_summary') <= 0, 'authenticated unrelated has zero accessible rows from computed_warm_paths_summary');
SELECT ok(pg_temp.visible_rows('activity_log') <= 0, 'authenticated unrelated has zero accessible rows from activity_log');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.companies(name) VALUES ('Denied')$q$), 'untrusted mutation denied');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.trusted_identities(user_id,capability) VALUES ('33333333-3333-4333-8333-333333333333','pat')$q$), 'untrusted mutation denied');
SELECT ok(pg_temp.denied($q$DELETE FROM prm.contacts WHERE id=1$q$), 'untrusted mutation denied');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',true);
SET LOCAL ROLE authenticated;
SELECT is((SELECT count(*) FROM prm.global_search('Synthetic',NULL,50)),0::bigint,'unrelated authenticated search returns zero');
SELECT ok(pg_temp.denied($q$SELECT prm.record_dedupe_decision('55555555-5555-4555-8555-555555555555',1,'accept',NULL,'88888888-8888-4888-8888-888888888888')$q$),'unrelated cannot record decisions');
SELECT ok(pg_temp.denied($q$SELECT prm.dismiss_path('99999999-9999-4999-8999-999999999999',NULL)$q$),'unrelated cannot dismiss paths');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
SET LOCAL ROLE authenticated;
SELECT lives_ok($q$INSERT INTO prm.companies(name) VALUES ('Pat positive')$q$, 'Pat can create CRM row with generated identity');
SELECT lives_ok($q$UPDATE prm.contacts SET tier='A' WHERE id=1$q$, 'Pat can edit own CRM columns');
SELECT ok(pg_temp.denied($q$UPDATE prm.contacts SET sales_id=1 WHERE id=1$q$), 'system attribution cannot be assigned');
SELECT ok(pg_temp.denied($q$UPDATE prm.contacts SET first_seen=now() WHERE id=1$q$), 'system clock cannot be assigned');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.contacts(id,first_name) VALUES (100,'spoof') ON CONFLICT(id) DO UPDATE SET first_name='spoof'$q$), 'identity spoof via upsert denied');
SELECT is(pg_temp.affected($q$UPDATE prm.contact_engine_state SET depth=99 WHERE contact_id=1$q$),0::bigint,'Pat cannot update Engine columns');
SELECT ok(pg_temp.denied($q$UPDATE prm.contacts SET classification='family' WHERE id=1$q$), 'derived references block family reclassification');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
SET LOCAL ROLE authenticated;
SELECT is((SELECT count(*) FROM prm.contacts WHERE classification='family'),0::bigint,'Engine cannot read family contacts');
SELECT is((SELECT count(*) FROM prm.contact_notes WHERE contact_id=3),0::bigint,'Engine cannot read family typed notes');
SELECT is(pg_temp.affected($q$UPDATE prm.contacts SET tier='B' WHERE id IN (1,2)$q$),0::bigint,'Engine bulk CRM update affects zero rows');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.contacts(first_name) VALUES ('Engine-owned CRM prohibited')$q$), 'Engine cannot create CRM data');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.contact_engine_state(contact_id,node_id,computed_at) VALUES (2,'person:two',now()),(3,'person:family',now())$q$), 'mixed family bulk publish rejected atomically');
SELECT is((SELECT count(*) FROM prm.contact_engine_state WHERE contact_id=2),0::bigint,'failed bulk publish leaves no partial row');
SELECT lives_ok($q$INSERT INTO prm.contact_engine_state(contact_id,node_id,computed_at) VALUES (2,'person:two',now())$q$, 'Engine can publish professional state');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.contact_engine_state(contact_id,node_id,computed_at) VALUES (1,'person:spoof',now()) ON CONFLICT(contact_id) DO UPDATE SET node_id=EXCLUDED.node_id$q$),'Engine upsert cannot rebind immutable canonical mapping');
SELECT ok(pg_temp.denied($q$UPDATE prm.contact_engine_state SET leverage='Infinity'::numeric WHERE contact_id=1$q$),'nonfinite leverage denied');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
INSERT INTO prm.dedupe_candidates(id,left_contact_id,right_contact_id,candidate_version,method,score,computed_at) VALUES ('77777777-7777-4777-8777-777777777777',1,2,2,'name_company_review',0.9,now());
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
SET LOCAL ROLE authenticated;
SELECT ok((SELECT count(*) FROM prm.global_search('Synthetic',NULL,50))>0,'Pat search positive through invoker RPC');
SELECT lives_ok($q$SELECT prm.record_dedupe_decision('55555555-5555-4555-8555-555555555555',1,'reject',NULL,'66666666-6666-4666-8666-666666666666')$q$,'identical replay succeeds before stale-version check');
SELECT lives_ok($q$SELECT prm.record_dedupe_decision_v2('77777777-7777-4777-8777-777777777777',2,'accept','reviewed','88888888-8888-4888-8888-888888888888',2)$q$,'Pat records current decision via narrow RPC');
SELECT lives_ok($q$SELECT prm.record_dedupe_decision_v2('77777777-7777-4777-8777-777777777777',2,'accept','reviewed','88888888-8888-4888-8888-888888888888',2)$q$,'complete decision payload replays safely');
SELECT is((SELECT count(*) FROM prm.dedupe_decisions),2::bigint,'replay creates no duplicate decision');
SELECT ok(pg_temp.denied($q$SELECT prm.record_dedupe_decision_v2('77777777-7777-4777-8777-777777777777',2,'accept','changed','88888888-8888-4888-8888-888888888888',2)$q$),'conflicting idempotency payload denied');
SELECT ok(pg_temp.denied($q$SELECT prm.record_dedupe_decision_v2('55555555-5555-4555-8555-555555555555',1,'accept',NULL,'99999999-9999-4999-8999-999999999999',1)$q$),'new stale-version decision rejected');
SELECT lives_ok($q$SELECT prm.dismiss_path_v2(path_id,generation_id,NULL) FROM prm.dismissed_paths$q$,'server-derived stable dismissal replays');
SELECT is((SELECT count(*) FROM prm.dismissed_paths),1::bigint,'dismissal replay creates no duplicate');
SELECT ok(pg_temp.denied($q$SELECT prm.dismiss_path_v2(path_id,generation_id,'changed') FROM prm.dismissed_paths$q$),'conflicting dismissal reason rejected');
RESET ROLE;
-- Retained receipts keep their actor FKs. Disable the Pat profile to prove
-- that revocation takes effect even with populated data.
UPDATE prm.sales SET disabled=true;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
SET LOCAL ROLE authenticated;
SELECT is((SELECT count(*) FROM prm.contacts),0::bigint,'disabled prior Pat fails closed');
SELECT is((SELECT count(*) FROM prm.contacts_summary),0::bigint,'disabled profile view fails closed');
SELECT ok(pg_temp.denied($q$INSERT INTO prm.companies(name) VALUES ('Denied')$q$),'disabled profile denies writes');
RESET ROLE;
SELECT is(prm_ci_proof.capture(),(SELECT snapshot FROM prm_ci_proof.before_migration),'public/Auth preservation remains true after authorization tests');
SELECT * FROM finish();
ROLLBACK;
