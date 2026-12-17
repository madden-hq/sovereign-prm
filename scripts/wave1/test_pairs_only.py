"""Synthetic-only narrow delivery tests using the original private-socket fixture."""
from pathlib import Path
import json
import runpy
import subprocess
import tempfile
import time

from pairs_only import digest, render


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"))


def exercise(sql, client, env, pat, fixture):
    auth = pat[:pat.index("SET LOCAL ROLE")] + "SET LOCAL ROLE authenticated;\n"
    engine = auth + fixture[fixture.index("SET LOCAL request.jwt.claim.sub = '2000"):fixture.index("DO $engine$")]
    scoped = auth + fixture[fixture.index("SET LOCAL request.jwt.claim.sub = '3000"):fixture.index("DO $unknown$")]
    actor = sql(scoped + "SELECT prm.current_actor_id(); ROLLBACK;")
    payload = "b"*64
    keys = [f"50000000-0000-4000-8000-{i:012d}" for i in range(30)]
    mapped = canonical(dict(zip(keys, range(1, 31))))
    projection = canonical(dict(payload_sha256=payload, candidates=[
        dict(id=f"60000000-0000-4000-8000-{i:012d}", left_contact_key=keys[i+1],
             right_contact_key=keys[i], candidate_version=1, score=0.9, method="exact_phone")
        for i in range(0, 30, 2)]))
    pins = dict(count=15, actor=digest(actor), provenance="a"*64, readback=digest(mapped),
                projection=digest(projection), as_of="2026-12-16T00:00:00Z", expires="2099-01-01T00:00:00Z")
    for delta in [dict(actor="unknown"), dict(count=1), dict(projection="f"*64),
                  dict(readback="b"*64), dict(provenance=""), dict(expires="never")]:
        try:
            render(projection, mapped, dict(pins, **delta))
        except ValueError:
            continue
        raise AssertionError("unexpected pins accepted")
    files = render(projection, mapped, pins)
    body = files["rows.json"]
    install = files["install.sql"].replace("BEGIN;", "BEGIN READ WRITE;", 1)
    close = files["close.sql"].replace("BEGIN;", "BEGIN READ WRITE;", 1)
    call = f"SELECT prm.wave1_exact_pairs('{body}'); COMMIT;"
    count = "SELECT count(*) FROM prm.dedupe_candidates"
    admin = "BEGIN READ WRITE; "
    retained = """SELECT user_id,capability FROM prm.trusted_identities
                   WHERE capability IN ('pat','engine') ORDER BY 1"""
    original = sql(retained)

    def deny(stmt, message):
        before = sql(count)
        r = subprocess.run(client, input=stmt, capture_output=True, text=True, env=env, timeout=15)
        assert r.returncode and message in r.stderr, r.stderr[:300]
        assert sql(count) == before

    def direct(rows):
        values = ",".join("("+",".join("'"+v+"'" for v in row)+")" for row in rows)
        return "INSERT INTO prm.dedupe_candidates VALUES "+values+"; COMMIT;"

    # Local fixture only. No hosted account, credential, role grant or connection.
    sql(admin + """
        ALTER TABLE auth.users ADD COLUMN role text, ADD COLUMN deleted_at timestamptz,
                               ADD COLUMN banned_until timestamptz;
        COMMIT;""")
    deny(install, "Unexpected provisioning baseline")
    sql(admin + f"INSERT INTO auth.users(id,role) VALUES ('{actor}','authenticated'); COMMIT;")
    sql(pat + "INSERT INTO prm.contacts(first_name,classification) VALUES "
        + ",".join("('Demo','professional')" for i in range(1, 31))
        + "; INSERT INTO prm.contact_source_keys VALUES "
        + ",".join(f"('{k}',{i},'{payload}')" for i,k in enumerate(keys,1)) + "; COMMIT;")
    deny(admin + "ALTER TABLE prm.contacts NO FORCE ROW LEVEL SECURITY; " +
         install.split(";", 1)[1], "Unexpected provisioning baseline")
    deny(admin + "ALTER DEFAULT PRIVILEGES GRANT EXECUTE ON FUNCTIONS TO authenticator; " +
         install.split(";", 1)[1], "Unexpected default execution privileges")
    # A different reviewed source payload cannot validate the same row set.
    stale = projection.replace(payload, "c"*64)
    drift = render(stale, mapped, dict(pins, projection=digest(stale)))
    registration = f"INSERT INTO prm.trusted_identities VALUES ('{actor}','wave1_rehearse'); "
    deny(drift["install.sql"].replace("BEGIN;", "BEGIN READ WRITE;", 1).removesuffix("COMMIT;\n")
         + registration + scoped.split(";",1)[1] + direct(json.loads(body)), "Unreviewed pair")
    expired = render(projection, mapped, dict(pins, as_of="2001-01-01T00:00:00Z",
                                             expires="2001-01-01T00:05:00Z"))
    deny(expired["install.sql"].replace("BEGIN;", "BEGIN READ WRITE;", 1), "Unexpected provisioning baseline")
    sql(install)
    deny(admin+f"INSERT INTO prm.trusted_identities VALUES ('{actor}','engine');", "violates check constraint")
    deny(scoped+call, "admission refused")
    deny(engine+call, "admission refused")
    deny(pat+call, "permission denied")
    sql(admin + f"INSERT INTO prm.trusted_identities VALUES ('{actor}','wave1_rehearse'); COMMIT;")
    assert sql(scoped+call) == "-15" and sql(count) == "0"
    rows = json.loads(body)
    deny(scoped+direct(rows), "Full rehearsal rolled back")
    deny(scoped+direct(rows[:1]), "window or set refused")
    deny(scoped+direct(rows[:1]*2), "duplicate key")
    for field, other in enumerate(["80000000-0000-4000-8000-000000000001", "799", "804",
                                   "2", "exact_email", "0.9000001", "2026-12-14T00:00:00Z"]):
        changed = json.loads(body)
        changed[0][field] = other
        deny(scoped+direct(changed), "Unreviewed pair")
    deny(scoped+call.replace(body, body+" "), "admission refused")
    deny(scoped+"SELECT prm.wave1_exact_pairs(NULL);", "admission refused")
    deny(scoped.replace("READ WRITE","READ ONLY")+call, "admission refused")
    deny(scoped.replace("READ WRITE","ISOLATION LEVEL REPEATABLE READ READ WRITE")+call, "admission refused")
    deny(scoped+call.replace(body, "x"*65537), "admission refused")
    deny(scoped.replace("10s","60s")+direct(rows), "window or set refused")
    deny(scoped+"INSERT INTO prm.contacts(first_name) VALUES('Demo');", "Unauthorized CRM guard")
    deny(scoped+"INSERT INTO prm.trusted_identities DEFAULT VALUES;", "permission denied")
    for table in ("contacts", "contact_source_keys", "contact_activity_metadata", "companies",
                  "sales", "contact_engine_state", "relationships", "dedupe_candidates"):
        assert sql(scoped+f"SELECT count(*) FROM prm.{table}; COMMIT;") == "0"
    assert sql(engine+"SELECT prm.current_capability(); COMMIT;") == "engine"
    assert sql(pat+"SELECT prm.current_capability(); COMMIT;") == "pat"
    assert sql(retained) == original
    # Existing Engine publishing remains distinct from scoped authority.
    assert sql(engine+direct(rows[:1]).replace("COMMIT;", "ROLLBACK;")) == ""
    assert sql(count) == "0"
    deny(admin+"ALTER TABLE prm.dedupe_candidates DISABLE TRIGGER wave1_complete_set; "
         + scoped.split(";",1)[1] + direct(rows), "Unreviewed pair")
    deny(pat+"UPDATE prm.contacts SET classification='friend' WHERE id=1; "
         + scoped.split(";",1)[1] + direct(rows), "professional contacts")
    print("PASS unmapped, role, exact rows, raw rollback, partial, ACL, RLS, timeouts and isolation")
    sql(admin + f"UPDATE prm.trusted_identities SET capability='wave1_commit' WHERE user_id='{actor}'; COMMIT;")
    deny(scoped+direct(rows[:1]), "window or set refused")
    # Confirm a real replay waits behind the first writer and then fails.
    def race(first, waiting, rejection=None):
        with subprocess.Popen(client, text=True, env=env, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE) as holder:
            holder.stdin.write(first+" SELECT pg_backend_pid();\n")
            holder.stdin.flush()
            pid = int(holder.stdout.readline())
            with subprocess.Popen(client, text=True, env=env, stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE) as waiter:
                waiter.stdin.write(waiting+"\n")
                waiter.stdin.close()
                try:
                    deadline = time.monotonic()+3
                    check = f"SELECT EXISTS(SELECT FROM pg_stat_activity WHERE {pid}=ANY(pg_blocking_pids(pid)))"
                    while sql(check) != "t":
                        if time.monotonic() > deadline or waiter.poll() is not None:
                            raise RuntimeError("lock wait missing")
                        time.sleep(0.03)
                finally:
                    holder.stdin.write("COMMIT;\n")
                    holder.stdin.close()
                assert holder.wait(timeout=8) == 0
                code = waiter.wait(timeout=8)
                if rejection:
                    assert code and rejection in waiter.stderr.read()
                else:
                    assert code == 0, waiter.stderr.read()

    assert sql(scoped+call.replace("COMMIT;", "ROLLBACK;")) == "15" and sql(count) == "0"
    race(scoped+direct(rows).removesuffix("COMMIT;"), scoped+call, "Pair conflict")
    assert sql(count) == "15"
    deny(scoped+call, "Pair conflict")
    race(admin+"LOCK TABLE prm.dedupe_candidates IN ROW EXCLUSIVE MODE;", close)
    deny(scoped+call, "permission denied")
    deny(scoped+direct(rows), "Candidate publication requires")
    assert sql(scoped+"SELECT prm.current_capability() IS NULL; COMMIT;") == "t"
    assert sql(count) == "15" and sql(retained) == original
    print("PASS 15 pairs, scoped commit, concurrent replay, closure waits, raw and RPC closure, retained Pat and Engine")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("assertions required")
    harness = runpy.run_path(str(Path(__file__).resolve().parents[1]/"test-wave1-postgres.py"))
    with tempfile.TemporaryDirectory(prefix="prm-", dir="/tmp") as directory:
        harness["run_case"](Path(directory), True, exercise)
