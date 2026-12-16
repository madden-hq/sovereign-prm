import { createHash } from "node:crypto";
import {
  mkdtempSync,
  mkdirSync,
  writeFileSync,
  readFileSync,
  existsSync,
  symlinkSync,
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
[auth.email]
enable_signup = false
[auth.sms]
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
const run = (root: string, hosted: boolean, args: string[] = []) =>
  spawnSync(
    process.execPath,
    [join(root, "scripts", "stage-prm-ci.mjs"), ...args],
    {
      cwd: root,
      encoding: "utf8",
      env: {
        ...process.env,
        CI: hosted ? "true" : "false",
        GITHUB_ACTIONS: hosted ? "true" : "false",
      },
    },
  );
describe("isolated PRM CI staging", () => {
  it.each([".supabase-prm-tests", ".supabase-e2e"])(
    "stages explicit target %s and refuses reuse",
    (name) => {
      const root = fixture();
      writeFileSync(join(root, "supabase", "signing_keys.json"), '{"keys":[]}');
      expect(run(root, true, [`--target=${name}`]).status).toBe(0);
      const target = join(root, name, "supabase");
      expect(existsSync(join(target, "migrations", "001_prm.sql"))).toBe(true);
      expect(existsSync(join(target, "signing_keys.json"))).toBe(
        name === ".supabase-e2e",
      );
      expect(
        readFileSync(join(target, "config.toml"), "utf8").includes(
          'signing_keys_path = "./signing_keys.json"',
        ),
      ).toBe(name === ".supabase-e2e");
      expect(run(root, true, [`--target=${name}`]).status).not.toBe(0);
    },
  );
  it.each(["../escape", ".supabase-e2e/../escape", "/tmp/escape", "other", ""])(
    "denies arbitrary target %s",
    (name) => {
      const root = fixture();
      expect(run(root, true, [`--target=${name}`]).status).not.toBe(0);
      expect(existsSync(join(root, ".supabase-e2e"))).toBe(false);
      expect(existsSync(join(root, ".supabase-prm-tests"))).toBe(false);
      expect(existsSync(join(root, "escape"))).toBe(false);
    },
  );
  it.each([".supabase-prm-tests", ".supabase-e2e"])(
    "refuses a symlink target %s",
    (name) => {
      const root = fixture();
      symlinkSync(join(root, "supabase"), join(root, name));
      expect(run(root, true, [`--target=${name}`]).status).not.toBe(0);
      expect(existsSync(join(root, "supabase", "supabase"))).toBe(false);
    },
  );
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
    expect(config).toMatch(/\[auth\]\s+enable_signup = false/);
    expect(config).toMatch(/\[auth.email\]\s+enable_signup = true/);
    expect(config).toMatch(/\[auth.sms\]\s+enable_signup = false/);
    expect(config).toContain("schema_paths = []");
    expect(config).not.toContain("functions.unsafe");
    expect(run(root, true).status).not.toBe(0);
  });
});

describe("Phase 3 canonical fixtures", () => {
  it.each([
    [
      "atom",
      "a3da0664bd72a850174399cc6b9b7c19225042b9dc52855c8eb4ca2b916ee332",
    ],
    [
      "request",
      "5ecdd171c6a4edc2bbb1b8e7b39604b6da14a65316a6ce57638325252ee5c776",
    ],
  ])("matches the database digest for %s", (name, expected) => {
    const bytes = readFileSync(
      resolve("supabase/prm-fixtures/phase3", name + ".jcs"),
      "utf8",
    );
    const value = JSON.parse(bytes);
    const canonical = JSON.stringify(value, (_, item) =>
      item && typeof item === "object" && !Array.isArray(item)
        ? Object.fromEntries(
            Object.keys(item)
              .sort()
              .map((key) => [key, item[key]]),
          )
        : item,
    );
    expect(canonical).toBe(bytes);
    expect(createHash("sha256").update(canonical).digest("hex")).toBe(expected);
    if (name === "request")
      expect(value.manifest.targets[0].target_contact_id).toBe(
        "9007199254740993",
      );
  });
});
