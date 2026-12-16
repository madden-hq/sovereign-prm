BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SET LOCAL search_path=pg_catalog,extensions;
SELECT no_plan();
DO $proof$
BEGIN
  IF has_any_column_privilege('authenticated','prm.pitch_atoms','UPDATE')
     OR has_column_privilege('authenticated','prm.pitch_atoms','content_sha256','INSERT')
     OR has_column_privilege('authenticated','prm.pitch_atoms','computed_at','INSERT')
     OR NOT has_column_privilege('authenticated','prm.pitch_atoms','source_deck_sha256','INSERT')
     OR EXISTS (SELECT FROM pg_class WHERE relnamespace='prm'::regnamespace
       AND relname IN ('approval_input','snapshot_input','decision_input','dismissal_input')
       AND (has_column_privilege('authenticated',oid,'receipt','INSERT')
         OR has_any_column_privilege('anon',oid,'INSERT')
         OR has_any_column_privilege('service_role',oid,'INSERT')))
  THEN RAISE EXCEPTION 'Unexpected draft or operation ACL'; END IF;
  IF prm.phase3_hash('{"category":"Commercial_Traction","claim_summary":"Synthetic pilot","id":"44444444-1111-4111-8111-111111111111","ordered_proof_points":["First","Second"],"schema_version":"prm.pitch-atom.v1","slug":"traction-v1","source_deck_sha256":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd","title":"Café 🚀"}')
     <> 'a3da0664bd72a850174399cc6b9b7c19225042b9dc52855c8eb4ca2b916ee332'
  THEN RAISE EXCEPTION 'Noncanonical content hash'; END IF;
END $proof$;
SELECT pass('A3 atom hash, immutable atom content and protected operation receipts');
SELECT * FROM finish();
ROLLBACK;
