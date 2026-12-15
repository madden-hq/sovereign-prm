if (process.env.CI !== "true" || process.env.GITHUB_ACTIONS !== "true") {
  console.error("FAIL runtime API proof");
  process.exit(1);
}
const phase = process.argv[2];
if (process.argv.length !== 3 || !["before", "after"].includes(phase)) {
  console.error("FAIL runtime API proof");
  process.exit(1);
}
let stage = "setup";
let status = 0;
let code = "none";
let requestNumber = 0;
try {
  const { readFileSync, writeFileSync } = await import("node:fs");
  const { randomBytes } = await import("node:crypto");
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
    stage = `rest-${++requestNumber}-${method}`;
    status = 0;
    code = "none";
    const response = await fetch(`http://127.0.0.1:54341/rest/v1/${path}`, {
      method,
      redirect: "error",
      signal: AbortSignal.timeout(10000),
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
    status = response.status;
    if (!expected.includes(response.status)) {
      const result = await response
        .clone()
        .json()
        .catch(() => null);
      if (
        typeof result?.code === "string" &&
        /^[A-Z0-9_]{1,32}$/.test(result.code)
      )
        code = result.code;
      throw new Error();
    }
    return response;
  };
  const { SERVICE_ROLE_KEY: serviceKey } = JSON.parse(
    readFileSync(join(temp, "prm-status.json"), "utf8"),
  );
  if (
    typeof serviceKey !== "string" ||
    !/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(serviceKey) ||
    JSON.parse(
      Buffer.from(serviceKey.split(".")[1], "base64url").toString("utf8"),
    ).role !== "service_role"
  )
    throw new Error();
  const unrelatedPath = join(temp, "prm-unrelated-auth-session.json");
  let unrelated;
  if (phase === "before") {
    const password = randomBytes(32).toString("base64url");
    const auth = async (path, body, key) => {
      stage =
        path === "admin/users"
          ? "unrelated-create"
          : path === "token?grant_type=password"
            ? "unrelated-login"
            : "unrelated-refresh";
      status = 0;
      code = "none";
      const response = await fetch(`http://127.0.0.1:54341/auth/v1/${path}`, {
        method: "POST",
        redirect: "error",
        signal: AbortSignal.timeout(10000),
        headers: {
          apikey: key,
          Authorization: `Bearer ${key}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(body),
      });
      status = response.status;
      if (!response.ok) throw new Error();
      return response.json();
    };
    const created = await auth(
      "admin/users",
      {
        email: "fictional-unrelated@prm.invalid",
        password,
        email_confirm: true,
        role: "prm_pat",
      },
      serviceKey,
    );
    if (
      !uuid(created.id) ||
      created.id === userId ||
      created.role !== "prm_pat"
    )
      throw new Error();
    const validate = (session) => {
      if (
        session.user?.id !== created.id ||
        session.user?.role !== "prm_pat" ||
        typeof session.access_token !== "string" ||
        session.access_token.split(".").length !== 3
      )
        throw new Error();
      const claims = JSON.parse(
        Buffer.from(session.access_token.split(".")[1], "base64url").toString(
          "utf8",
        ),
      );
      if (claims.sub !== created.id || claims.role !== "prm_pat")
        throw new Error();
    };
    const login = await auth(
      "token?grant_type=password",
      {
        email: "fictional-unrelated@prm.invalid",
        password,
      },
      anonKey,
    );
    validate(login);
    if (typeof login.refresh_token !== "string" || !login.refresh_token)
      throw new Error();
    const refreshed = await auth(
      "token?grant_type=refresh_token",
      {
        refresh_token: login.refresh_token,
      },
      anonKey,
    );
    validate(refreshed);
    unrelated = { userId: created.id, accessToken: refreshed.access_token };
    writeFileSync(unrelatedPath, JSON.stringify(unrelated), {
      mode: 0o600,
      flag: "wx",
    });
  } else {
    unrelated = JSON.parse(readFileSync(unrelatedPath, "utf8"));
  }
  if (
    !uuid(unrelated.userId) ||
    unrelated.userId === userId ||
    typeof unrelated.accessToken !== "string" ||
    !unrelated.accessToken
  )
    throw new Error();
  const negative = async (path, method, body) => {
    const response = await request(
      path,
      method,
      [200, 400, 401, 403],
      body,
      "prm",
      unrelated.accessToken,
    );
    if ([401, 403].includes(response.status)) return;
    const result = await response.json();
    if (method === "POST") {
      if (
        response.status === 400 &&
        result.code === "P0001" &&
        result.message === "Unauthorized CRM guard invocation"
      )
        return;
    } else if (
      response.status === 200 &&
      Array.isArray(result) &&
      result.length === 0
    )
      return;
    throw new Error();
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
    stage = "seed-pat";
    sql(`BEGIN READ WRITE; SET LOCAL statement_timeout = '15s'; SET LOCAL lock_timeout = '5s';
-- Hand the sole fictional SQL Pat capability to the real Auth fixture.
-- Fail closed unless the untouched expected predecessor is the only Pat.
DO $handoff$
DECLARE changed integer;
BEGIN
  IF (SELECT count(*) FROM prm.trusted_identities WHERE capability = 'pat') <> 1 THEN
    RAISE EXCEPTION 'Expected sole SQL Pat fixture';
  END IF;
  UPDATE prm.trusted_identities SET user_id = '${userId}'
  WHERE user_id = '77777777-7777-4777-8777-777777777777' AND capability = 'pat';
  GET DIAGNOSTICS changed = ROW_COUNT;
  IF changed <> 1 THEN RAISE EXCEPTION 'Expected exact SQL Pat handoff'; END IF;
END;
$handoff$;
INSERT INTO prm.sales(user_id, first_name, last_name, email, disabled)
VALUES ('${userId}', 'API', 'Fixture', 'api-fixture@prm.invalid', false); COMMIT;`);
    await request("contacts", "POST", [201], contacts);
    await request(filter, "PATCH", [200], {
      background: "Fictional API persisted edit",
    });
    const rows = await (await request(filter, "GET", [200])).json();
    stage = "verify-pat-rows";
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
    stage = "retained-pat-rows";
    const result =
      sql(`BEGIN READ ONLY; SET LOCAL statement_timeout = '15s'; SET LOCAL lock_timeout = '5s';
SELECT (SELECT count(*) = 2 AND count(DISTINCT classification) = 2
AND bool_and(classification IN ('friend', 'professional'))
AND bool_and(id IN ('${proof.ids[0]}', '${proof.ids[1]}')) FROM prm.contacts
WHERE first_name = 'Fictional API' AND background = 'Fictional API persisted edit')
AND EXISTS (SELECT 1 FROM prm.sales WHERE user_id = '${userId}' AND disabled IS TRUE)
AND EXISTS (SELECT 1 FROM auth.users WHERE id = '${userId}')
AND EXISTS (SELECT 1 FROM prm.trusted_identities WHERE user_id = '${userId}' AND capability = 'pat'); COMMIT;`);
    if (result !== "t") throw new Error();
  }
  const savedProof = JSON.parse(readFileSync(proofPath, "utf8"));
  if (
    savedProof.count !== 2 ||
    !Array.isArray(savedProof.ids) ||
    savedProof.ids.length !== 2 ||
    !savedProof.ids.every(recordId) ||
    new Set(savedProof.ids).size !== 2
  )
    throw new Error();
  await negative("contacts", "POST", {
    first_name: "Fictional unrelated",
    last_name: "Fixture",
    classification: "friend",
  });
  for (const id of savedProof.ids) {
    await negative(`contacts?id=eq.${encodeURIComponent(id)}`, "PATCH", {
      background: "Fictional unrelated mutation",
    });
  }
  await negative("contacts", "GET");
  stage = "unchanged-unrelated";
  const unchanged =
    sql(`BEGIN READ ONLY; SET LOCAL statement_timeout = '15s'; SET LOCAL lock_timeout = '5s';
SELECT NOT EXISTS (SELECT 1 FROM prm.trusted_identities WHERE user_id = '${unrelated.userId}')
AND NOT EXISTS (SELECT 1 FROM prm.sales WHERE user_id = '${unrelated.userId}')
AND NOT EXISTS (SELECT 1 FROM prm.contacts WHERE first_name = 'Fictional unrelated')
AND (SELECT count(*) = 2 AND bool_and(first_name = 'Fictional API'
AND background = 'Fictional API persisted edit')
AND count(DISTINCT classification) = 2
AND bool_and(classification IN ('friend', 'professional'))
FROM prm.contacts WHERE id IN ('${savedProof.ids[0]}', '${savedProof.ids[1]}')); COMMIT;`);
  if (unchanged !== "t") throw new Error();
  const telemetryRequest = (path, method, expected, body) =>
    request(path, method, expected, body, "telemetry", serviceKey);
  const verifyTelemetry = async () => {
    const rows = await (
      await telemetryRequest("prm_runtime_legacy?order=id", "GET", [200])
    ).json();
    if (
      !Array.isArray(rows) ||
      rows.length !== 1 ||
      rows[0]?.id !== 1 ||
      rows[0]?.value !== "synthetic telemetry" ||
      Object.keys(rows[0]).length !== 2
    )
      throw new Error();
  };
  await verifyTelemetry();
  for (const [path, method, body] of [
    ["prm_runtime_legacy", "POST", { id: 2, value: "fictional changed" }],
    ["prm_runtime_legacy?id=eq.1", "PATCH", { value: "fictional changed" }],
    ["prm_runtime_legacy?id=eq.1", "DELETE", undefined],
  ]) {
    const result = await (
      await telemetryRequest(path, method, [405], body)
    ).json();
    if (
      result.code !== "25006" ||
      result.message !== "SYSA-680 legacy writes frozen"
    )
      throw new Error();
  }
  await verifyTelemetry();
  process.stdout.write(`PASS telemetry REST ${phase}\n`);
  process.stdout.write(`PASS ${phase}\n`);
} catch {
  console.error(
    `FAIL runtime API proof stage=${stage} HTTP=${status} code=${code}`,
  );
  process.exitCode = 1;
}
