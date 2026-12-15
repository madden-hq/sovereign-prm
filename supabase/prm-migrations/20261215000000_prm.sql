-- SYSA-601 increment 1: structure and bounded authorization only. NOT activation-ready.

BEGIN;

CREATE SCHEMA prm;

REVOKE ALL ON SCHEMA prm FROM PUBLIC, anon, authenticated;

-- Narrow definers require a controlled BYPASSRLS owner to avoid FORCE RLS recursion.
DO $bootstrap$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = current_user
                 AND (rolsuper OR rolbypassrls)) THEN
    RAISE EXCEPTION 'PRM requires a controlled BYPASSRLS migration owner';
  END IF;
END;
$bootstrap$;

CREATE TABLE prm.trusted_identities (
  "user_id" uuid NOT NULL,
  "capability" text NOT NULL,
  PRIMARY KEY ("user_id"),
  FOREIGN KEY ("user_id") REFERENCES auth.users(id),
  CHECK (capability IN ('pat','engine'))
);

CREATE TABLE prm.sales (
  "id" bigint generated always as identity NOT NULL,
  "user_id" uuid NOT NULL,
  "first_name" text NOT NULL,
  "last_name" text NOT NULL,
  "email" text NOT NULL,
  "administrator" boolean DEFAULT false NOT NULL,
  "disabled" boolean DEFAULT false NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("user_id") REFERENCES auth.users(id),
  UNIQUE (user_id)
);

CREATE UNIQUE INDEX trusted_identities_one_pat ON prm.trusted_identities (capability) WHERE capability = 'pat';

CREATE FUNCTION prm.current_capability() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, prm
AS $fn$
  SELECT i.capability FROM prm.trusted_identities AS i
  WHERE i.user_id = auth.uid() AND
    (i.capability = 'engine' OR (i.capability = 'pat' AND EXISTS
      (SELECT 1 FROM prm.sales AS s WHERE s.user_id = i.user_id AND s.disabled = false)))
$fn$;
CREATE FUNCTION prm.current_sale_id() RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, prm
AS $fn$
  SELECT s.id FROM prm.sales AS s
  JOIN prm.trusted_identities AS i ON i.user_id = s.user_id
  WHERE i.user_id = auth.uid() AND i.capability = 'pat' AND s.disabled = false
$fn$;
CREATE FUNCTION prm.valid_array(items anyarray, distinct_items boolean) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog
AS $fn$
  SELECT cardinality(items) = 0 OR
    (array_ndims(items) = 1 AND array_lower(items, 1) = 1
     AND NOT EXISTS (SELECT 1 FROM unnest(items) AS x(v) WHERE v IS NULL)
     AND (NOT distinct_items OR cardinality(items) = (SELECT count(DISTINCT v) FROM unnest(items) AS x(v))))
