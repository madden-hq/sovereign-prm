-- SYSA-601 increment 2: unexecuted draft; NOT activation-ready.
-- Preserve all increment-1 column grants. No publisher/RPC activation here.
BEGIN;

-- FORCE RLS requires the same controlled migration owner as increment 1.
DO $bootstrap$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = current_user
                 AND (rolsuper OR rolbypassrls)) THEN
    RAISE EXCEPTION 'PRM guards require a controlled BYPASSRLS migration owner';
  END IF;
END;
$bootstrap$;

-- Empty arrays are canonical PostgreSQL zero-dimensional arrays. Nonempty
-- arrays must be exactly one-dimensional, one-based, distinct and null-free.
CREATE FUNCTION prm.guard_crm_arrays() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog
AS $fn$
BEGIN
  IF TG_TABLE_SCHEMA <> 'prm' OR TG_OP NOT IN ('INSERT', 'UPDATE')
     OR prm.current_capability() IS DISTINCT FROM 'pat' THEN
    RAISE EXCEPTION 'Unauthorized CRM guard invocation';
  END IF;
  IF TG_TABLE_NAME = 'contacts' THEN
    IF prm.valid_array(NEW.tags, true) IS NOT TRUE OR NEW.tags IS NULL
       OR EXISTS (SELECT 1 FROM unnest(NEW.tags) AS x(id)
                  WHERE NOT EXISTS (SELECT 1 FROM prm.tags AS t WHERE t.id = x.id)) THEN
      RAISE EXCEPTION 'Invalid or unknown contact tags';
    END IF;
  ELSIF TG_TABLE_NAME = 'deals' THEN
    IF NEW.contact_ids IS NULL OR prm.valid_array(NEW.contact_ids, true) IS NOT TRUE
       OR NEW.categories IS NULL OR prm.valid_array(NEW.categories, true) IS NOT TRUE
       OR EXISTS (SELECT 1 FROM unnest(NEW.contact_ids) AS x(id)
                  WHERE NOT EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = x.id)) THEN
      RAISE EXCEPTION 'Invalid deal arrays or unknown contact';
    END IF;
    NEW.updated_at := clock_timestamp();
  ELSE
    RAISE EXCEPTION 'Unsupported CRM guard table';
  END IF;
  RETURN NEW;
END;
$fn$;

-- No caller contacts UPDATE privilege is needed. Only these static Engine
-- tables/columns can acquire locks; no arguments, dynamic SQL or mutation.
-- VOLATILE trigger queries get fresh READ COMMITTED snapshots after waits.
-- Reject stronger snapshot isolation rather than risk a stale reference scan.
CREATE FUNCTION prm.guard_engine_contacts() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $fn$
DECLARE
  ids bigint[];
  contact_row record;
  locked_count integer := 0;
BEGIN
  IF TG_TABLE_SCHEMA <> 'prm' OR TG_OP NOT IN ('INSERT', 'UPDATE')
     OR prm.current_capability() IS DISTINCT FROM 'engine'
     OR current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Engine publishing requires trusted Engine and READ COMMITTED';
  END IF;
  CASE TG_TABLE_NAME
    WHEN 'contact_engine_state' THEN ids := ARRAY[NEW.contact_id];
    WHEN 'relationships' THEN ids := ARRAY[NEW.source_contact_id, NEW.target_contact_id];
    WHEN 'computed_warm_paths' THEN
      IF prm.valid_array(NEW.ordered_contact_ids, true) IS NOT TRUE
         OR NEW.ordered_contact_ids IS NULL
         OR prm.valid_array(NEW.ordered_edge_types, false) IS NOT TRUE
         OR NEW.ordered_edge_types IS NULL THEN
        RAISE EXCEPTION 'Invalid path arrays';
      END IF;
      ids := NEW.ordered_contact_ids || ARRAY[NEW.target_contact_id, NEW.primary_connector_id];
    WHEN 'computed_pitch_resonance' THEN
      ids := ARRAY[NEW.target_contact_id];
      IF NOT EXISTS (SELECT 1 FROM prm.pitch_atoms AS a
                     WHERE a.id = NEW.pitch_atom_id AND a.category = NEW.category) THEN
        RAISE EXCEPTION 'Resonance category must match immutable atom category';
      END IF;
    WHEN 'dedupe_candidates' THEN ids := ARRAY[NEW.left_contact_id, NEW.right_contact_id];
    ELSE RAISE EXCEPTION 'Unsupported Engine guard table';
  END CASE;
  IF EXISTS (SELECT 1 FROM unnest(ids) AS x(id) WHERE id IS NULL) THEN
    RAISE EXCEPTION 'Null Engine contact reference';
  END IF;
  FOR contact_row IN
    SELECT c.id, c.classification FROM prm.contacts AS c
    WHERE c.id = ANY(ids) ORDER BY c.id FOR UPDATE OF c
  LOOP
    locked_count := locked_count + 1;
    IF contact_row.classification <> 'professional' THEN
      RAISE EXCEPTION 'Engine references require professional contacts';
    END IF;
  END LOOP;
  IF locked_count <> (SELECT count(DISTINCT id) FROM unnest(ids) AS x(id)) THEN
    RAISE EXCEPTION 'Unknown Engine contact reference';
  END IF;
  RETURN NEW;
