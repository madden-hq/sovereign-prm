"""Isolated database exercises. Takes only the pinned offline renderer source."""
import hashlib
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

from render import render

STAMP = "2026-12-15T00:00:00Z"
COUNTS = """SELECT (SELECT count(*) FROM prm.contacts),
 (SELECT count(*) FROM prm.contact_source_keys),
 (SELECT count(*) FROM prm.contact_activity_metadata),
 (SELECT count(*) FROM prm.dedupe_candidates)"""


def digest(s):
    return hashlib.sha256(s.encode()).hexdigest()


def canonical(data):
    return json.dumps(data, sort_keys=True, separators=(",", ":"))


def exercise(sql, client, env, pat, fixture):
    # The existing isolated harness supplies both local fixture sessions.
    engine = pat[:pat.index("SET LOCAL ROLE")] + "SET LOCAL ROLE authenticated;\n"
    engine += fixture[fixture.index("SET LOCAL request.jwt.claim.sub = '2000"):fixture.index("DO $engine$")]
    baseline = json.loads(sql("""SET TIME ZONE 'UTC'; SELECT jsonb_build_object(
        'baseline_contacts',(SELECT jsonb_object_agg(id::text,md5(to_jsonb(x)::text)) FROM prm.contacts x),
        'baseline_notes_md5',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY id)::text,'[]')) FROM prm.contact_notes x),
        'baseline_tasks_md5',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY id)::text,'[]')) FROM prm.tasks x))"""))
    keys = [f"50000000-0000-4000-8000-{i:012d}" for i in range(1, 6)]
    cards = [dict(contact_key=k, first_name="Synthetic", last_name="Person", title=None,
                  organization=None, channel_metadata=[], observed_metadata=[]) for k in keys]
    cards[0]["channel_metadata"].append(dict(channel="sms", first_seen_at=STAMP,
                                            last_seen_at=STAMP, cadence_days=None, event_count=1))
    payload = canonical(dict(schema_version="wave1-apple-cards/v1", as_of=STAMP, contacts=cards))
    bindings = canonical(dict(baseline, payload_sha256=digest(payload), contacts={
        k: dict(disposition="load", action="create", company_id=None, contact_id=None,
                classification="family" if k == keys[-1] else "professional") for k in keys}))
    pairs = [dict(id=f"60000000-0000-4000-8000-{i:012d}", left_contact_key=keys[i],
                  right_contact_key=keys[i+1], candidate_version=1, method="name_company_review",
                  score=0.97) for i in (0, 2)]

    def professional(rows):
        return canonical(dict(payload_sha256=digest(payload), candidates=rows))

    def deny(stmt, reason):
        before = sql(COUNTS)
        result = subprocess.run(client, input=stmt, capture_output=True, text=True, env=env, timeout=10)
        assert result.returncode and reason in result.stderr, result.stderr[:200]
        assert sql(COUNTS) == before

    def fixture_ddl(pins):
        # This disposable cluster defaults to read-only, including for DDL.
        return tuple(s.replace("BEGIN;", "BEGIN READ WRITE;", 1) for s in render(source, pins))

    def install(pins):
        ddl, close = fixture_ddl(pins)
        sql(ddl)
        return close

    for lane, session, other, inputs, expected in [
            ("contacts", pat, engine, [payload, bindings], "7|7|3|0"),
            ("pairs", engine, pat, [professional(pairs)], "7|7|3|2")]:
        actor = sql(session + "SELECT prm.current_actor_id(); ROLLBACK;")
        count = 5 if lane == "contacts" else 2
        pins = dict(lane=lane, mode="rehearse", actor=digest(actor), count=count,
                    payload=digest(payload), as_of=STAMP, expires="2099-01-01T00:00:00Z")
        pins.update(dict(bindings=digest(bindings)) if lane == "contacts"
                    else dict(candidates=digest(inputs[0])))
        args = ",".join("$test$"+v+"$test$" for v in inputs)
        call = f"SELECT prm.wave1_{lane}_rehearse({args}); COMMIT;"
        # Negative installation controls are always rolled back.
        def reject_install(changes, message, invocation=call):
            ddl, _ = fixture_ddl(dict(pins, **changes))
            deny(ddl.removesuffix("COMMIT;\n") + session.split(";", 1)[1] + invocation, message)

        reject_install(dict(expires="2020-01-01T00:00:00Z"), "admission refused")
        reject_install(dict(actor="a"*64), "admission refused")
        reject_install(dict(count=count-1), "count or window mismatch")
        if lane == "pairs":
            for bad in [keys[4], keys[2], "70000000-0000-4000-8000-000000000001"]:
                changed = professional([pairs[0], dict(pairs[1], right_contact_key=bad)])
                reject_install(dict(candidates=digest(changed)), "batch rejected",
                               call.replace(inputs[0], changed))
        close = install(pins)
        before = sql(COUNTS)
        deny(other+call, "permission denied")
        deny(session.replace("READ WRITE", "READ ONLY")+call, "admission refused")
        deny(session.replace("READ WRITE", "ISOLATION LEVEL REPEATABLE READ READ WRITE")+call,
             "admission refused")
        deny(session.replace("10s", "60s")+call, "admission refused")
        for arg in inputs:
            deny(session+call.replace(arg, arg+" "), "batch rejected")
        assert sql(session+call) == str(-count)
        assert sql(COUNTS) == before
        sql(close)
        deny(session+call, "permission denied")
        close = install(dict(pins, mode="commit"))
        commit = call.replace("_rehearse(", "_commit(")
        assert sql(session+commit) == str(count)
        assert sql(COUNTS) == expected
        deny(session+commit, "batch rejected")
        sql(close)
        deny(session+commit, "permission denied")
        print("PASS", lane, "admission, bytes, count, rollback, commit, replay, closure")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("assertions required")
    source = Path(sys.argv[1]).read_bytes()
    harness = runpy.run_path(str(Path(__file__).resolve().parents[1] / "test-wave1-postgres.py"))
    with tempfile.TemporaryDirectory(prefix="prm-", dir="/tmp") as directory:
        harness["run_case"](Path(directory), True, exercise)