$fn$;
CREATE FUNCTION prm.short_strings(items text[]) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog
AS $fn$ SELECT NOT EXISTS (SELECT 1 FROM unnest(items) AS x(v) WHERE length(v) > 280) $fn$;
CREATE FUNCTION prm.valid_urls(items jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog
AS $fn$
 SELECT CASE WHEN jsonb_typeof(items) = 'array' THEN NOT EXISTS
  (SELECT 1 FROM jsonb_array_elements(items) AS x(v)
   WHERE jsonb_typeof(v) <> 'string' OR (v #>> '{}') !~ '^https?://[^[:space:]]+$')
 ELSE false END
$fn$;

CREATE TABLE prm.tags (
  "id" bigint generated always as identity NOT NULL,
  "name" text NOT NULL,
  "color" text NOT NULL,
  PRIMARY KEY ("id"),
  UNIQUE (name)
);

CREATE TABLE prm.companies (
  "id" bigint generated always as identity NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "name" text NOT NULL,
  "sector" text,
  "size" smallint,
  "linkedin_url" text,
  "website" text,
  "phone_number" text,
  "address" text,
  "zipcode" text,
  "city" text,
  "state_abbr" text,
  "sales_id" bigint DEFAULT prm.current_sale_id() NOT NULL,
  "context_links" jsonb DEFAULT '[]'::jsonb NOT NULL,
  "country" text,
  "description" text,
  "revenue" text,
  "tax_identifier" text,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("sales_id") REFERENCES prm.sales(id),
  CHECK (prm.valid_urls(context_links))
);

CREATE TABLE prm.contacts (
  "id" bigint generated always as identity NOT NULL,
  "first_name" text,
  "last_name" text,
  "gender" text,
  "title" text,
  "background" text,
  "first_seen" timestamp with time zone DEFAULT now() NOT NULL,
  "last_seen" timestamp with time zone DEFAULT now() NOT NULL,
  "has_newsletter" boolean DEFAULT false NOT NULL,
  "status" text DEFAULT 'cold' NOT NULL,
  "tags" bigint[] DEFAULT '{}'::bigint[] NOT NULL,
  "company_id" bigint,
  "sales_id" bigint DEFAULT prm.current_sale_id() NOT NULL,
  "linkedin_url" text,
  "email_jsonb" jsonb DEFAULT '[]'::jsonb NOT NULL,
  "phone_jsonb" jsonb DEFAULT '[]'::jsonb NOT NULL,
  "tier" text DEFAULT 'C' NOT NULL,
  "cadence_days" integer DEFAULT 90 NOT NULL,
  "classification" text DEFAULT 'professional' NOT NULL,
  PRIMARY KEY ("id"),
  CHECK (prm.valid_array("tags", true)),
  FOREIGN KEY ("company_id") REFERENCES prm.companies(id),
  FOREIGN KEY ("sales_id") REFERENCES prm.sales(id),
  CHECK (tier IN ('A','B','C')),
  CHECK (cadence_days BETWEEN 1 AND 3650),
  CHECK (classification IN ('professional','family','friend')),
  CHECK (jsonb_typeof(email_jsonb) = 'array'),
  CHECK (jsonb_typeof(phone_jsonb) = 'array')
);

CREATE TABLE prm.contact_notes (
  "id" bigint generated always as identity NOT NULL,
  "contact_id" bigint NOT NULL,
  "text" text NOT NULL,
  "date" timestamp with time zone DEFAULT now() NOT NULL,
  "sales_id" bigint DEFAULT prm.current_sale_id() NOT NULL,
  "status" text,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("contact_id") REFERENCES prm.contacts(id),
  FOREIGN KEY ("sales_id") REFERENCES prm.sales(id)
);

CREATE TABLE prm.deals (
  "id" bigint generated always as identity NOT NULL,
  "name" text NOT NULL,
  "company_id" bigint,
  "contact_ids" bigint[] DEFAULT '{}'::bigint[] NOT NULL,
  "categories" text[] DEFAULT '{}'::text[] NOT NULL,
  "stage" text DEFAULT 'Target' NOT NULL,
  "description" text,
  "amount" bigint DEFAULT 0 NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "updated_at" timestamp with time zone DEFAULT now() NOT NULL,
  "archived_at" timestamp with time zone,
  "expected_closing_date" date,
  "sales_id" bigint DEFAULT prm.current_sale_id() NOT NULL,
  "index" smallint DEFAULT 0 NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("company_id") REFERENCES prm.companies(id),
  CHECK (prm.valid_array("contact_ids", true)),
  CHECK (prm.valid_array("categories", true)),
  FOREIGN KEY ("sales_id") REFERENCES prm.sales(id),
  CHECK (stage IN ('Target','Warm_Intro_Requested','First_Meeting','Partner_Pitch_Data_Room','Soft_Circle','Term_Sheet_Docs','Wired')),
  CHECK (expected_closing_date BETWEEN DATE '1900-01-01' AND DATE '2900-12-31'),
  CHECK (amount >= 0)
);

CREATE TABLE prm.deal_notes (
  "id" bigint generated always as identity NOT NULL,
  "deal_id" bigint NOT NULL,
  "type" text,
  "text" text NOT NULL,
  "date" timestamp with time zone DEFAULT now() NOT NULL,
  "sales_id" bigint DEFAULT prm.current_sale_id() NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("deal_id") REFERENCES prm.deals(id),
  FOREIGN KEY ("sales_id") REFERENCES prm.sales(id)
);

CREATE TABLE prm.tasks (
  "id" bigint generated always as identity NOT NULL,
  "contact_id" bigint NOT NULL,
  "type" text,
  "text" text NOT NULL,
  "due_date" timestamp with time zone,
  "done_date" timestamp with time zone,
  "sales_id" bigint DEFAULT prm.current_sale_id() NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("contact_id") REFERENCES prm.contacts(id),
  FOREIGN KEY ("sales_id") REFERENCES prm.sales(id)
);

CREATE TABLE prm.configuration (
  "id" integer DEFAULT 1 NOT NULL,
  "config" jsonb DEFAULT '{}'::jsonb NOT NULL,
  PRIMARY KEY ("id"),
  CHECK (id = 1),
  CHECK (config = '{}'::jsonb) -- Fail closed until presentation-key validator lands.
);

CREATE TABLE prm.contact_engine_state (
  "contact_id" bigint NOT NULL,
  "node_id" text NOT NULL,
  "depth" numeric DEFAULT 0 NOT NULL,
  "momentum" numeric,
  "leverage" numeric DEFAULT 0 NOT NULL,
  "opened_target_count" integer DEFAULT 0 NOT NULL,
  "source_at" timestamp with time zone,
  "computed_at" timestamp with time zone NOT NULL,
  PRIMARY KEY ("contact_id"),
  FOREIGN KEY ("contact_id") REFERENCES prm.contacts(id),
  UNIQUE (node_id),
  CHECK (depth BETWEEN 0 AND 100),
  CHECK (momentum BETWEEN 0 AND 100),
  CHECK (leverage >= 0),
  CHECK (opened_target_count >= 0)
);

CREATE TABLE prm.company_engine_state (
  "company_id" bigint NOT NULL,
  "node_id" text NOT NULL,
  "source_at" timestamp with time zone,
  "computed_at" timestamp with time zone NOT NULL,
  PRIMARY KEY ("company_id"),
  FOREIGN KEY ("company_id") REFERENCES prm.companies(id),
  UNIQUE (node_id)
);

CREATE TABLE prm.relationships (
  "id" uuid DEFAULT pg_catalog.gen_random_uuid() NOT NULL,
  "source_contact_id" bigint NOT NULL,
  "target_contact_id" bigint NOT NULL,
  "edge_type" text NOT NULL,
  "weight" numeric NOT NULL,
  "verified" boolean DEFAULT false NOT NULL,
  "evidence_blob_id" text,
  "source" text NOT NULL,
  "evidence_at" timestamp with time zone,
  "computed_at" timestamp with time zone NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("source_contact_id") REFERENCES prm.contacts(id),
  FOREIGN KEY ("target_contact_id") REFERENCES prm.contacts(id),
  CHECK (evidence_blob_id ~ '^blob:[A-Za-z0-9_-]{1,128}$'),
  CHECK (source_contact_id <> target_contact_id),
  UNIQUE (source_contact_id, target_contact_id, edge_type),
  CHECK (weight BETWEEN 0 AND 1),
  CHECK (edge_type IN ('co_founder','board','intro_confirmed','co_invested','colleague','meeting_coattend','alumni','military','email_cc')),
  CHECK (source IN ('calendar','email_metadata','apple_contacts','linkedin_export','approved_manual','public_source'))
);

CREATE TABLE prm.computed_warm_paths (
  "id" uuid DEFAULT pg_catalog.gen_random_uuid() NOT NULL,
  "target_contact_id" bigint NOT NULL,
  "path_rank" smallint NOT NULL,
  "ordered_contact_ids" bigint[] NOT NULL,
  "ordered_edge_types" text[] NOT NULL,
  "hop_count" smallint NOT NULL,
  "path_score" numeric NOT NULL,
  "primary_connector_id" bigint NOT NULL,
  "computed_at" timestamp with time zone NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("target_contact_id") REFERENCES prm.contacts(id),
  CHECK (prm.valid_array("ordered_contact_ids", true)),
  CHECK (prm.valid_array("ordered_edge_types", false)),
  FOREIGN KEY ("primary_connector_id") REFERENCES prm.contacts(id),
  UNIQUE (target_contact_id, path_rank),
  CHECK (path_rank BETWEEN 1 AND 5),
  CHECK (hop_count BETWEEN 1 AND 3),
  CHECK (path_score BETWEEN 0 AND 1),
  CHECK (cardinality(ordered_contact_ids) = hop_count + 1),
  CHECK (cardinality(ordered_edge_types) = hop_count),
  CHECK (target_contact_id = ordered_contact_ids[cardinality(ordered_contact_ids)]),
  CHECK (primary_connector_id = ordered_contact_ids[2]),
  CHECK (ordered_edge_types <@ ARRAY['co_founder','board','intro_confirmed','co_invested','colleague','meeting_coattend','alumni','military','email_cc']::text[])
);

CREATE TABLE prm.pitch_atoms (
  "id" uuid NOT NULL,
  "slug" text NOT NULL,
  "category" text NOT NULL,
  "title" text NOT NULL,
  "claim_summary" text NOT NULL,
  "proof_points" text[] DEFAULT '{}'::text[] NOT NULL,
  "computed_at" timestamp with time zone NOT NULL,
  PRIMARY KEY ("id"),
  CHECK (prm.valid_array("proof_points", false)),
  UNIQUE (slug),
  UNIQUE (id, category),
  CHECK (category IN ('Unit_Economics','Regulatory_Moat','Physical_AI_Tech','Commercial_Traction','Deal_Structure')),
  CHECK (length(claim_summary) <= 280),
  CHECK (prm.short_strings(proof_points))
);

CREATE TABLE prm.computed_pitch_resonance (
  "id" uuid DEFAULT pg_catalog.gen_random_uuid() NOT NULL,
  "target_contact_id" bigint NOT NULL,
  "pitch_atom_id" uuid NOT NULL,
  "resonance_rank" smallint NOT NULL,
  "category" text NOT NULL,
  "hybrid_rrf_score" numeric NOT NULL,
  "source_badge" text NOT NULL,
  "source_uri" text,
  "public_excerpt" text,
  "evidence_blob_id" text,
  "computed_at" timestamp with time zone NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("target_contact_id") REFERENCES prm.contacts(id),
  FOREIGN KEY ("pitch_atom_id") REFERENCES prm.pitch_atoms(id),
  CHECK (evidence_blob_id ~ '^blob:[A-Za-z0-9_-]{1,128}$'),
  UNIQUE (target_contact_id, resonance_rank),
  UNIQUE (target_contact_id, category),
  UNIQUE (target_contact_id, pitch_atom_id),
  CHECK (resonance_rank BETWEEN 1 AND 3),
  CHECK (hybrid_rrf_score BETWEEN 0 AND 1),
  FOREIGN KEY (pitch_atom_id, category) REFERENCES prm.pitch_atoms(id, category),
  CHECK (source_badge IN ('public_source','private_pointer','approved_deck')),
  CHECK (length(public_excerpt) <= 280),
  CHECK ((source_badge = 'private_pointer' AND public_excerpt IS NULL AND source_uri IS NULL AND evidence_blob_id IS NOT NULL) OR (source_badge = 'public_source' AND source_uri IS NOT NULL AND source_uri ~ '^https://[^[:space:]]+$' AND public_excerpt IS NOT NULL AND evidence_blob_id IS NULL) OR (source_badge = 'approved_deck' AND evidence_blob_id IS NULL AND public_excerpt IS NULL))
);

CREATE TABLE prm.dedupe_candidates (
  "id" uuid NOT NULL,
  "left_contact_id" bigint NOT NULL,
  "right_contact_id" bigint NOT NULL,
  "candidate_version" integer NOT NULL,
  "method" text NOT NULL,
  "score" numeric NOT NULL,
  "computed_at" timestamp with time zone NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("left_contact_id") REFERENCES prm.contacts(id),
  FOREIGN KEY ("right_contact_id") REFERENCES prm.contacts(id),
  UNIQUE (id, candidate_version),
  UNIQUE (left_contact_id, right_contact_id, candidate_version),
  CHECK (left_contact_id < right_contact_id),
  CHECK (candidate_version >= 1),
  CHECK (score BETWEEN 0 AND 1),
  CHECK (method IN ('exact_email','exact_phone','exact_linkedin','exact_apple_uid','name_company_review'))
);

CREATE TABLE prm.dedupe_decisions (
  "id" uuid DEFAULT pg_catalog.gen_random_uuid() NOT NULL,
  "candidate_id" uuid NOT NULL,
  "candidate_version" integer NOT NULL,
  "decision" text NOT NULL,
  "note" text,
  "idempotency_key" uuid NOT NULL,
  "actor_id" uuid DEFAULT auth.uid() NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("actor_id") REFERENCES prm.trusted_identities(user_id),
  UNIQUE (idempotency_key),
  UNIQUE (candidate_id, candidate_version),
  FOREIGN KEY (candidate_id, candidate_version) REFERENCES prm.dedupe_candidates(id, candidate_version),
  CHECK (decision IN ('accept','reject'))
);

CREATE TABLE prm.dismissed_paths (
  "id" uuid DEFAULT pg_catalog.gen_random_uuid() NOT NULL,
  "target_contact_id" bigint NOT NULL,
  "path_signature" text NOT NULL,
  "reason" text,
  "actor_id" uuid DEFAULT auth.uid() NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  PRIMARY KEY ("id"),
  FOREIGN KEY ("target_contact_id") REFERENCES prm.contacts(id),
  FOREIGN KEY ("actor_id") REFERENCES prm.trusted_identities(user_id),
  UNIQUE (target_contact_id, path_signature)
);

-- All existing application roles start without inherited prm object grants.

REVOKE ALL ON TABLE prm.companies FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.contacts FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.contact_notes FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.deals FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.deal_notes FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.tags FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.tasks FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.configuration FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.sales FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.trusted_identities FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.contact_engine_state FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.company_engine_state FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.relationships FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.computed_warm_paths FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.pitch_atoms FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.computed_pitch_resonance FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.dedupe_candidates FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.dedupe_decisions FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON TABLE prm.dismissed_paths FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON SCHEMA prm FROM service_role;
GRANT USAGE ON SCHEMA prm TO authenticated;

REVOKE ALL ON FUNCTION prm.current_capability() FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION prm.current_capability() TO authenticated;

REVOKE ALL ON FUNCTION prm.current_sale_id() FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION prm.current_sale_id() TO authenticated;

REVOKE ALL ON FUNCTION prm.valid_array(anyarray, boolean) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION prm.valid_array(anyarray, boolean) TO authenticated;

REVOKE ALL ON FUNCTION prm.short_strings(text[]) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION prm.short_strings(text[]) TO authenticated;

REVOKE ALL ON FUNCTION prm.valid_urls(jsonb) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION prm.valid_urls(jsonb) TO authenticated;

ALTER TABLE prm.companies ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.companies FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.companies TO authenticated;

CREATE POLICY companies_read ON prm.companies FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine'));

GRANT INSERT ("name", "sector", "size", "linkedin_url", "website", "phone_number", "address", "zipcode", "city", "state_abbr", "context_links", "country", "description", "revenue", "tax_identifier") ON prm.companies TO authenticated;

CREATE POLICY companies_insert ON prm.companies FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

GRANT UPDATE ("name", "sector", "size", "linkedin_url", "website", "phone_number", "address", "zipcode", "city", "state_abbr", "context_links", "country", "description", "revenue", "tax_identifier") ON prm.companies TO authenticated;

CREATE POLICY companies_update ON prm.companies FOR UPDATE TO authenticated USING (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id()) WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

REVOKE ALL ON SEQUENCE prm.companies_id_seq FROM PUBLIC, anon, authenticated, service_role;

GRANT USAGE ON SEQUENCE prm.companies_id_seq TO authenticated;

ALTER TABLE prm.contacts ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.contacts FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.contacts TO authenticated;

CREATE POLICY contacts_read ON prm.contacts FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (classification = 'professional')));

GRANT INSERT ("first_name", "last_name", "gender", "title", "background", "has_newsletter", "status", "tags", "company_id", "linkedin_url", "email_jsonb", "phone_jsonb", "tier", "cadence_days", "classification") ON prm.contacts TO authenticated;

CREATE POLICY contacts_insert ON prm.contacts FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

GRANT UPDATE ("first_name", "last_name", "gender", "title", "background", "has_newsletter", "status", "tags", "company_id", "linkedin_url", "email_jsonb", "phone_jsonb", "tier", "cadence_days", "classification") ON prm.contacts TO authenticated;

CREATE POLICY contacts_update ON prm.contacts FOR UPDATE TO authenticated USING (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id()) WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

REVOKE ALL ON SEQUENCE prm.contacts_id_seq FROM PUBLIC, anon, authenticated, service_role;

GRANT USAGE ON SEQUENCE prm.contacts_id_seq TO authenticated;

ALTER TABLE prm.contact_notes ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.contact_notes FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.contact_notes TO authenticated;

CREATE POLICY contact_notes_read ON prm.contact_notes FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = contact_id AND c.classification = 'professional'))));

