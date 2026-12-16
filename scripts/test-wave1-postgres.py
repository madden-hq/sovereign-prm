"""Run the two Wave 1 installation orders and lock races on local synthetic data."""
import os
from pathlib import Path
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1] / "supabase"
MIGRATIONS = sorted((ROOT / "prm-migrations").glob("*.sql"))
WAVE = ROOT / "prm-migrations/20261216000000_prm_wave1_metadata.sql"
ACTIVATION = ROOT / "prm-activation"
BOOT = """
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role BYPASSRLS;
CREATE ROLE authenticator;
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY, email text);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
"""
SESSION = """
BEGIN READ WRITE;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
SET LOCAL ROLE prm_pat;
SET LOCAL request.jwt.claim.sub = '10000000-0000-4000-8000-000000000798';
"""
ACTIVITY = """INSERT INTO prm.contact_activity_metadata VALUES
 ({},'sms','direct_message',now(),now(),NULL,1,now(),repeat('b',64));"""
CHANGE = "UPDATE prm.contacts SET classification='friend' WHERE id={};"


def run_case(directory, active, after_fixture=None):
    # Ignore inherited connection settings. Only this private Unix socket is used.
    env = {"PATH": os.environ["PATH"], "LC_ALL": "C", "HOME": str(directory)}
    data = directory / "db"
    ctl = ["pg_ctl", "-D", str(data), "-w", "-t", "10"]
    client = ["psql", "-XqAtw", "-h", str(directory), "-p", "56198", "-U", "postgres",
              "-d", "postgres", "-v", "ON_ERROR_STOP=1"]

    def sql(source):
        return subprocess.run(client, input=source, text=True, check=True, env=env,
                              stdout=subprocess.PIPE, timeout=15).stdout.strip()

    def race(first, second, expected):
        with subprocess.Popen(client, env=env, text=True, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE) as holder:
            holder.stdin.write(SESSION + first + "\nSELECT pg_backend_pid();\n")
            holder.stdin.flush()
            pid = int(holder.stdout.readline())
            with subprocess.Popen(client, env=env, text=True, stdin=subprocess.PIPE,
                                  stderr=subprocess.PIPE) as waiter:
                waiter.stdin.write(SESSION + second + "\nCOMMIT;\n")
                waiter.stdin.close()
                try:
                    until = time.monotonic() + 3
                    while sql(f"SELECT EXISTS(SELECT FROM pg_stat_activity WHERE {pid}=ANY(pg_blocking_pids(pid)));") != "t":
                        if time.monotonic() > until or waiter.poll() is not None:
                            raise RuntimeError("second session did not wait on the contact")
                        time.sleep(0.03)
                finally:
                    holder.stdin.write("COMMIT;\n")
                    holder.stdin.close()
                if holder.wait(timeout=5) or not waiter.wait(timeout=6) or expected not in waiter.stderr.read():
                    raise RuntimeError("race failed to reject the losing transaction")

    subprocess.run(["initdb", "-D", str(data), "-U", "postgres", "-A", "trust",
                    "--no-locale", "-E", "UTF8"], check=True, env=env, timeout=15,
                   stdout=subprocess.DEVNULL)
    subprocess.run(ctl + ["-l", str(directory / "log"), "-o",
                          f"-k {directory} -p 56198 -c listen_addresses=''", "start"],
                   check=True, env=env, stdout=subprocess.DEVNULL)
    try:
        sql(BOOT)
        for path in MIGRATIONS:
            if path.name >= WAVE.name:
                break
            sql(path.read_text())
        if not active:
            sql(WAVE.read_text())
        grants = (ACTIVATION / "02-grants.sql").read_text()
        if active:
            # Model the pre-Wave activation without adding future grants early.
            grants = grants[:grants.index("    -- These two tables")] + grants[grants.index("    FOR function_entry IN"):]
        sql("BEGIN READ WRITE; ALTER DATABASE postgres SET default_transaction_read_only=on;\n"
            + (ACTIVATION / "01-role.sql").read_text() + grants
            + (ACTIVATION / "03-policies.sql").read_text() + "COMMIT;")
        if active:
            sql(WAVE.read_text())
        # Reuse the raw DML assertions without requiring a native pgTAP package.
        tests = (ROOT / "prm-tests/wave1_metadata.test.sql").read_text()
        body = tests[tests.index("INSERT INTO auth.users"):tests.index("SELECT pass(")]
        sql("BEGIN READ WRITE;\n" + body + "COMMIT;")
        if after_fixture is not None:
            return after_fixture(sql, client, env, SESSION, body)
        sql(SESSION + """
          INSERT INTO prm.contacts(first_name,classification)
            VALUES ('Lock A','professional'),('Lock B','professional');
          INSERT INTO prm.contact_source_keys VALUES (gen_random_uuid(),1,repeat('a',64));
          INSERT INTO prm.contact_source_keys VALUES (gen_random_uuid(),79802,repeat('a',64));
          COMMIT;""")
        race(ACTIVITY.format(1), CHANGE.format(1), "Contact classification blocked")
        race(CHANGE.format(2), ACTIVITY.format(2), "Activity requires a professional contact")
        if sql("SELECT count(*) FROM prm.contact_activity_metadata JOIN prm.contacts ON id=contact_id WHERE classification <> 'professional'") != "0":
            raise RuntimeError("personal activity persisted")
        print("PASS", "already active" if active else "fresh activation", "DML and both lock orders")
    finally:
        subprocess.run(ctl + ["-m", "fast", "stop"], check=True, env=env,
                       stdout=subprocess.DEVNULL)


if __name__ == "__main__":
    for existing in (False, True):
        with tempfile.TemporaryDirectory(prefix="prm-", dir="/tmp") as tmp:
            run_case(Path(tmp), existing)
