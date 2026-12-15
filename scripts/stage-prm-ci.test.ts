import {
  mkdtempSync,
  mkdirSync,
  writeFileSync,
  readFileSync,
  existsSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { spawnSync } from "node:child_process";
import { describe, expect, it } from "vitest";

const source = readFileSync(resolve("scripts/stage-prm-ci.mjs"), "utf8");
const fixture = () => {
  const root = mkdtempSync(join(tmpdir(), "prm-stage-test-"));
  mkdirSync(join(root, "scripts"));
  mkdirSync(join(root, "docs"));
  writeFileSync(
    join(root, "docs", "PRM-COLUMN-CONTRACT.json"),
    JSON.stringify({
      tables: {
        synthetic: {
          columns: [
            {
              name: "id",
              sql_type: "bigint",
              nullable: false,
              insert: "generated",
              update: "immutable",
            },
          ],
        },
      },
    }),
  );
  for (const dir of [
    "prm-migrations",
    "prm-tests",
    "prm-fixtures",
    "migrations",
    "schemas",
    "functions",
  ]) {
    mkdirSync(join(root, "supabase", dir), { recursive: true });
  }
  writeFileSync(join(root, "scripts", "stage-prm-ci.mjs"), source);
  writeFileSync(
    join(root, "supabase", "config.e2e.toml"),
    `project_id = "fixture"
[api]
schemas = ["public", "storage", "graphql_public"]
[db]
major_version = 15
[auth]
enable_signup = true
[db.seed]
enabled = true
[db.migrations]
schema_paths = ["./schemas/*.sql"]
[functions.unsafe]
verify_jwt = false
`,
  );
  writeFileSync(
    join(root, "supabase", "prm-migrations", "001_prm.sql"),
    "CREATE SCHEMA prm;",
  );
  writeFileSync(
    join(root, "supabase", "prm-tests", "authorization.test.sql"),
    "-- synthetic test",
  );
  writeFileSync(
    join(root, "supabase", "prm-fixtures", "baseline.sql"),
    "-- synthetic baseline",
  );
  writeFileSync(
    join(root, "supabase", "migrations", "inherited.sql"),
    "-- MUST NOT COPY",
  );
  writeFileSync(join(root, "supabase", "seed.sql"), "-- MUST NOT COPY");
  return root;
};
const run = (root: string, hosted: boolean) =>
  spawnSync(process.execPath, [join(root, "scripts", "stage-prm-ci.mjs")], {
    cwd: root,
    encoding: "utf8",
    env: {
      ...process.env,
      CI: hosted ? "true" : "false",
      GITHUB_ACTIONS: hosted ? "true" : "false",
    },
  });
describe("isolated PRM CI staging", () => {
  it("refuses outside hosted CI before creating anything", () => {
    const root = fixture();
    expect(run(root, false).status).not.toBe(0);
    expect(existsSync(join(root, ".supabase-prm-tests"))).toBe(false);
  });
  it("copies only explicit PRM inputs and a synthetic CI baseline", () => {
    const root = fixture();
    const result = run(root, true);
    expect(result.stderr).toBe("");
    expect(result.status).toBe(0);
    const target = join(root, ".supabase-prm-tests", "supabase");
    expect(existsSync(join(target, "migrations", "001_prm.sql"))).toBe(true);
    expect(
      existsSync(join(target, "migrations", "00000000000000_ci_baseline.sql")),
    ).toBe(true);
    expect(existsSync(join(target, "migrations", "inherited.sql"))).toBe(false);
    expect(existsSync(join(target, "seed.sql"))).toBe(false);
    expect(existsSync(join(target, "functions"))).toBe(false);
    const config = readFileSync(join(target, "config.toml"), "utf8");
    expect(config).toContain('"prm"');
    expect(config).toContain("major_version = 17");
    expect(config).toContain("enable_signup = false");
    expect(config).toContain("schema_paths = []");
    expect(config).not.toContain("functions.unsafe");
    expect(run(root, true).status).not.toBe(0);
  });
});