END;
$fn$;

CREATE FUNCTION prm.guard_contact_classification() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $fn$
BEGIN
  IF TG_TABLE_SCHEMA <> 'prm' OR TG_TABLE_NAME <> 'contacts'
     OR TG_OP NOT IN ('INSERT', 'UPDATE')
     OR prm.current_capability() IS DISTINCT FROM 'pat'
     OR current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Contact writes require trusted Pat and READ COMMITTED';
  END IF;
  -- UPDATE already holds the same contact row lock taken by Engine publishing.
  -- Scan every derived table under the definer, independent of caller RLS.
  IF TG_OP = 'UPDATE' THEN
    IF OLD.classification = 'professional' AND NEW.classification IN ('family', 'friend') THEN
      IF EXISTS (SELECT 1 FROM prm.contact_engine_state WHERE contact_id = OLD.id)
         OR EXISTS (SELECT 1 FROM prm.relationships
                    WHERE source_contact_id = OLD.id OR target_contact_id = OLD.id)
         OR EXISTS (SELECT 1 FROM prm.computed_warm_paths
                    WHERE target_contact_id = OLD.id OR primary_connector_id = OLD.id
                       OR OLD.id = ANY(ordered_contact_ids))
         OR EXISTS (SELECT 1 FROM prm.computed_pitch_resonance WHERE target_contact_id = OLD.id)
         OR EXISTS (SELECT 1 FROM prm.dedupe_candidates
                    WHERE left_contact_id = OLD.id OR right_contact_id = OLD.id) THEN
        RAISE EXCEPTION 'Contact classification blocked by Engine references';
      END IF;
    END IF;
  END IF;
  -- Column grants reject caller assignment; this is CRM time, never Engine time.
  NEW.last_seen := clock_timestamp();
  RETURN NEW;
END;
$fn$;

CREATE TRIGGER contacts_arrays BEFORE INSERT OR UPDATE ON prm.contacts
FOR EACH ROW EXECUTE FUNCTION prm.guard_crm_arrays();
CREATE TRIGGER deals_arrays_and_clock BEFORE INSERT OR UPDATE ON prm.deals
FOR EACH ROW EXECUTE FUNCTION prm.guard_crm_arrays();
CREATE TRIGGER contacts_classification_and_clock BEFORE INSERT OR UPDATE ON prm.contacts
FOR EACH ROW EXECUTE FUNCTION prm.guard_contact_classification();
CREATE TRIGGER contact_engine_state_professional_guard BEFORE INSERT OR UPDATE ON prm.contact_engine_state
FOR EACH ROW EXECUTE FUNCTION prm.guard_engine_contacts();
CREATE TRIGGER relationships_professional_guard BEFORE INSERT OR UPDATE ON prm.relationships
FOR EACH ROW EXECUTE FUNCTION prm.guard_engine_contacts();
CREATE TRIGGER computed_warm_paths_professional_guard BEFORE INSERT OR UPDATE ON prm.computed_warm_paths
FOR EACH ROW EXECUTE FUNCTION prm.guard_engine_contacts();
CREATE TRIGGER computed_pitch_resonance_professional_guard BEFORE INSERT OR UPDATE ON prm.computed_pitch_resonance
FOR EACH ROW EXECUTE FUNCTION prm.guard_engine_contacts();
CREATE TRIGGER dedupe_candidates_professional_guard BEFORE INSERT OR UPDATE ON prm.dedupe_candidates
FOR EACH ROW EXECUTE FUNCTION prm.guard_engine_contacts();