GRANT INSERT ("contact_id", "text", "date", "status") ON prm.contact_notes TO authenticated;

CREATE POLICY contact_notes_insert ON prm.contact_notes FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

GRANT UPDATE ("contact_id", "text", "date", "status") ON prm.contact_notes TO authenticated;

CREATE POLICY contact_notes_update ON prm.contact_notes FOR UPDATE TO authenticated USING (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id()) WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

REVOKE ALL ON SEQUENCE prm.contact_notes_id_seq FROM PUBLIC, anon, authenticated, service_role;

GRANT USAGE ON SEQUENCE prm.contact_notes_id_seq TO authenticated;

ALTER TABLE prm.deals ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.deals FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.deals TO authenticated;

CREATE POLICY deals_read ON prm.deals FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine'));

GRANT INSERT ("name", "company_id", "contact_ids", "categories", "stage", "description", "amount", "archived_at", "expected_closing_date", "index") ON prm.deals TO authenticated;

CREATE POLICY deals_insert ON prm.deals FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

GRANT UPDATE ("name", "company_id", "contact_ids", "categories", "stage", "description", "amount", "archived_at", "expected_closing_date", "index") ON prm.deals TO authenticated;

CREATE POLICY deals_update ON prm.deals FOR UPDATE TO authenticated USING (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id()) WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

