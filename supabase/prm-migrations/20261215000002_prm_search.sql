-- Bounded read-only search; invoker privileges preserve underlying RLS.
BEGIN;

CREATE FUNCTION prm.global_search(
  query text,
  resources text[] DEFAULT NULL,
  max_results integer DEFAULT 50
) RETURNS TABLE (
  resource text, record_id bigint, title text, subtitle text,
  contact_id bigint, deal_id bigint, date timestamptz, content text
)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog
AS $function$
  WITH input AS (
    SELECT left(btrim(coalesce($1, '')), 200) AS term
  ), bounds AS (
    SELECT '%' || replace(replace(replace(term, chr(92), chr(92) || chr(92)),
      '%', chr(92) || '%'), '_', chr(92) || '_') || '%' AS pattern
    FROM input
    WHERE term <> '' AND prm.current_capability() IN ('pat', 'engine')
  ), matches AS (
    SELECT 'companies'::text AS resource,
           c.id::bigint AS record_id,
           c.name::text AS title,
           NULL::text AS subtitle,
           NULL::bigint AS contact_id,
           NULL::bigint AS deal_id,
           c.created_at::timestamptz AS date,
           NULL::text AS content
    FROM prm.companies AS c CROSS JOIN bounds AS b
    WHERE (c.name ILIKE b.pattern)
    UNION ALL
    SELECT 'contacts'::text AS resource,
           c.id::bigint AS record_id,
           concat_ws(' ', c.first_name, c.last_name)::text AS title,
           c.title::text AS subtitle,
           c.id::bigint AS contact_id,
           NULL::bigint AS deal_id,
           c.first_seen::timestamptz AS date,
           c.background::text AS content
    FROM prm.contacts AS c CROSS JOIN bounds AS b
    WHERE (c.first_name ILIKE b.pattern OR c.last_name ILIKE b.pattern OR c.background ILIKE b.pattern)
    UNION ALL
    SELECT 'deals'::text AS resource,
           d.id::bigint AS record_id,
           d.name::text AS title,
           d.stage::text AS subtitle,
           NULL::bigint AS contact_id,
           d.id::bigint AS deal_id,
           d.created_at::timestamptz AS date,
           d.description::text AS content
    FROM prm.deals AS d CROSS JOIN bounds AS b
    WHERE (d.name ILIKE b.pattern OR d.description ILIKE b.pattern)
    UNION ALL
    SELECT 'tasks'::text AS resource,
           t.id::bigint AS record_id,
           t.text::text AS title,
           t.type::text AS subtitle,
           t.contact_id::bigint AS contact_id,
           NULL::bigint AS deal_id,
           t.created_at::timestamptz AS date,
           t.text::text AS content
    FROM prm.tasks AS t CROSS JOIN bounds AS b
    WHERE (t.text ILIKE b.pattern)
    UNION ALL
    SELECT 'contact_notes'::text AS resource,
           n.id::bigint AS record_id,
           n.text::text AS title,
           n.status::text AS subtitle,
           n.contact_id::bigint AS contact_id,
           NULL::bigint AS deal_id,
           n.date::timestamptz AS date,
           n.text::text AS content
    FROM prm.contact_notes AS n CROSS JOIN bounds AS b
    WHERE (n.text ILIKE b.pattern)
    UNION ALL
    SELECT 'deal_notes'::text AS resource,
           n.id::bigint AS record_id,
           n.text::text AS title,
           n.type::text AS subtitle,
           NULL::bigint AS contact_id,
           n.deal_id::bigint AS deal_id,
           n.date::timestamptz AS date,
           n.text::text AS content
    FROM prm.deal_notes AS n CROSS JOIN bounds AS b
    WHERE (n.text ILIKE b.pattern)
  )
  SELECT m.resource::text, m.record_id::bigint, m.title::text, m.subtitle::text,
         m.contact_id::bigint, m.deal_id::bigint, m.date::timestamptz, m.content::text
  FROM matches AS m
  WHERE m.resource = ANY (ARRAY[
    'companies', 'contacts', 'deals', 'tasks', 'contact_notes', 'deal_notes'
  ]::text[])
    AND ($2 IS NULL OR m.resource = ANY ($2))
  ORDER BY m.resource, m.record_id
  LIMIT greatest(1, least(coalesce($3, 50), 50));
$function$;

CREATE FUNCTION prm.search_deal_categories(query text, max_results integer DEFAULT 50)
RETURNS SETOF prm.deals
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog
AS $function$
  WITH input AS (
    SELECT left(btrim(coalesce($1, '')), 200) AS term
  ), bounds AS (
    SELECT '%' || replace(replace(replace(term, chr(92), chr(92) || chr(92)),
      '%', chr(92) || '%'), '_', chr(92) || '_') || '%' AS pattern
    FROM input
    WHERE term <> '' AND prm.current_capability() IN ('pat', 'engine')
  )
  SELECT d.*
  FROM prm.deals AS d CROSS JOIN bounds AS b
  WHERE EXISTS (
    SELECT 1 FROM unnest(d.categories) AS category(value)
    WHERE category.value ILIKE b.pattern
  )
  ORDER BY d.id
  LIMIT greatest(1, least(coalesce($2, 50), 50));
$function$;

REVOKE ALL ON FUNCTION prm.global_search(text, text[], integer)
  FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION prm.search_deal_categories(text, integer)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION prm.global_search(text, text[], integer) TO authenticated;
GRANT EXECUTE ON FUNCTION prm.search_deal_categories(text, integer) TO authenticated;

ALTER TABLE prm.contact_engine_state
  ADD CONSTRAINT contact_engine_state_leverage_finite CHECK (leverage < 'Infinity'::numeric);
ALTER TABLE prm.computed_pitch_resonance
  ADD CONSTRAINT computed_pitch_resonance_approved_deck_source_uri CHECK (
    source_badge <> 'approved_deck'
    OR source_uri IS NULL
    OR source_uri ~ '^blob:[A-Za-z0-9_-]{1,128}$'
  );

-- Identity defaults require no direct nextval privilege; CI covers inserts.
REVOKE ALL ON ALL SEQUENCES IN SCHEMA prm FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
