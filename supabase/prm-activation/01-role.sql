-- Fragment for a future reviewed BEGIN READ WRITE operator; not a CI migration.
-- Activation remains HELD for remaining boundary/closure files, actual hosted
-- runtime/Auth/API proof, and exact-SHA independent Anthropic PASS on change
-- AND rollback.
DO $prm_role$
BEGIN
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

    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_namespace WHERE nspname = 'prm') THEN
        RAISE EXCEPTION 'Required prm schema is absent';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_roles
        WHERE rolname = current_user AND (rolsuper OR rolbypassrls)
    ) THEN
        RAISE EXCEPTION 'Current user must be superuser or BYPASSRLS';
    END IF;

    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'prm_pat') THEN
        RAISE EXCEPTION 'Role prm_pat already exists';
    END IF;

    CREATE ROLE prm_pat NOLOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS
        NOCREATEDB NOCREATEROLE NOREPLICATION;
    ALTER ROLE prm_pat SET statement_timeout = '8s';
    GRANT prm_pat TO authenticator WITH ADMIN FALSE, INHERIT FALSE, SET TRUE;
END;
$prm_role$;
