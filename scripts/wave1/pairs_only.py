"""Offline proposal. No connection, user provisioning or automatic activation."""
from datetime import datetime
from decimal import Decimal
from hashlib import sha256
import argparse
import json
from pathlib import Path
import re
from uuid import UUID

ROOT = Path(__file__).resolve().parents[2] / "supabase/prm-migrations"
METHODS = {"exact_phone", "exact_email", "name_company_review"}


def digest(text):
    return sha256(text.encode("utf-8")).hexdigest()


def utc(value):
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z", value):
        raise ValueError("expected UTC timestamp")
    return datetime.fromisoformat(value[:-1])


def project(projection, mapped, pins):
    """Resolve the merged renderer's professional projection against reviewed readback."""
    if set(pins) != {"actor", "provenance", "projection", "readback", "as_of", "expires", "count"}:
        raise ValueError("pin inventory")
    for key in ("actor", "provenance", "projection", "readback"):
        if not re.fullmatch("[0-9a-f]{64}", pins[key]):
            raise ValueError("required private SHA-256")
    if digest(projection) != pins["projection"] or digest(mapped) != pins["readback"]:
        raise ValueError("input drift")
    stamp = utc(pins["as_of"])
    if stamp >= utc(pins["expires"]):
        raise ValueError("invalid window")
    data = json.loads(projection)
    if json.dumps(data, sort_keys=True, ensure_ascii=False, separators=(",", ":"), allow_nan=False) != projection:
        raise ValueError("noncanonical input")
    if set(data) != {"payload_sha256", "candidates"} or not re.fullmatch("[0-9a-f]{64}", data["payload_sha256"]):
        raise ValueError("projection")
    if type(pins["count"]) is not int or not 1 <= pins["count"] == len(data["candidates"]) <= 15:
        raise ValueError("count")
    ids = json.loads(mapped)
    if json.dumps(ids, sort_keys=True, separators=(",", ":")) != mapped:
        raise ValueError("noncanonical mapping")
    rows, hashes, pairs, used = [], {}, set(), set()
    for c in data["candidates"]:
        if set(c) != {"id", "left_contact_key", "right_contact_key", "method", "score", "candidate_version"}:
            raise ValueError("unexpected pair fields")
        keys = [c["left_contact_key"], c["right_contact_key"]]
        if any(str(UUID(k)) != k for k in [*keys, c["id"]]) or c["id"] in hashes:
            raise ValueError("identity")
        used.update(keys)
        if any(type(ids[k]) is not int or not 0 < ids[k] < 2**63 for k in keys):
            raise ValueError("contact mapping")
        lk, rk = sorted(keys, key=ids.get)
        a, b = ids[lk], ids[rk]
        if a == b or (a, b) in pairs or c["method"] not in METHODS:
            raise ValueError("pair")
        pairs.add((a, b))
        score = Decimal(str(c["score"]))
        if (type(c["candidate_version"]) is not int or c["candidate_version"] != 1
                or type(c["score"]) not in (float, int) or not 0 <= score <= 1
                or score.as_tuple().exponent < -6):
            raise ValueError("version or score")
        fields = [c["id"], str(a), str(b), "1", c["method"], format(abs(score), ".6f"),
                  stamp.strftime("%Y-%m-%dT%H:%M:%S.%fZ")]
        hashes[c["id"]] = digest("|".join(fields + [lk, rk]))
        rows.append(fields)
    if used != set(ids):
        raise ValueError("readback must contain only reviewed endpoints")
    return json.dumps(sorted(rows), separators=(",", ":")), sorted(hashes.values()), data["payload_sha256"]


def original(filename, expected, signature):
    text = (ROOT / filename).read_text()
    if digest(text) != expected:
        raise ValueError("migration drift")
    start = text.index("CREATE FUNCTION prm." + signature)
    definition = text[start:text.index("$fn$;", start)+5]
    return definition.replace("CREATE FUNCTION", "CREATE OR REPLACE FUNCTION", 1)


