"""Offline only. Build one reviewable invoker function and its closure from pins."""
import argparse
import ast
from datetime import datetime
import hashlib
import json
import re
from pathlib import Path

# golden-harness #223, c622cc7ef5a93bb12480cf3bdec5c363d4f76310
RENDERER = "44e1078bea83dcd7bb2ec34b79c54bd2ae77dea2c0beb6c7a75db875f5059c81"


def contact_body(source):
    # Never import or run an operator-supplied Python module.
    if hashlib.sha256(source).hexdigest() != RENDERER:
        raise ValueError("renderer drift")
    template, = [ast.literal_eval(n.value) for n in ast.parse(source).body
                 if isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name)
                 and n.targets[0].id == "CONTACT_SQL"]
    body = template.split("DO __OUTER__\n")[1].split("  -- A notice before COMMIT")[0]
    body = body.replace("__PAYLOAD__", "$1").replace(
        "nullif(current_setting('prm.wave1_bindings', true), '')", "$2")
    body = body.replace("  result_map jsonb := '{}'::jsonb;\n", "")
    body = body.replace("    result_map := result_map || jsonb_build_object(c->>'contact_key',cid);",
                        "    written := written + 1;")
    return body + "END;"


ENGINE = """
DECLARE
  r jsonb; a bigint; b bigint;
BEGIN
  IF encode(sha256(convert_to($1,'UTF8')),'hex') IS DISTINCT FROM '__CANDIDATES__' THEN
    RAISE EXCEPTION 'Candidate bytes differ';
  END IF;
  IF $1::jsonb->>'payload_sha256' IS DISTINCT FROM '__SHA__'
     OR ($1::jsonb - 'payload_sha256' - 'candidates') <> '{}'::jsonb THEN
    RAISE EXCEPTION 'Invalid professional projection';
  END IF;
  FOR r IN SELECT value FROM jsonb_array_elements($1::jsonb->'candidates') LOOP
    SELECT contact_id INTO STRICT a FROM prm.contact_source_keys
      WHERE contact_key=(r->>'left_contact_key')::uuid AND payload_sha256='__SHA__';
    SELECT contact_id INTO STRICT b FROM prm.contact_source_keys
      WHERE contact_key=(r->>'right_contact_key')::uuid AND payload_sha256='__SHA__';
    IF a=b OR (SELECT count(*) FROM prm.contacts
          WHERE id IN (a,b) AND classification='professional') <> 2 THEN
      RAISE EXCEPTION 'Two distinct professional contacts required';
    END IF;
    -- The existing guard locks and rechecks both contacts. Any conflict aborts.
    INSERT INTO prm.dedupe_candidates
      (id,left_contact_id,right_contact_id,candidate_version,method,score,computed_at)
    VALUES ((r->>'id')::uuid,least(a,b),greatest(a,b),(r->>'candidate_version')::integer,
            r->>'method',(r->>'score')::numeric,'__ASOF__'::timestamptz);
    written := written + 1;
  END LOOP;
END;
"""


