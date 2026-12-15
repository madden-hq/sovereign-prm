-- Retained-data runtime closure fragment for a future reviewed BEGIN READ WRITE.
-- Operator must SET LOCAL statement_timeout = '20s' and lock_timeout = '8s'
-- before invoking this DO: an active DO deadline must be bounded at entry.
-- This fragment also sets both local limits; it never overrides role/DB defaults.
-- Runtime CI must exercise old JWT and in-flight closure, verify retained rows,
-- legacy fingerprints and unchanged defaults. This file alone is not complete
-- exposure/deploy rollback or PASS. Operator removes only appended PRM exposure
-- separately. Appended policy roles may remain inert after capability revocation.
DO $prm_close$
DECLARE
    target_role oid;
    relation record;
    column_entry record;
BEGIN
    PERFORM pg_catalog.set_config('lock_timeout', '8s', true);
    PERFORM pg_catalog.set_config('statement_timeout', '20s', true);

    IF current_setting('transaction_read_only') <> 'off' THEN
        RAISE EXCEPTION 'Requires an explicitly read-write transaction';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_db_role_setting AS s
        JOIN pg_catalog.pg_database AS d ON d.oid = s.setdatabase
        WHERE d.datname = current_database() AND s.setrole = 0
          AND 'default_transaction_read_only=on' = ANY (s.setconfig)
    ) THEN
        RAISE EXCEPTION 'Database default_transaction_read_only=on required';
    END IF;

    SELECT oid INTO target_role FROM pg_catalog.pg_roles
    WHERE rolname = 'prm_pat'
      AND NOT (rolcanlogin OR rolinherit OR rolsuper OR rolbypassrls
               OR rolcreatedb OR rolcreaterole OR rolreplication);
    IF target_role IS NULL THEN
        RAISE EXCEPTION 'prm_pat must exist with restricted attributes';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_auth_members WHERE member = target_role) THEN
        RAISE EXCEPTION 'prm_pat must not be a member of any role';
    END IF;

    -- Drain existing operations before revoking access; timeout aborts transaction.
    -- ONLY avoids implicit descendant locking outside deterministic relname order.
    -- Locks remain held through the enclosing transaction commit.
    FOR relation IN
        SELECT c.relname FROM pg_catalog.pg_class AS c
        JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
        WHERE n.nspname = 'prm' AND c.relkind IN ('r', 'p')
        ORDER BY c.relname COLLATE "C"
    LOOP
        EXECUTE pg_catalog.format(
            'LOCK TABLE ONLY %I.%I IN ACCESS EXCLUSIVE MODE', 'prm', relation.relname);
    END LOOP;

    REVOKE prm_pat FROM authenticator;
    REVOKE ALL PRIVILEGES ON SCHEMA prm FROM prm_pat;
    REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA prm FROM prm_pat;
    REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA prm FROM prm_pat;
    REVOKE ALL PRIVILEGES ON ALL FUNCTIONS IN SCHEMA prm FROM prm_pat;

    -- Table ACL revocation does not clear independent column ACLs.
    FOR column_entry IN
        SELECT c.relname, a.attname FROM pg_catalog.pg_class AS c
        JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
        JOIN pg_catalog.pg_attribute AS a ON a.attrelid = c.oid
        WHERE n.nspname = 'prm' AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
          AND a.attnum > 0 AND NOT a.attisdropped
        ORDER BY c.relname COLLATE "C", a.attnum
    LOOP
        EXECUTE pg_catalog.format(
            'REVOKE INSERT (%I), UPDATE (%I), REFERENCES (%I) ON TABLE %I.%I FROM prm_pat',
            column_entry.attname, column_entry.attname, column_entry.attname,
            'prm', column_entry.relname);
    END LOOP;

    UPDATE prm.sales SET disabled = true
    WHERE user_id IN (
        SELECT ti.user_id FROM prm.trusted_identities AS ti
        JOIN auth.users AS u ON u.id = ti.user_id
        WHERE u.role = 'prm_pat' AND ti.capability = 'pat'
    );
END;
$prm_close$;