REVOKE ALL ON FUNCTION prm.guard_crm_arrays() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION prm.guard_engine_contacts() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION prm.guard_contact_classification() FROM PUBLIC, anon, authenticated, service_role;

CREATE VIEW prm.contacts_summary WITH (security_invoker = true) AS
SELECT co.*, NULL::jsonb AS avatar,
       jsonb_path_query_array(co.email_jsonb, '$[*]."email"')::text AS email_fts,
       jsonb_path_query_array(co.phone_jsonb, '$[*]."number"')::text AS phone_fts,
       c.name AS company_name,
       (SELECT count(*) FROM prm.tasks AS t
        WHERE t.contact_id = co.id AND t.done_date IS NULL) AS nb_tasks,
       e.node_id, e.depth, e.momentum, e.leverage, e.opened_target_count,
       e.source_at, e.computed_at
FROM prm.contacts AS co
LEFT JOIN prm.companies AS c ON c.id = co.company_id
LEFT JOIN prm.contact_engine_state AS e ON e.contact_id = co.id;

CREATE VIEW prm.companies_summary WITH (security_invoker = true) AS
SELECT c.*, NULL::jsonb AS logo,
       (SELECT count(*) FROM prm.deals AS d WHERE d.company_id = c.id) AS nb_deals,
       (SELECT count(*) FROM prm.contacts AS co WHERE co.company_id = c.id) AS nb_contacts,
       e.node_id, e.source_at, e.computed_at
FROM prm.companies AS c
LEFT JOIN prm.company_engine_state AS e ON e.company_id = c.id;

CREATE VIEW prm.computed_warm_paths_summary WITH (security_invoker = true) AS
SELECT p.*, jsonb_build_array(p.ordered_contact_ids, p.ordered_edge_types)::text AS path_signature
FROM prm.computed_warm_paths AS p;

CREATE VIEW prm.activity_log WITH (security_invoker = true) as
select
    ('company.' || c.id || '.created') as id,
    'company.created' as type,
    c.created_at as date,
    c.id as company_id,
    c.sales_id,
    (to_jsonb(c.*) - 'fts')::json as company,
    null::json as contact,
    null::json as deal,
    null::json as contact_note,
    null::json as deal_note
from prm.companies c
union all
select
    ('contact.' || co.id || '.created') as id,
    'contact.created' as type,
    co.first_seen as date,
    co.company_id,
    co.sales_id,
    null::json as company,
    (to_jsonb(co.*) - 'fts')::json as contact,
    null::json as deal,
    null::json as contact_note,
    null::json as deal_note
from prm.contacts co
union all
select
    ('contactNote.' || cn.id || '.created') as id,
    'contactNote.created' as type,
    cn.date,
    co.company_id,
    cn.sales_id,
    null::json as company,
    null::json as contact,
    null::json as deal,
    (to_jsonb(cn.*) - 'fts')::json as contact_note,
    null::json as deal_note
from prm.contact_notes cn
    left join prm.contacts co on co.id = cn.contact_id
union all
select
    ('deal.' || d.id || '.created') as id,
    'deal.created' as type,
    d.created_at as date,
    d.company_id,
    d.sales_id,
    null::json as company,
    null::json as contact,
    (to_jsonb(d.*) - 'fts')::json as deal,
    null::json as contact_note,
    null::json as deal_note
from prm.deals d
union all
select
    ('dealNote.' || dn.id || '.created') as id,
    'dealNote.created' as type,
    dn.date,
    d.company_id,
    dn.sales_id,
    null::json as company,
    null::json as contact,
    null::json as deal,
    null::json as contact_note,
    (to_jsonb(dn.*) - 'fts')::json as deal_note
from prm.deal_notes dn
    left join prm.deals d on d.id = dn.deal_id;

REVOKE ALL ON prm.contacts_summary, prm.companies_summary, prm.activity_log,
  prm.computed_warm_paths_summary FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON prm.contacts_summary, prm.companies_summary, prm.activity_log,
  prm.computed_warm_paths_summary TO authenticated;

COMMIT;
