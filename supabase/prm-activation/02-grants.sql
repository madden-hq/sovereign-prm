-- Fragment executed after 01-role.sql inside a future reviewed read-write transaction.
-- Static checks only; runtime proof remains pending.
DO $prm_grants$
DECLARE
    target_role oid;
    relation record;
    column_entry record;
    function_entry record;
    sequence_name text;
    write_tables CONSTANT text[] := ARRAY[
        'contacts', 'companies', 'tasks', 'tags',
        'contact_notes', 'deal_notes', 'deals'
    ];
BEGIN
    IF current_setting('transaction_read_only') <> 'off' THEN
        RAISE EXCEPTION 'Requires an explicitly read-write transaction';
    END IF;

    SELECT oid INTO target_role
    FROM pg_catalog.pg_roles
    WHERE rolname = 'prm_pat'
      AND NOT rolcanlogin AND NOT rolinherit
      AND NOT rolbypassrls AND NOT rolsuper;
    IF target_role IS NULL THEN
        RAISE EXCEPTION 'Role prm_pat must exist with required restricted attributes';
    END IF;
    IF EXISTS (
        SELECT 1 FROM pg_catalog.pg_auth_members WHERE member = target_role
    ) THEN
        RAISE EXCEPTION 'Role prm_pat must not be a member of any role';
    END IF;

    -- Keep dynamic regprocedure signatures schema-qualified and unambiguous.
    PERFORM pg_catalog.set_config('search_path', 'pg_catalog', true);

    GRANT USAGE ON SCHEMA prm TO prm_pat;

    FOR relation IN
        SELECT c.oid, c.relname
        FROM pg_catalog.pg_class AS c
        JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
        WHERE n.nspname = 'prm' AND c.relkind IN ('r', 'p', 'v', 'm')
    LOOP
        IF relation.relname <> 'publication_authorizations' AND
           pg_catalog.has_table_privilege('authenticated', relation.oid, 'SELECT') THEN
            EXECUTE pg_catalog.format('GRANT SELECT ON TABLE %I.%I TO prm_pat',
                                      'prm', relation.relname);
        END IF;

        IF relation.relname = ANY (write_tables) THEN
            FOR column_entry IN
                SELECT a.attname, a.attnum
                FROM pg_catalog.pg_attribute AS a
                WHERE a.attrelid = relation.oid
                  AND a.attnum > 0 AND NOT a.attisdropped
            LOOP
                IF pg_catalog.has_column_privilege(
                    'authenticated', relation.oid, column_entry.attnum, 'INSERT'
                ) THEN
                    EXECUTE pg_catalog.format(
                        'GRANT INSERT (%I) ON TABLE %I.%I TO prm_pat',
                        column_entry.attname, 'prm', relation.relname);
                END IF;
                IF pg_catalog.has_column_privilege(
                    'authenticated', relation.oid, column_entry.attnum, 'UPDATE'
                ) THEN
                    EXECUTE pg_catalog.format(
                        'GRANT UPDATE (%I) ON TABLE %I.%I TO prm_pat',
                        column_entry.attname, 'prm', relation.relname);
                END IF;
            END LOOP;

            sequence_name := pg_catalog.pg_get_serial_sequence(
                pg_catalog.format('%I.%I', 'prm', relation.relname), 'id');
            IF sequence_name IS NOT NULL THEN
                EXECUTE pg_catalog.format('GRANT USAGE ON SEQUENCE %s TO prm_pat',
                                          sequence_name);
            END IF;
        END IF;
    END LOOP;

    -- These two tables have no serial id. Keep the reviewed column list explicit.
    GRANT SELECT ON prm.contact_source_keys, prm.contact_activity_metadata TO prm_pat;
    GRANT INSERT (contact_key, contact_id, payload_sha256) ON prm.contact_source_keys TO prm_pat;
    GRANT INSERT (contact_id, channel, observation_basis, first_seen_at, last_seen_at,
                  cadence_days, event_count, source_at, payload_sha256),
          UPDATE (first_seen_at, last_seen_at, cadence_days, event_count, source_at, payload_sha256)
      ON prm.contact_activity_metadata TO prm_pat;

    -- Phase 3 may be installed after restricted-role activation. Mirror only
    -- Pat operation inputs, never publication or stored receipt writes.
    IF to_regclass('prm.approval_input') IS NOT NULL THEN
        GRANT INSERT(atom_id,content_sha256,source_deck_sha256,action,idempotency_key),
          SELECT(receipt) ON prm.approval_input TO prm_pat;
        GRANT INSERT(candidate_id,candidate_version,decision,note,idempotency_key,survivor_contact_id),
          SELECT(receipt) ON prm.decision_input TO prm_pat;
        GRANT INSERT(path_id,expected_generation_id,reason),SELECT(receipt) ON prm.dismissal_input TO prm_pat;
    END IF;

    FOR function_entry IN
        SELECT p.oid
        FROM pg_catalog.pg_proc AS p
        JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
        WHERE n.nspname = 'prm' AND p.prokind = 'f' AND p.proname <> 'replace_intelligence_snapshot_v1'
          AND p.prorettype <> 'pg_catalog.trigger'::pg_catalog.regtype
          AND pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE')
    LOOP
        EXECUTE pg_catalog.format('GRANT EXECUTE ON FUNCTION %s TO prm_pat',
                                  function_entry.oid::pg_catalog.regprocedure);
    END LOOP;
END;
$prm_grants$;
