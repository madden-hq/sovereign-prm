BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SET LOCAL search_path=pg_catalog,extensions;
SELECT no_plan();
DO $proof$
BEGIN
  IF EXISTS (SELECT FROM pg_class c WHERE c.relnamespace='prm'::regnamespace
    AND c.relkind='r' AND (NOT c.relrowsecurity OR NOT c.relforcerowsecurity))
    OR EXISTS (SELECT FROM pg_roles WHERE rolname IN ('authenticated','prm_pat')
      AND (rolsuper OR rolbypassrls))
  THEN RAISE EXCEPTION 'Expected FORCE RLS and restricted roles'; END IF;
  IF EXISTS (SELECT FROM pg_class c CROSS JOIN pg_roles r
    WHERE c.relnamespace='prm'::regnamespace AND c.relkind='r'
    AND c.relname IN ('snapshot_generations','snapshot_targets','snapshot_head',
        'publication_authorizations','pitch_atom_approval_events','pitch_atom_requests',
        'dedupe_decisions','dismissed_paths','computed_warm_paths','computed_pitch_resonance')
    AND r.rolname IN ('authenticated','anon','service_role','prm_pat')
    AND (has_any_column_privilege(r.oid,c.oid,'INSERT,UPDATE')
      OR has_table_privilege(r.oid,c.oid,'DELETE,TRUNCATE')
      OR (r.rolname IN ('anon','service_role') AND has_any_column_privilege(r.oid,c.oid,'SELECT'))))
  THEN RAISE EXCEPTION 'Unexpected physical ledger privilege'; END IF;
  IF (SELECT count(*) FROM pg_proc WHERE pronamespace='prm'::regnamespace
    AND proname IN ('read_intelligence_snapshot_v1','replace_intelligence_snapshot_v1',
        'record_dedupe_decision_v2','record_pitch_atom_approval_v1','dismiss_path_v2')
    AND NOT prosecdef AND proconfig @> ARRAY['search_path=pg_catalog']
    AND has_function_privilege('authenticated',oid,'EXECUTE')
    AND NOT has_function_privilege('anon',oid,'EXECUTE')
    AND NOT has_function_privilege('service_role',oid,'EXECUTE'))<>5
  THEN RAISE EXCEPTION 'Unexpected RPC privileges'; END IF;
  IF EXISTS (SELECT FROM pg_proc WHERE pronamespace='prm'::regnamespace
    AND prorettype='trigger'::regtype AND has_function_privilege('authenticated',oid,'EXECUTE'))
  THEN RAISE EXCEPTION 'Callable trigger'; END IF;
  IF EXISTS (SELECT FROM pg_class WHERE relnamespace='prm'::regnamespace AND relkind='v'
    AND reloptions @> ARRAY['security_invoker=true'] IS NOT TRUE)
  THEN RAISE EXCEPTION 'Non-invoker view'; END IF;
END $proof$;
SELECT pass('G6 invokers, RLS and ledger ACLs');
SELECT * FROM finish();
ROLLBACK;