def render(projection, mapped, pins):
    body, hashes, payload = project(projection, mapped, pins)
    resolver = original("20261215000000_prm.sql",
                        "eff0fc2db539857658d51a16343855eb1817b8a3764bbd00d91c0bf4daaba39f",
                        "current_capability()")
    guard = original("20261215000001_prm_guards.sql",
                     "f11b00430499e1187706d6528e9c3726cb84ceff596d907ada60e65537b92946",
                     "guard_engine_contacts()")
    lock = original("20261215000003_prm_decisions.sql",
                    "eb4d12ebd3973cd58069aec0994500a5d7dd2aa51147018aa751c487e8363eca",
                    "lock_candidate_pair()")
    actor = pins["actor"]
    capabilities = "('wave1_rehearse','wave1_commit')"
    match = f"encode(sha256(convert_to(i.user_id::text,'UTF8')),'hex')='{actor}'"
    expiry = f"clock_timestamp() >= '{pins['expires']}'::timestamptz"
    trusted = f"(i.capability IN {capabilities} AND {match} AND statement_timestamp() < '{pins['expires']}'::timestamptz)"
    row_hashes = ",".join(f"'{h}'" for h in hashes)
    guard_extra = f"""
  IF prm.current_capability() IN {capabilities} THEN
    IF TG_RELID <> 'prm.dedupe_candidates'::regclass OR TG_OP <> 'INSERT'
       OR NOT EXISTS (SELECT FROM pg_trigger WHERE tgrelid=TG_RELID
          AND tgfoid='prm.wave1_complete_set()'::regprocedure AND tgtype=4
          AND tgenabled IN ('O','A') AND tgnewtable='inserted_pairs')
       OR {expiry} OR NEW.score <> round(NEW.score,6)
       OR NOT EXISTS (
         SELECT FROM prm.contact_source_keys l, prm.contact_source_keys r
          WHERE l.contact_id=NEW.left_contact_id AND r.contact_id=NEW.right_contact_id
            AND l.payload_sha256='{payload}' AND r.payload_sha256='{payload}'
            AND encode(sha256(convert_to(concat_ws('|',NEW.id,NEW.left_contact_id,
              NEW.right_contact_id,NEW.candidate_version,NEW.method,NEW.score::numeric(7,6),
              to_char(NEW.computed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
              l.contact_key,r.contact_key),'UTF8')),'hex') IN ({row_hashes})
       ) THEN
      RAISE EXCEPTION 'Unreviewed pair or source mapping';
    END IF;
  END IF;
"""
    # Preserve the original guard's ordered locks and professional recheck.
    old_check = "prm.current_capability() IS DISTINCT FROM 'engine'"
    scoped_check = f"""({old_check} AND NOT (
       TG_RELID='prm.dedupe_candidates'::regclass AND TG_OP='INSERT'
       AND coalesce(prm.current_capability() IN {capabilities},false)))"""
    scoped_lock = lock.replace("  IF TG_TABLE_SCHEMA", guard_extra+"  IF TG_TABLE_SCHEMA", 1)
    scoped_lock = scoped_lock.replace(old_check, scoped_check)
    scoped_guard = guard.replace(old_check, scoped_check)
    scoped_resolver = resolver.replace("(i.capability = 'engine' OR", f"({trusted} OR i.capability = 'engine' OR")
    template = Path(__file__).with_name("pairs_only.sql.in").read_text()
    values = dict(RESOLVER=scoped_resolver, GUARD=scoped_guard, LOCK=scoped_lock,
                  LOCK_HASH=digest(lock.split("$fn$")[1]),
                  RESOLVER_HASH=digest(resolver.split("$fn$")[1]),
                  GUARD_HASH=digest(guard.split("$fn$")[1]), ACTOR=actor,
                  EXPIRY=expiry, COUNT=str(len(hashes)), BODY=digest(body),
                  PROVENANCE=pins["provenance"], PROJECTION=pins["projection"],
                  READBACK=pins["readback"])
    sql = re.sub(r"@([A-Z_]+)@", lambda m: values[m[1]], template)
    install, close = sql.split("-- CLOSURE\n")
    return {"install.sql": install, "close.sql": close, "rows.json": body}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("projection", "mapped", "pins", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    files = render(args.projection.read_bytes().decode(), args.mapped.read_bytes().decode(),
                   json.loads(args.pins.read_bytes()))
    args.output.mkdir(mode=0o700)
    for name, text in files.items():
        with (args.output/name).open("xb") as f:
            f.write(text.encode())
        print(name, digest(text))