REVOKE ALL ON SEQUENCE prm.deals_id_seq FROM PUBLIC, anon, authenticated, service_role;

GRANT USAGE ON SEQUENCE prm.deals_id_seq TO authenticated;

ALTER TABLE prm.deal_notes ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.deal_notes FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.deal_notes TO authenticated;

CREATE POLICY deal_notes_read ON prm.deal_notes FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine'));

GRANT INSERT ("deal_id", "type", "text", "date") ON prm.deal_notes TO authenticated;

CREATE POLICY deal_notes_insert ON prm.deal_notes FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

GRANT UPDATE ("deal_id", "type", "text", "date") ON prm.deal_notes TO authenticated;

CREATE POLICY deal_notes_update ON prm.deal_notes FOR UPDATE TO authenticated USING (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id()) WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

REVOKE ALL ON SEQUENCE prm.deal_notes_id_seq FROM PUBLIC, anon, authenticated, service_role;

GRANT USAGE ON SEQUENCE prm.deal_notes_id_seq TO authenticated;

ALTER TABLE prm.tags ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.tags FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.tags TO authenticated;

CREATE POLICY tags_read ON prm.tags FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine'));

GRANT INSERT ("name", "color") ON prm.tags TO authenticated;

CREATE POLICY tags_insert ON prm.tags FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'pat');

