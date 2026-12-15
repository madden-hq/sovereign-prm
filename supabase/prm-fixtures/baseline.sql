-- Synthetic CI preservation fixture only; never part of live prm migrations.
CREATE SCHEMA prm_ci_proof;
-- Synthetic CI startup namespace for the exposed profile; runtime fixture later creates policy/table; never a live operator.
CREATE SCHEMA telemetry;
CREATE TABLE public.prm_unrelated_sentinel (id integer PRIMARY KEY, value text NOT NULL);
INSERT INTO public.prm_unrelated_sentinel VALUES (1, 'synthetic unrelated application');
CREATE VIEW public.prm_unrelated_view WITH (security_invoker=true) AS SELECT * FROM public.prm_unrelated_sentinel;
GRANT SELECT ON public.prm_unrelated_sentinel, public.prm_unrelated_view TO authenticated;
CREATE FUNCTION prm_ci_proof.capture() RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object(
 'table', pg_get_serial_sequence('public.prm_unrelated_sentinel','id'),
 'table_acl', (SELECT relacl::text FROM pg_class WHERE oid='public.prm_unrelated_sentinel'::regclass),
 'view_acl', (SELECT relacl::text FROM pg_class WHERE oid='public.prm_unrelated_view'::regclass),
 'view', pg_get_viewdef('public.prm_unrelated_view'::regclass),
 'columns', (SELECT jsonb_agg(jsonb_build_array(attname,atttypid,attnotnull,attacl::text) ORDER BY attnum) FROM pg_attribute WHERE attrelid='public.prm_unrelated_sentinel'::regclass AND attnum>0),
 'data', (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.prm_unrelated_sentinel t),
 'auth_triggers', (SELECT coalesce(jsonb_agg(pg_get_triggerdef(t.oid) ORDER BY t.tgname),'[]'::jsonb) FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='auth' AND NOT t.tgisinternal));
$$;
CREATE TABLE prm_ci_proof.before_migration AS SELECT prm_ci_proof.capture() AS snapshot;
