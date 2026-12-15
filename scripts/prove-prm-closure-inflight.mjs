if (process.env.CI !== "true" || process.env.GITHUB_ACTIONS !== "true") {
  console.error("FAIL");
  process.exit(1);
}
const { spawn } = await import("node:child_process");
const { fileURLToPath } = await import("node:url");
const cwd = fileURLToPath(new URL("../", import.meta.url));
const deadline = Date.now() + 55000;
const children = new Set();
let stage = "setup";
let lastCode = "none";
let lastOperation = "unknown";
let lastLocation = "none";
const consume = (result) => {
  lastCode = result.sqlstate;
  lastOperation = result.operation;
  lastLocation = result.location;
  return result;
};
const requireProof = (value) => {
  if (!value) throw new Error();
};
const pause = () => new Promise((resolve) => setTimeout(resolve, 50));
function psql(sql, args = [], applicationName = "prm_ci_observer") {
  requireProof(Date.now() < deadline);
  const child = spawn(
    "psql",
    [
      "--no-psqlrc",
      "-w",
      "-qAt",
      "-h",
      "127.0.0.1",
      "-p",
      "54342",
      "-U",
      "postgres",
      "-d",
      "postgres",
      "-v",
      "ON_ERROR_STOP=1",
      "-v",
      "VERBOSITY=verbose",
      ...args,
    ],
    {
      cwd,
      stdio: ["pipe", "pipe", "pipe"],
      // Only the disposable local CI fixture credential; ignore ambient PG service settings.
      env: {
        PATH: process.env.PATH,
        PGPASSWORD: "postgres",
        PGCONNECT_TIMEOUT: "3",
        PGAPPNAME: applicationName,
        CI: "true",
        GITHUB_ACTIONS: "true",
      },
    },
  );
  let out = "",
    err = "",
    failed = false,
    killTimer;
  const stop = () => {
    failed = true;
    child.kill("SIGTERM");
    killTimer ??= setTimeout(() => child.kill("SIGKILL"), 250);
  };
  const timer = setTimeout(stop, Math.min(15000, deadline - Date.now()));
  const done = new Promise((resolve) => {
    child.on("error", () => {
      failed = true;
    });
    child.stdin.on("error", () => {
      failed = true;
    });
    child.stdout.on("data", (data) => {
      out += data;
      if (out.length > 65536) stop();
    });
    child.stderr.on("data", (data) => {
      err += data;
      if (err.length > 65536) stop();
    });
    child.on("close", (code) => {
      clearTimeout(timer);
      clearTimeout(killTimer);
      children.delete(job);
      const ok = !failed && code === 0;
      const operations = [
        ['permission denied to set role "prm_pat"', "role-switch-prm-pat"],
        ["permission denied for schema prm", "schema-prm"],
        ["permission denied for table legacy_freeze_manifest", "manifest-read"],
        [
          "permission denied for function refuse_legacy_write",
          "freeze-function",
        ],
      ];
      resolve({
        sqlstate: ok
          ? "none"
          : (err.match(/(?:ERROR|FATAL):\s+([0-9A-Z]{5})\b/)?.[1] ?? "none"),
        operation: ok
          ? "unknown"
          : (operations.find(([message]) => err.includes(message))?.[1] ??
            "unknown"),
        location: ok
          ? "none"
          : (err.match(
              /(?:^|\n)(?:psql:)?supabase\/prm-activation\/runtime-retention-proof\.psql:([0-9]+):/,
            )?.[1] ?? "none"),
        ok: !failed && code === 0,
        truth: out.trim() === "t",
        canceled:
          !failed && code !== null && code !== 0 && /\b57014\b/.test(err),
      });
    });
  });
  const job = { done, stop };
  children.add(job);
  child.stdin.end(sql);
  return done;
}
const catalog = (setting) => `EXISTS (SELECT FROM pg_db_role_setting s
  JOIN pg_database d ON d.oid=s.setdatabase WHERE d.datname=current_database()
  AND s.setrole=0 AND 'default_transaction_read_only=${setting}'=ANY(s.setconfig))`;
const writer = (applicationName, lastName) =>
  psql(
    `BEGIN READ WRITE;
  -- gset fails unless the current handoff leaves exactly one trusted Pat.
  SELECT user_id::text AS pat_sub,
    json_build_object('sub', user_id, 'role', 'prm_pat')::text AS pat_claims
    FROM prm.trusted_identities WHERE capability='pat' \\gset
  SET LOCAL ROLE prm_pat;
  SET LOCAL request.jwt.claim.sub TO :'pat_sub';
  SET LOCAL request.jwt.claims TO :'pat_claims';
  INSERT INTO prm.contacts(first_name, last_name, classification)
    VALUES ('Fictional Inflight', '${lastName}', 'friend');
  SELECT pg_sleep(4); COMMIT;`,
    [],
    applicationName,
  );