GRANT UPDATE ("name", "color") ON prm.tags TO authenticated;

CREATE POLICY tags_update ON prm.tags FOR UPDATE TO authenticated USING (prm.current_capability() = 'pat') WITH CHECK (prm.current_capability() = 'pat');

REVOKE ALL ON SEQUENCE prm.tags_id_seq FROM PUBLIC, anon, authenticated, service_role;

GRANT USAGE ON SEQUENCE prm.tags_id_seq TO authenticated;

ALTER TABLE prm.tasks ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.tasks FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.tasks TO authenticated;

CREATE POLICY tasks_read ON prm.tasks FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = contact_id AND c.classification = 'professional'))));

GRANT INSERT ("contact_id", "type", "text", "due_date", "done_date") ON prm.tasks TO authenticated;

CREATE POLICY tasks_insert ON prm.tasks FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

GRANT UPDATE ("contact_id", "type", "text", "due_date", "done_date") ON prm.tasks TO authenticated;

CREATE POLICY tasks_update ON prm.tasks FOR UPDATE TO authenticated USING (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id()) WITH CHECK (prm.current_capability() = 'pat' AND sales_id = prm.current_sale_id());

REVOKE ALL ON SEQUENCE prm.tasks_id_seq FROM PUBLIC, anon, authenticated, service_role;

