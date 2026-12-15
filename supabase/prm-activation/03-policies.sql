-- Fragment after 02-grants.sql inside a future reviewed BEGIN READ WRITE.
-- Activation HELD until hosted runtime/API/Auth tests plus exact-SHA independent
-- change AND rollback PASS. Static verification does not authorize activation.
DO $prm_policies$
DECLARE
    authenticated_oid oid;
    policy_entry record;
    table_name text;
    prior_default text;
BEGIN
    IF current_setting('transaction_read_only') <> 'off' THEN
        RAISE EXCEPTION 'Requires an explicitly read-write transaction';
    END IF;

    PERFORM pg_catalog.set_config('search_path', 'pg_catalog', true);
    SELECT oid INTO STRICT authenticated_oid
    FROM pg_catalog.pg_roles WHERE rolname = 'authenticated';

    -- Fail closed on unexpected policy roles before changing any policy.
    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_policy AS p
        JOIN pg_catalog.pg_class AS c ON c.oid = p.polrelid
        JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
        WHERE n.nspname = 'prm'
          AND authenticated_oid = ANY (p.polroles)
          AND p.polroles <> ARRAY[authenticated_oid]
    ) THEN
        RAISE EXCEPTION 'Unexpected roles on an authenticated prm policy';
    END IF;

    FOREACH table_name IN ARRAY ARRAY['dedupe_decisions', 'dismissed_paths']
    LOOP
        SELECT pg_catalog.pg_get_expr(d.adbin, d.adrelid)
        INTO prior_default
        FROM pg_catalog.pg_attrdef AS d
        JOIN pg_catalog.pg_attribute AS a
          ON a.attrelid = d.adrelid AND a.attnum = d.adnum
        JOIN pg_catalog.pg_class AS c ON c.oid = d.adrelid
        JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
        WHERE n.nspname = 'prm' AND c.relname = table_name
          AND a.attname = 'actor_id' AND NOT a.attisdropped;
        IF prior_default IS DISTINCT FROM 'auth.uid()' THEN
            RAISE EXCEPTION 'Expected auth.uid() default on prm.%.actor_id', table_name;
        END IF;
    END LOOP;

    FOR policy_entry IN
        SELECT p.polname, p.polroles, c.relname
        FROM pg_catalog.pg_policy AS p
        JOIN pg_catalog.pg_class AS c ON c.oid = p.polrelid
        JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
        WHERE n.nspname = 'prm' AND authenticated_oid = ANY (p.polroles)
    LOOP
        IF policy_entry.polroles IS DISTINCT FROM ARRAY[authenticated_oid] THEN
            RAISE EXCEPTION 'Unexpected roles on prm policy %', policy_entry.polname;
        END IF;
        -- TO alone preserves command, expressions and permissive/restrictive mode.
        EXECUTE pg_catalog.format(
            'ALTER POLICY %I ON prm.%I TO authenticated, prm_pat',
            policy_entry.polname, policy_entry.relname);
    END LOOP;

    CREATE FUNCTION prm.current_actor_id() RETURNS uuid
        LANGUAGE sql STABLE SECURITY DEFINER
        SET search_path = pg_catalog
        AS $$ SELECT auth.uid() $$;
    REVOKE ALL ON FUNCTION prm.current_actor_id()
        FROM PUBLIC, anon, authenticated, service_role;
    GRANT EXECUTE ON FUNCTION prm.current_actor_id() TO authenticated, prm_pat;

    ALTER TABLE prm.dedupe_decisions
        ALTER COLUMN actor_id SET DEFAULT prm.current_actor_id();
    ALTER TABLE prm.dismissed_paths
        ALTER COLUMN actor_id SET DEFAULT prm.current_actor_id();
END;
$prm_policies$;
