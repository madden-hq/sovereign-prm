-- Conservative catalog gate: necessary but not sufficient for activation.
-- Hosted API, edge, storage and GraphQL denial evidence is still required.
-- Activation remains HELD. This audit changes no legacy ACLs or data.
-- has_* checks include effective PUBLIC privileges, not just explicit ACL rows.
DO $audit$
DECLARE
    pat_oid oid;
    auth_oid oid;
    runtime_role record;
    unsafe_role boolean;
    finding record;
BEGIN
    SELECT oid,
           rolcanlogin OR rolinherit OR rolsuper OR rolbypassrls OR
           rolcreatedb OR rolcreaterole OR rolreplication
      INTO pat_oid, unsafe_role
      FROM pg_catalog.pg_roles
     WHERE rolname = 'prm_pat';

    IF pat_oid IS NULL THEN
        RAISE EXCEPTION 'prm_pat: absent role';
    END IF;
    IF unsafe_role THEN
        RAISE EXCEPTION 'prm_pat: unsafe role flags';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_auth_members WHERE member = pat_oid) THEN
        RAISE EXCEPTION 'prm_pat: role membership';
    END IF;

    -- Auth owns auth writes (user ruling 8b2926d7); login/inherit flags
    -- are legitimate here. Preserve existing provider-owned Auth CREATEROLE;
    -- full attribute fingerprint proof is still required (role_config excludes attributes).
    SELECT oid,
           rolsuper OR rolbypassrls OR rolcreatedb OR rolreplication
      INTO auth_oid, unsafe_role
      FROM pg_catalog.pg_roles
     WHERE rolname = 'supabase_auth_admin';

    IF auth_oid IS NULL THEN
        RAISE EXCEPTION 'supabase_auth_admin: absent role';
    END IF;
    IF unsafe_role THEN
        RAISE EXCEPTION 'supabase_auth_admin: unsafe role flags';
    END IF;

    FOR runtime_role IN
        SELECT pat_oid AS role_oid, 'prm_pat'::text AS role_name
        UNION ALL
        SELECT auth_oid, 'supabase_auth_admin'::text
    LOOP
        FOR finding IN
            WITH legacy AS (
                SELECT oid, nspname
                  FROM pg_catalog.pg_namespace
                 WHERE (nspname IN ('public', 'network', 'dxd', 'family',
                                   'telemetry', 'storage', 'auth', 'vecs')
                   AND (runtime_role.role_name = 'prm_pat' OR nspname <> 'auth'))
                    OR (runtime_role.role_name = 'supabase_auth_admin' AND nspname = 'prm')
            )
            SELECT pg_catalog.format('%I', n.nspname) AS object_name,
                   'schema CREATE'::text AS category
              FROM legacy n
             WHERE pg_catalog.has_schema_privilege(runtime_role.role_oid, n.oid, 'CREATE')
            UNION ALL
            SELECT pg_catalog.format('%I.%I', n.nspname, c.relname),
                   'table ' || privilege
              FROM legacy n
              JOIN pg_catalog.pg_class c ON c.relnamespace = n.oid
              CROSS JOIN (VALUES ('INSERT'), ('UPDATE'), ('DELETE'), ('TRUNCATE'),
                                 ('TRIGGER'), ('REFERENCES')) AS p(privilege)
             WHERE c.relkind IN ('r', 'p', 'v', 'm', 'f')
               AND pg_catalog.has_table_privilege(runtime_role.role_oid, c.oid, privilege)
            UNION ALL
            SELECT pg_catalog.format('%I.%I.%I', n.nspname, c.relname, a.attname),
                   'column ' || privilege
              FROM legacy n
              JOIN pg_catalog.pg_class c ON c.relnamespace = n.oid
              JOIN pg_catalog.pg_attribute a ON a.attrelid = c.oid
              CROSS JOIN (VALUES ('INSERT'), ('UPDATE'), ('REFERENCES')) AS p(privilege)
             WHERE c.relkind IN ('r', 'p', 'v', 'm', 'f')
               AND a.attnum > 0 AND NOT a.attisdropped
               AND pg_catalog.has_column_privilege(runtime_role.role_oid, c.oid, a.attnum, privilege)
            UNION ALL
            SELECT pg_catalog.format('%I.%I', n.nspname, c.relname),
                   'sequence ' || privilege
              FROM legacy n
              JOIN pg_catalog.pg_class c ON c.relnamespace = n.oid
              CROSS JOIN (VALUES ('USAGE'), ('UPDATE')) AS p(privilege)
             WHERE c.relkind = 'S'
               AND pg_catalog.has_sequence_privilege(runtime_role.role_oid, c.oid, privilege)
            UNION ALL
            SELECT pg_catalog.format('%I.%I(%s)', n.nspname, p.proname,
                                     pg_catalog.pg_get_function_identity_arguments(p.oid)),
                   'SECURITY DEFINER EXECUTE'
              FROM legacy n
              JOIN pg_catalog.pg_proc p ON p.pronamespace = n.oid
             WHERE p.prosecdef
               AND pg_catalog.has_function_privilege(runtime_role.role_oid, p.oid, 'EXECUTE')
        LOOP
            RAISE EXCEPTION '%: %: %', runtime_role.role_name,
                                      finding.object_name, finding.category;
        END LOOP;
    END LOOP;
END;
$audit$;