GRANT USAGE ON SEQUENCE prm.tasks_id_seq TO authenticated;

ALTER TABLE prm.configuration ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.configuration FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.configuration TO authenticated;

CREATE POLICY configuration_read ON prm.configuration FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine'));

GRANT INSERT ("config") ON prm.configuration TO authenticated;

CREATE POLICY configuration_insert ON prm.configuration FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'pat');

GRANT UPDATE ("config") ON prm.configuration TO authenticated;

CREATE POLICY configuration_update ON prm.configuration FOR UPDATE TO authenticated USING (prm.current_capability() = 'pat') WITH CHECK (prm.current_capability() = 'pat');

ALTER TABLE prm.sales ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.sales FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.sales TO authenticated;

CREATE POLICY sales_read ON prm.sales FOR SELECT TO authenticated USING (prm.current_capability() = 'pat');

ALTER TABLE prm.trusted_identities ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.trusted_identities FORCE ROW LEVEL SECURITY;

ALTER TABLE prm.contact_engine_state ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.contact_engine_state FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.contact_engine_state TO authenticated;

CREATE POLICY contact_engine_state_read ON prm.contact_engine_state FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = contact_id AND c.classification = 'professional'))));

GRANT INSERT ("contact_id", "node_id", "depth", "momentum", "leverage", "opened_target_count", "source_at", "computed_at") ON prm.contact_engine_state TO authenticated;

