if (process.env.CI !== "true" || process.env.GITHUB_ACTIONS !== "true") {
  console.error("FAIL");
  process.exit(1);
}
const { spawn } = await import("node:child_process");
const { fileURLToPath } = await import("node:url");
const cwd = fileURLToPath(new URL("../", import.meta.url));
const deadline = Date.now() + 55000;
const children = new Set();
const requireProof = (value) => {
  if (!value) throw new Error();
};
const pause = () => new Promise((resolve) => setTimeout(resolve, 50));
function psql(sql, args = []) {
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
      resolve({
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
const writer = () =>
  psql(`SET application_name='prm_ci_inflight'; BEGIN READ WRITE;
  LOCK TABLE prm.contacts IN ROW EXCLUSIVE MODE; SELECT pg_sleep(2); COMMIT;`);
async function awaitLock() {
  for (let i = 0; i < 20; i++) {
    const result = await psql(`SELECT EXISTS (SELECT FROM pg_locks l
      JOIN pg_stat_activity a ON a.pid=l.pid WHERE a.application_name='prm_ci_inflight'
      AND l.relation='prm.contacts'::regclass AND l.mode='RowExclusiveLock' AND l.granted);`);
    requireProof(result.ok);
    if (result.truth) return;
    if (i < 19) await pause();
  }
  throw new Error();
}
try {
  const first = writer();
  await awaitLock();
  const closed = await psql(`\\set VERBOSITY sqlstate
BEGIN READ WRITE; SET LOCAL statement_timeout='250ms'; SET LOCAL lock_timeout='8s';
\\ir supabase/prm-activation/05-close.sql
COMMIT;`);
  requireProof(closed.canceled);
  requireProof((await first).ok);
  const rollback = await psql(`SELECT ${catalog("off")}
    AND pg_has_role('authenticator','prm_pat','MEMBER')
    AND has_schema_privilege('prm_pat','prm','USAGE')
    AND EXISTS (SELECT FROM prm.sales WHERE user_id='77777777-7777-4777-8777-777777777777' AND disabled IS FALSE)
    AND EXISTS (SELECT FROM prm.legacy_freeze_manifest)
    AND NOT EXISTS (SELECT FROM prm.legacy_freeze_manifest m LEFT JOIN pg_trigger t
      ON t.tgrelid=m.relation_oid AND t.tgname='prm_legacy_freeze_guard'
      WHERE t.oid IS NULL OR t.tgenabled IS DISTINCT FROM 'A');`);
  requireProof(rollback.ok && rollback.truth);
  const second = writer();
  await awaitLock();
  const start = performance.now();
  const retained = await psql("", [
    "-f",
    "supabase/prm-activation/runtime-retention-proof.psql",
  ]);
  requireProof(retained.ok && performance.now() - start >= 500);
  requireProof((await second).ok);
  const final = await psql(
    `SELECT ${catalog("on")} AND NOT pg_has_role('authenticator','prm_pat','MEMBER');`,
  );
  requireProof(final.ok && final.truth);
  process.stdout.write("PASS closure timeout rollback and drained retention\n");
} catch {
  console.error("FAIL");
  process.exitCode = 1;
} finally {
  const remaining = [...children];
  for (const job of remaining) job.stop();
  await Promise.all(remaining.map((job) => job.done));
}
