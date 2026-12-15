-- Retained-data runtime closure fragment for a future reviewed BEGIN READ WRITE.
-- Operator must SET LOCAL statement_timeout = '20s' and lock_timeout = '8s'
-- before invoking this DO: an active DO deadline must be bounded at entry.
-- This fragment sets both local limits and atomically restores the DB default ON.
-- Runtime CI must exercise old JWT and in-flight closure, verify retained rows,
-- normalized legacy parity only; exact pre-activation catalog parity is not claimed.
-- This file alone is not complete
-- exposure/deploy rollback or PASS. Operator removes only appended PRM exposure
-- separately. Appended policy roles may remain inert after capability revocation.
-- User ruling 1c64eefa: provider-owned storage/realtime/vault are explicitly exempt
-- from trigger attachment; 04-audit still enforces prm_pat storage write refusal.
DO $prm_close$
DECLARE
    targets constant text[] := ARRAY['public', 'dxd', 'network', 'family', 'vecs', 'telemetry'];
    guard_function oid;
    current_triggers jsonb;
    target_role oid;
    relation record;
    column_entry record;
BEGIN
    PERFORM pg_catalog.set_config('lock_timeout', '8s', true);
    PERFORM pg_catalog.set_config('statement_timeout', '20s', true);

    IF current_database() <> 'postgres' OR current_setting('transaction_read_only') <> 'off' THEN
        RAISE EXCEPTION 'Requires an explicitly read-write transaction';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_db_role_setting AS s
        JOIN pg_catalog.pg_database AS d ON d.oid = s.setdatabase
        WHERE d.datname = current_database() AND s.setrole = 0
          AND 'default_transaction_read_only=off' = ANY (s.setconfig)
    ) THEN
        RAISE EXCEPTION 'Active database default_transaction_read_only=off required';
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

    -- Verify and retain the legacy freeze permanently: default ON does not stop
    -- existing pooled/PostgREST READ WRITE transactions. No legacy ACL changes.
    guard_function := pg_catalog.to_regprocedure('prm.refuse_legacy_write()');
    IF guard_function IS NULL OR pg_catalog.to_regclass('prm.legacy_freeze_manifest') IS NULL THEN
        RAISE EXCEPTION 'Retained legacy freeze function and manifest required';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_proc p
        JOIN pg_catalog.pg_language l ON l.oid = p.prolang
        WHERE p.oid = guard_function AND l.lanname = 'plpgsql'
          AND p.prosrc = 'BEGIN RAISE EXCEPTION ''SYSA-680 legacy writes frozen'' USING ERRCODE = ''25006''; END;'
          AND p.prokind = 'f' AND p.pronargs = 0 AND p.pronargdefaults = 0
          AND p.prorettype = 'pg_catalog.trigger'::regtype
          AND NOT p.prosecdef AND NOT p.proretset AND NOT p.proisstrict
          AND NOT p.proleakproof AND p.provolatile = 'v'
          AND p.proconfig = ARRAY['search_path=pg_catalog']::text[]
    ) THEN
        RAISE EXCEPTION 'Legacy freeze function definition mismatch';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = ANY(targets) AND c.relkind = 'f') OR EXISTS (
        SELECT 1 FROM pg_catalog.pg_inherits i
        JOIN pg_catalog.pg_class p ON p.oid = i.inhparent
        JOIN pg_catalog.pg_class c ON c.oid = i.inhrelid
        JOIN pg_catalog.pg_namespace pn ON pn.oid = p.relnamespace
        JOIN pg_catalog.pg_namespace cn ON cn.oid = c.relnamespace
        WHERE (pn.nspname = ANY(targets) OR cn.nspname = ANY(targets))
          AND (pn.oid <> cn.oid OR p.relkind NOT IN ('r', 'p') OR c.relkind NOT IN ('r', 'p'))) THEN
        RAISE EXCEPTION 'Unsupported foreign target or partition/inheritance topology';
    END IF;
    FOR relation IN
        SELECT n.nspname, c.relname FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = ANY(targets) AND c.relkind IN ('r', 'p')
        ORDER BY n.nspname COLLATE "C", c.relname COLLATE "C"
    LOOP
        EXECUTE pg_catalog.format(
            'LOCK TABLE ONLY %I.%I IN ACCESS EXCLUSIVE MODE', relation.nspname, relation.relname);
    END LOOP;
    IF EXISTS (SELECT 1 FROM prm.legacy_freeze_manifest m FULL JOIN (
        SELECT c.oid, n.nspname, c.relname FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = ANY(targets) AND c.relkind IN ('r', 'p')
    ) c ON c.oid = m.relation_oid
        LEFT JOIN pg_catalog.pg_trigger t ON t.tgrelid = c.oid AND t.tgname = 'prm_legacy_freeze_guard'
        WHERE m.relation_oid IS NULL OR c.oid IS NULL
           OR m.schema_name IS DISTINCT FROM c.nspname
           OR m.table_name IS DISTINCT FROM c.relname OR t.oid IS NULL
           OR t.tgisinternal IS DISTINCT FROM false
           OR t.tgqual IS NOT NULL OR t.tgnargs <> 0
           OR t.tgargs IS DISTINCT FROM ''::bytea
           OR t.tgattr IS DISTINCT FROM ''::int2vector
           OR t.tgenabled IS DISTINCT FROM 'A' OR t.tgtype IS DISTINCT FROM 62
           OR t.tgfoid IS DISTINCT FROM guard_function
           OR pg_catalog.obj_description(t.oid, 'pg_trigger') IS DISTINCT FROM 'SYSA-680 legacy freeze v1') THEN
        RAISE EXCEPTION 'Retained freeze manifest/target/owned guard mismatch';
    END IF;
    FOR relation IN
        SELECT m.*, t.oid AS guard_oid FROM prm.legacy_freeze_manifest m
        JOIN pg_catalog.pg_trigger t ON t.tgrelid = m.relation_oid
            AND t.tgname = 'prm_legacy_freeze_guard'
    LOOP
        -- The preceding check proves this OID is the exact owned freeze trigger.
        SELECT COALESCE(jsonb_agg(jsonb_build_array(
            t.tgname, pg_catalog.pg_get_triggerdef(t.oid), t.tgenabled,
            pg_catalog.obj_description(t.oid, 'pg_trigger')) ORDER BY t.tgname COLLATE "C"), '[]'::jsonb)
        INTO current_triggers FROM pg_catalog.pg_trigger t
        WHERE t.tgrelid = relation.relation_oid AND NOT t.tgisinternal
          AND t.oid <> relation.guard_oid;
        IF current_triggers IS DISTINCT FROM relation.prior_triggers THEN
            RAISE EXCEPTION 'Preexisting legacy triggers differ from retained manifest';
        END IF;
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

    EXECUTE 'ALTER DATABASE postgres SET default_transaction_read_only=on';
END;
$prm_close$;