CREATE POLICY contact_engine_state_insert ON prm.contact_engine_state FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = contact_id AND c.classification = 'professional')));

GRANT UPDATE ("depth", "momentum", "leverage", "opened_target_count", "source_at", "computed_at") ON prm.contact_engine_state TO authenticated;

CREATE POLICY contact_engine_state_update ON prm.contact_engine_state FOR UPDATE TO authenticated USING (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = contact_id AND c.classification = 'professional'))) WITH CHECK (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = contact_id AND c.classification = 'professional')));

ALTER TABLE prm.company_engine_state ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.company_engine_state FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.company_engine_state TO authenticated;

CREATE POLICY company_engine_state_read ON prm.company_engine_state FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine'));

GRANT INSERT ("company_id", "node_id", "source_at", "computed_at") ON prm.company_engine_state TO authenticated;

CREATE POLICY company_engine_state_insert ON prm.company_engine_state FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'engine');

GRANT UPDATE ("source_at", "computed_at") ON prm.company_engine_state TO authenticated;

CREATE POLICY company_engine_state_update ON prm.company_engine_state FOR UPDATE TO authenticated USING (prm.current_capability() = 'engine') WITH CHECK (prm.current_capability() = 'engine');

ALTER TABLE prm.relationships ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.relationships FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.relationships TO authenticated;

CREATE POLICY relationships_read ON prm.relationships FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = source_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional'))));

GRANT INSERT ("source_contact_id", "target_contact_id", "edge_type", "weight", "verified", "evidence_blob_id", "source", "evidence_at", "computed_at") ON prm.relationships TO authenticated;

CREATE POLICY relationships_insert ON prm.relationships FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = source_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional')));

GRANT UPDATE ("weight", "verified", "evidence_blob_id", "source", "evidence_at", "computed_at") ON prm.relationships TO authenticated;

CREATE POLICY relationships_update ON prm.relationships FOR UPDATE TO authenticated USING (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = source_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional'))) WITH CHECK (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = source_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional')));

ALTER TABLE prm.computed_warm_paths ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.computed_warm_paths FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.computed_warm_paths TO authenticated;

CREATE POLICY computed_warm_paths_read ON prm.computed_warm_paths FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = primary_connector_id AND c.classification = 'professional') AND NOT EXISTS (SELECT 1 FROM unnest(ordered_contact_ids) AS p(id) WHERE NOT EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = p.id AND c.classification = 'professional')))));

GRANT INSERT ("target_contact_id", "path_rank", "ordered_contact_ids", "ordered_edge_types", "hop_count", "path_score", "primary_connector_id", "computed_at") ON prm.computed_warm_paths TO authenticated;

CREATE POLICY computed_warm_paths_insert ON prm.computed_warm_paths FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = primary_connector_id AND c.classification = 'professional') AND NOT EXISTS (SELECT 1 FROM unnest(ordered_contact_ids) AS p(id) WHERE NOT EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = p.id AND c.classification = 'professional'))));