async function awaitLock(applicationName) {
  for (let i = 0; i < 40; i++) {
    const result = await psql(`SELECT EXISTS (SELECT FROM pg_locks l
      JOIN pg_stat_activity a ON a.pid=l.pid WHERE a.application_name='${applicationName}'
      AND l.relation='prm.contacts'::regclass AND l.mode='RowExclusiveLock' AND l.granted);`);
    requireProof(consume(result).ok);
    if (result.truth) return;
    if (i < 39) await pause();
  }
  throw new Error();
}
async function awaitClosureWait() {
  for (let i = 0; i < 40; i++) {
    const result =
      await psql(`SELECT EXISTS (SELECT FROM pg_stat_activity closer
      JOIN pg_locks waiting ON waiting.pid=closer.pid
      JOIN pg_locks held ON held.locktype=waiting.locktype
        AND held.database=waiting.database AND held.relation=waiting.relation
      JOIN pg_stat_activity writer ON writer.pid=held.pid
      WHERE closer.application_name='prm_ci_close'
        AND closer.state='active' AND closer.wait_event_type='Lock'
        AND position('$prm_close$' in closer.query)>0
        AND waiting.relation='prm.contacts'::regclass
        AND waiting.mode='AccessExclusiveLock' AND NOT waiting.granted
        AND writer.application_name='prm_ci_inflight_second'
        AND held.mode='RowExclusiveLock' AND held.granted
        AND writer.pid=ANY(pg_blocking_pids(closer.pid)));`);
    requireProof(consume(result).ok);
    if (result.truth) return;
    if (i < 39) await pause();
  }
  throw new Error();
}
try {
  stage = "timeout-writer";
  const first = writer("prm_ci_inflight_first", "Timeout Fixture");
  await awaitLock("prm_ci_inflight_first");
  const closed = await psql(`\\set VERBOSITY sqlstate
BEGIN READ WRITE; SET LOCAL statement_timeout='250ms'; SET LOCAL lock_timeout='8s';
\\ir supabase/prm-activation/05-close.sql
COMMIT;`);
  requireProof(consume(closed).canceled);
  requireProof(consume(await first).ok);
  stage = "timeout-rollback-state";
  const rollback = await psql(`SELECT ${catalog("off")}
    AND pg_has_role('authenticator','prm_pat','MEMBER')
    AND has_schema_privilege('prm_pat','prm','USAGE')
    AND EXISTS (SELECT FROM prm.sales WHERE user_id='77777777-7777-4777-8777-777777777777' AND disabled IS FALSE)
    AND EXISTS (SELECT FROM prm.legacy_freeze_manifest)
    AND NOT EXISTS (SELECT FROM prm.legacy_freeze_manifest m LEFT JOIN pg_trigger t
      ON t.tgrelid=m.relation_oid AND t.tgname='prm_legacy_freeze_guard'
      WHERE t.oid IS NULL OR t.tgenabled IS DISTINCT FROM 'A');`);
  requireProof(consume(rollback).ok && rollback.truth);
  stage = "retention-writer";
  const second = writer("prm_ci_inflight_second", "Drain Fixture");
  await awaitLock("prm_ci_inflight_second");
  const retention = psql(
    "",
    ["-f", "supabase/prm-activation/runtime-retention-proof.psql"],
    "prm_ci_close",
  );
  stage = "closure-wait-observation";
  await awaitClosureWait();
  stage = "retention-result";
  requireProof(consume(await retention).ok);
  requireProof(consume(await second).ok);
  stage = "retained-inflight-rows";
  const final = await psql(
    `SELECT ${catalog("on")} AND NOT pg_has_role('authenticator','prm_pat','MEMBER')
      AND current_setting('default_transaction_read_only')='on'
      AND (SELECT count(*) FROM prm.contacts WHERE first_name='Fictional Inflight'
        AND last_name='Timeout Fixture' AND classification='friend')=1
      AND (SELECT count(*) FROM prm.contacts WHERE first_name='Fictional Inflight'
        AND last_name='Drain Fixture' AND classification='friend')=1;`,
  );
  requireProof(consume(final).ok && final.truth);
  process.stdout.write("PASS closure timeout rollback and drained retention\n");
} catch {
  console.error(
    `FAIL closure stage=${stage} SQLSTATE=${lastCode} retention-line=${lastLocation} operation=${lastOperation}`,
  );
  process.exitCode = 1;
} finally {
  const remaining = [...children];
  for (const job of remaining) job.stop();
  await Promise.all(remaining.map((job) => job.done));
}
