-- SYSA-680: user21df7821 authorizes the public/dxd/network/family/vecs/telemetry write freeze.
-- User ruling 1c64eefa: provider-owned storage/realtime/vault are explicitly exempt
-- from trigger attachment; 04-audit still enforces prm_pat storage write refusal.
-- Caller: BEGIN READ WRITE; SET LOCAL lock_timeout = '10s';
-- SET LOCAL statement_timeout = '20s'; then include this fragment and COMMIT.
-- Never change the database default here. Fingerprint existing ACLs, definitions,
-- data AND existing triggers separately before/after; no exact catalog parity claim.
-- Retain manifest for rollback. Safe default closure RETAINS verified guards:
-- default read-only alone cannot stop pooled PostgREST writes. Removal requires
-- conditional user authorization and verification against this retained snapshot.
DO $legacy_freeze$
DECLARE
    targets constant text[] := ARRAY['public', 'dxd', 'network', 'family', 'vecs', 'telemetry'];
    relation record;
    admin_super boolean;
    guard_oid oid;
BEGIN
    IF current_database() <> 'postgres' OR to_regnamespace('prm') IS NULL
       OR current_setting('transaction_read_only') <> 'off'
       OR current_setting('lock_timeout')::interval <> interval '10 seconds'
       OR current_setting('statement_timeout')::interval <> interval '20 seconds' THEN
        RAISE EXCEPTION 'Requires postgres/prm, explicit BEGIN READ WRITE, 10s lock/20s statement limits';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_db_role_setting s
        JOIN pg_catalog.pg_database d ON d.oid = s.setdatabase
        WHERE d.datname = current_database() AND s.setrole = 0
        AND 'default_transaction_read_only=on' = ANY(s.setconfig)) THEN
        RAISE EXCEPTION 'Database catalog default read-only ON required';
    END IF;
    SELECT rolsuper INTO admin_super FROM pg_catalog.pg_roles WHERE rolname = current_user;
    IF current_user IN ('anon', 'authenticated', 'service_role', 'prm_pat')
       OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_namespace n WHERE n.nspname = 'prm'
           AND (admin_super OR pg_catalog.pg_has_role(current_user, n.nspowner, 'USAGE'))) THEN
        RAISE EXCEPTION 'Administrative schema ownership required';
    END IF;
    IF to_regclass('prm.legacy_freeze_manifest') IS NOT NULL OR EXISTS (
        SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'prm' AND p.proname = 'refuse_legacy_write') OR EXISTS (
        SELECT 1 FROM pg_catalog.pg_trigger WHERE tgname = 'prm_legacy_freeze_guard') THEN
        RAISE EXCEPTION 'Freeze function, manifest or trigger name collision';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = ANY(targets) AND (c.relkind = 'f' OR
          (c.relkind IN ('r', 'p') AND NOT (admin_super OR
            pg_catalog.pg_has_role(current_user, c.relowner, 'USAGE'))))) THEN
        RAISE EXCEPTION 'Foreign target or insufficient owner coverage (BYPASSRLS is insufficient)';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_inherits i
        JOIN pg_catalog.pg_class p ON p.oid = i.inhparent
        JOIN pg_catalog.pg_class c ON c.oid = i.inhrelid
        JOIN pg_catalog.pg_namespace pn ON pn.oid = p.relnamespace
        JOIN pg_catalog.pg_namespace cn ON cn.oid = c.relnamespace
        WHERE (pn.nspname = ANY(targets) OR cn.nspname = ANY(targets))
          AND (pn.oid <> cn.oid OR p.relkind NOT IN ('r', 'p') OR c.relkind NOT IN ('r', 'p'))) THEN
        RAISE EXCEPTION 'Unsupported cross-schema partition/inheritance topology';
    END IF;
    FOR relation IN SELECT c.oid, n.nspname, c.relname FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = ANY(targets) AND c.relkind IN ('r', 'p')
        ORDER BY n.nspname COLLATE "C", c.relname COLLATE "C"
    LOOP
        EXECUTE pg_catalog.format('LOCK TABLE ONLY %I.%I IN ACCESS EXCLUSIVE MODE', relation.nspname, relation.relname);
    END LOOP;
    CREATE TABLE prm.legacy_freeze_manifest (
        relation_oid oid PRIMARY KEY, schema_name text, table_name text, prior_triggers jsonb);
    REVOKE ALL ON prm.legacy_freeze_manifest FROM PUBLIC, anon, authenticated, service_role, prm_pat;
    INSERT INTO prm.legacy_freeze_manifest
        SELECT c.oid, n.nspname, c.relname, COALESCE((SELECT jsonb_agg(jsonb_build_array(
            t.tgname, pg_catalog.pg_get_triggerdef(t.oid), t.tgenabled,
            pg_catalog.obj_description(t.oid, 'pg_trigger')) ORDER BY t.tgname COLLATE "C")
            FROM pg_catalog.pg_trigger t WHERE t.tgrelid = c.oid AND NOT t.tgisinternal), '[]'::jsonb)
        FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = ANY(targets) AND c.relkind IN ('r', 'p');
    EXECUTE $ddl$CREATE FUNCTION prm.refuse_legacy_write() RETURNS trigger
        LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog
        AS 'BEGIN RAISE EXCEPTION ''SYSA-680 legacy writes frozen'' USING ERRCODE = ''25006''; END;'$ddl$;
    REVOKE EXECUTE ON FUNCTION prm.refuse_legacy_write() FROM PUBLIC, anon, authenticated, service_role, prm_pat;
    guard_oid := 'prm.refuse_legacy_write()'::regprocedure;
    FOR relation IN SELECT * FROM prm.legacy_freeze_manifest
        ORDER BY schema_name COLLATE "C", table_name COLLATE "C"
    LOOP
        EXECUTE pg_catalog.format('CREATE TRIGGER prm_legacy_freeze_guard BEFORE INSERT OR UPDATE OR DELETE OR TRUNCATE ON %I.%I FOR EACH STATEMENT EXECUTE FUNCTION prm.refuse_legacy_write()', relation.schema_name, relation.table_name);
        EXECUTE pg_catalog.format('ALTER TABLE ONLY %I.%I ENABLE ALWAYS TRIGGER prm_legacy_freeze_guard', relation.schema_name, relation.table_name);
        EXECUTE pg_catalog.format('COMMENT ON TRIGGER prm_legacy_freeze_guard ON %I.%I IS %L', relation.schema_name, relation.table_name, 'SYSA-680 legacy freeze v1');
    END LOOP;
    IF EXISTS (SELECT 1 FROM prm.legacy_freeze_manifest m FULL JOIN (
        SELECT c.oid, n.nspname, c.relname FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = ANY(targets) AND c.relkind IN ('r', 'p')
    ) c ON c.oid = m.relation_oid
        LEFT JOIN pg_catalog.pg_trigger t ON t.tgrelid = c.oid AND t.tgname = 'prm_legacy_freeze_guard'
        WHERE m.relation_oid IS NULL OR c.oid IS NULL OR m.schema_name <> c.nspname
           OR m.table_name <> c.relname OR t.oid IS NULL OR t.tgisinternal
           OR t.tgenabled <> 'A' OR t.tgtype <> 62 OR t.tgfoid <> guard_oid) THEN
        RAISE EXCEPTION 'Freeze manifest/target/guard coverage mismatch';
    END IF;
END;
$legacy_freeze$;