GRANT UPDATE ("path_rank", "ordered_contact_ids", "ordered_edge_types", "hop_count", "path_score", "primary_connector_id", "computed_at") ON prm.computed_warm_paths TO authenticated;

CREATE POLICY computed_warm_paths_update ON prm.computed_warm_paths FOR UPDATE TO authenticated USING (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = primary_connector_id AND c.classification = 'professional') AND NOT EXISTS (SELECT 1 FROM unnest(ordered_contact_ids) AS p(id) WHERE NOT EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = p.id AND c.classification = 'professional')))) WITH CHECK (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = primary_connector_id AND c.classification = 'professional') AND NOT EXISTS (SELECT 1 FROM unnest(ordered_contact_ids) AS p(id) WHERE NOT EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = p.id AND c.classification = 'professional'))));

ALTER TABLE prm.pitch_atoms ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.pitch_atoms FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.pitch_atoms TO authenticated;

CREATE POLICY pitch_atoms_read ON prm.pitch_atoms FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine'));

GRANT INSERT ("id", "slug", "category", "title", "claim_summary", "proof_points", "computed_at") ON prm.pitch_atoms TO authenticated;

CREATE POLICY pitch_atoms_insert ON prm.pitch_atoms FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'engine');

GRANT UPDATE ("title", "claim_summary", "proof_points", "computed_at") ON prm.pitch_atoms TO authenticated;

CREATE POLICY pitch_atoms_update ON prm.pitch_atoms FOR UPDATE TO authenticated USING (prm.current_capability() = 'engine') WITH CHECK (prm.current_capability() = 'engine');

ALTER TABLE prm.computed_pitch_resonance ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.computed_pitch_resonance FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.computed_pitch_resonance TO authenticated;

CREATE POLICY computed_pitch_resonance_read ON prm.computed_pitch_resonance FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional'))));

GRANT INSERT ("target_contact_id", "pitch_atom_id", "resonance_rank", "category", "hybrid_rrf_score", "source_badge", "source_uri", "public_excerpt", "evidence_blob_id", "computed_at") ON prm.computed_pitch_resonance TO authenticated;

CREATE POLICY computed_pitch_resonance_insert ON prm.computed_pitch_resonance FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional')));

GRANT UPDATE ("resonance_rank", "category", "hybrid_rrf_score", "source_badge", "source_uri", "public_excerpt", "evidence_blob_id", "computed_at") ON prm.computed_pitch_resonance TO authenticated;

CREATE POLICY computed_pitch_resonance_update ON prm.computed_pitch_resonance FOR UPDATE TO authenticated USING (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional'))) WITH CHECK (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional')));

ALTER TABLE prm.dedupe_candidates ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.dedupe_candidates FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.dedupe_candidates TO authenticated;

CREATE POLICY dedupe_candidates_read ON prm.dedupe_candidates FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = left_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = right_contact_id AND c.classification = 'professional'))));

GRANT INSERT ("id", "left_contact_id", "right_contact_id", "candidate_version", "method", "score", "computed_at") ON prm.dedupe_candidates TO authenticated;

CREATE POLICY dedupe_candidates_insert ON prm.dedupe_candidates FOR INSERT TO authenticated WITH CHECK (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = left_contact_id AND c.classification = 'professional') AND EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = right_contact_id AND c.classification = 'professional')));

ALTER TABLE prm.dedupe_decisions ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.dedupe_decisions FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.dedupe_decisions TO authenticated;

CREATE POLICY dedupe_decisions_read ON prm.dedupe_decisions FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.dedupe_candidates AS d WHERE d.id = candidate_id AND d.candidate_version = dedupe_decisions.candidate_version))));

ALTER TABLE prm.dismissed_paths ENABLE ROW LEVEL SECURITY;

ALTER TABLE prm.dismissed_paths FORCE ROW LEVEL SECURITY;

GRANT SELECT ON TABLE prm.dismissed_paths TO authenticated;

CREATE POLICY dismissed_paths_read ON prm.dismissed_paths FOR SELECT TO authenticated USING (prm.current_capability() = 'pat' OR (prm.current_capability() = 'engine' AND (EXISTS (SELECT 1 FROM prm.contacts AS c WHERE c.id = target_contact_id AND c.classification = 'professional'))));

-- Guards, caller-security views, narrow RPCs and synthetic authorization tests are pending.

COMMIT;