def render(source, pins):
    contact = contact_body(source)
    lane, mode = pins["lane"], pins["mode"]
    if lane not in ("contacts", "pairs") or mode not in ("rehearse", "commit"):
        raise ValueError("unknown operation")
    pat = lane == "contacts"
    digests = {"actor", "payload", "bindings" if pat else "candidates"}
    if set(pins) != digests | {"lane", "mode", "count", "expires", "as_of"}:
        raise ValueError("unexpected or missing pin")
    for key in digests:
        if not re.fullmatch("[a-f0-9]{64}", pins[key]):
            raise ValueError("invalid SHA-256")
    for key in ("expires", "as_of"):
        if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z", pins[key]):
            raise ValueError("UTC required")
        datetime.fromisoformat(pins[key][:-1])
    count = pins["count"]
    if type(count) is not int or not 1 <= count <= (1209 if pat else 15):
        raise ValueError("invalid reviewed batch size")
    body = (contact if pat else ENGINE).replace("__SHA__", pins["payload"])
    if pat:
        body = body.replace("__BIND_SHA__", pins["bindings"]).replace(
            "  p := payload_text::jsonb;", """  p := payload_text::jsonb;
  IF p->>'as_of' IS DISTINCT FROM '__ASOF__' THEN
    RAISE EXCEPTION 'Observation time differs';
  END IF;""")
    else:
        body = body.replace("__CANDIDATES__", pins["candidates"])
    body = body.replace("__ASOF__", pins["as_of"])
    if "__" in body or "RAISE NOTICE" in body or "wave1_bindings" in body:
        raise ValueError("unexpected SQL template")
    role, cap = ("prm_pat", "pat") if pat else ("authenticated", "engine")
    args = "payload_text_in text, bindings_text_in text" if pat else "candidates_in text"
    name = f"prm.wave1_{lane}_{mode}"
    sig = name + ("(text,text)" if pat else "(text)")
    expiry = f"clock_timestamp() >= '{pins['expires']}'::timestamptz"
    size = "octet_length($1) BETWEEN 1 AND 4194304 AND octet_length($2) BETWEEN 1 AND 2097152" if pat else "octet_length($1) BETWEEN 1 AND 65536"
    finish = "RAISE EXCEPTION 'Rehearsal rollback' USING ERRCODE='W1803';" if mode == "rehearse" else "RETURN written;"
    tx = """BEGIN;
SET LOCAL search_path = pg_catalog;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
"""
    install = tx + f"""
CREATE FUNCTION {name}({args}) RETURNS integer
LANGUAGE plpgsql VOLATILE SECURITY INVOKER
SET search_path = pg_catalog SET lock_timeout = '5s' SET timezone = 'UTC'
AS $wave$
DECLARE
  written integer := 0;
BEGIN
  IF current_user <> '{role}' OR prm.current_capability() IS DISTINCT FROM '{cap}'
     OR encode(sha256(convert_to(prm.current_actor_id()::text,'UTF8')),'hex')
          IS DISTINCT FROM '{pins["actor"]}'
     OR NOT EXISTS (SELECT FROM pg_roles WHERE rolname=current_user
        AND NOT (rolsuper OR rolbypassrls OR rolcanlogin OR rolcreatedb OR rolcreaterole OR rolreplication))
     OR current_setting('transaction_read_only') <> 'off'
     OR current_setting('transaction_isolation') <> 'read committed'
     OR NOT EXISTS (SELECT FROM pg_settings WHERE name='statement_timeout'
                    AND setting::bigint BETWEEN 1 AND 30000)
     OR ({size}) IS NOT TRUE OR {expiry} THEN
    RAISE EXCEPTION 'Wave 1 admission refused';
  END IF;
  PERFORM pg_advisory_xact_lock(574,1);
  IF {expiry} OR EXISTS (SELECT FROM pg_class WHERE oid IN
       ('prm.contacts'::regclass,'prm.contact_source_keys'::regclass,
        'prm.contact_activity_metadata'::regclass,'prm.dedupe_candidates'::regclass,
        'prm.trusted_identities'::regclass,'prm.sales'::regclass)
       AND NOT (relrowsecurity AND relforcerowsecurity)) THEN
    RAISE EXCEPTION 'Wave 1 preconditions changed';
  END IF;
  BEGIN
    BEGIN
{body}
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'Wave 1 batch rejected';
    END;
    IF written <> {count} OR {expiry} THEN
      RAISE EXCEPTION 'Wave 1 count or window mismatch';
    END IF;
    {finish}
  EXCEPTION WHEN SQLSTATE 'W1803' THEN
    RETURN -written;
  END;
END;
$wave$;
REVOKE ALL ON FUNCTION {sig} FROM PUBLIC, anon, service_role, authenticated, prm_pat;
GRANT EXECUTE ON FUNCTION {sig} TO {role};
DO $acl$
BEGIN
  IF EXISTS (
    SELECT FROM pg_proc p, LATERAL aclexplode(p.proacl) a
    WHERE p.oid='{sig}'::regprocedure AND a.privilege_type='EXECUTE'
      AND a.grantee NOT IN (p.proowner,'{role}'::regrole)
  ) THEN
    RAISE EXCEPTION 'Unexpected default function access';
  END IF;
END;
$acl$;
COMMIT;
"""
    close = tx + f"REVOKE EXECUTE ON FUNCTION {sig} FROM {role};\nCOMMIT;\n"
    return install, close


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("renderer", type=Path)
    parser.add_argument("pins", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    sql, closure = render(args.renderer.read_bytes(), json.loads(args.pins.read_bytes()))
    args.output.mkdir(mode=0o700)
    for filename, text in [("install.sql", sql), ("close.sql", closure)]:
        with (args.output / filename).open("x", encoding="utf-8") as f:
            f.write(text)
        print(filename, hashlib.sha256(text.encode()).hexdigest())
