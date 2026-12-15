if (process.env.CI !== "true" || process.env.GITHUB_ACTIONS !== "true") {
  console.error("FAIL runtime API proof");
  process.exit(1);
}
const phase = process.argv[2];
if (process.argv.length !== 3 || !["before", "after"].includes(phase)) {
  console.error("FAIL runtime API proof");
  process.exit(1);
}
try {
  const { readFileSync, writeFileSync } = await import("node:fs");
  const { join, isAbsolute } = await import("node:path");
  const { execFileSync } = await import("node:child_process");
  const temp = process.env.RUNNER_TEMP;
  if (!temp || !isAbsolute(temp)) throw new Error();
  const { userId, accessToken, anonKey } = JSON.parse(
    readFileSync(join(temp, "prm-auth-session.json"), "utf8"),
  );
  const uuid = (value) =>
    typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
      value,
    );
  if (
    !uuid(userId) ||
    ![accessToken, anonKey].every(
      (value) => typeof value === "string" && value.length > 0,
    )
  )
    throw new Error();
  const sql = (input) =>
    execFileSync(
      "psql",
      [
        "-X",
        "postgresql://postgres:postgres@127.0.0.1:54342/postgres",
        "-v",
        "ON_ERROR_STOP=1",
        "-qAt",
      ],
      {
        input,
        timeout: 20000,
        stdio: ["pipe", "pipe", "pipe"],
        encoding: "utf8",
      },
    ).trim();
  const request = async (
    path,
    method,
    expected,
    body,
    profile = "prm",
    token = accessToken,
  ) => {
    const response = await fetch(`http://127.0.0.1:54341/rest/v1/${path}`, {
      method,
      redirect: "error",
      signal: AbortSignal.timeout(20000),
      headers: {
        apikey: anonKey,
        Authorization: `Bearer ${token}`,
        "Accept-Profile": profile,
        "Content-Profile": profile,
        Prefer: "return=representation",
        "Content-Type": "application/json",
      },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    if (!expected.includes(response.status)) throw new Error();
    return response;
  };
  const filter = "contacts?first_name=eq.Fictional%20API";
  const contacts = [
    {
      first_name: "Fictional API",
      last_name: "Friend",
      classification: "friend",
    },
    {
      first_name: "Fictional API",
      last_name: "Professional",
      classification: "professional",
    },
  ];
  const recordId = (value) =>
    uuid(value) ||
    (Number.isSafeInteger(value) && value >= 0) ||
    (typeof value === "string" && /^[0-9]+$/.test(value));
  const proofPath = join(temp, "prm-runtime-api-proof.json");
  if (phase === "before") {
    sql(`BEGIN READ WRITE; SET LOCAL statement_timeout = '15s'; SET LOCAL lock_timeout = '5s';
INSERT INTO prm.trusted_identities(user_id, capability) VALUES ('${userId}', 'pat');
INSERT INTO prm.sales(user_id, first_name, last_name, email, disabled)
VALUES ('${userId}', 'API', 'Fixture', 'api-fixture@prm.invalid', false); COMMIT;`);
    await request("contacts", "POST", [201], contacts);
    await request(filter, "PATCH", [200], {
      background: "Fictional API persisted edit",
    });
    const rows = await (await request(filter, "GET", [200])).json();
    if (
      !Array.isArray(rows) ||
      rows.length !== 2 ||
      rows.some(
        (row) =>
          !recordId(row.id) ||
          row.background !== "Fictional API persisted edit",
      ) ||
      new Set(rows.map((row) => row.id)).size !== 2 ||
      rows
        .map((row) => row.classification)
        .sort()
        .join(",") !== "friend,professional"
    )
      throw new Error();
    writeFileSync(
      proofPath,
      JSON.stringify({ count: rows.length, ids: rows.map((row) => row.id) }),
      { mode: 0o600, flag: "wx" },
    );
    for (const path of ["prm_runtime_legacy", "prm_runtime_view"]) {
      await request(path, "POST", [401, 403], {}, "public");
      await request(path, "PATCH", [401, 403], {}, "public");
    }
    await request("rpc/prm_runtime_writer", "POST", [401, 403], {}, "public");
    await request("contacts", "GET", [401, 403], undefined, "prm", anonKey);
    await request("contacts", "POST", [401, 403], contacts, "prm", anonKey);
  } else {
    await request("contacts", "GET", [401, 403]);
    await request("contacts", "POST", [401, 403], contacts);
    const proof = JSON.parse(readFileSync(proofPath, "utf8"));
    if (
      proof.count !== 2 ||
      !Array.isArray(proof.ids) ||
      proof.ids.length !== 2 ||
      !proof.ids.every(recordId) ||
      new Set(proof.ids).size !== 2
    )
      throw new Error();
    const result =
      sql(`BEGIN READ ONLY; SET LOCAL statement_timeout = '15s'; SET LOCAL lock_timeout = '5s';
SELECT (SELECT count(*) = 2 AND count(DISTINCT classification) = 2
AND bool_and(classification IN ('friend', 'professional'))
AND bool_and(id IN ('${proof.ids[0]}', '${proof.ids[1]}')) FROM prm.contacts
WHERE first_name = 'Fictional API' AND background = 'Fictional API persisted edit')
AND EXISTS (SELECT 1 FROM prm.sales WHERE user_id = '${userId}' AND disabled IS TRUE)
AND EXISTS (SELECT 1 FROM auth.users WHERE id = '${userId}'); COMMIT;`);
    if (result !== "t") throw new Error();
  }
  process.stdout.write(`PASS ${phase}\n`);
} catch {
  console.error("FAIL runtime API proof");
  process.exitCode = 1;
}
