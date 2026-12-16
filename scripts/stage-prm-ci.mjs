#!/usr/bin/env node
// Stage reviewed PRM inputs only; this script never starts Supabase.
import { lstat, mkdir, readdir, readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

async function requireDirectory(path) {
  const stat = await lstat(path);
  if (!stat.isDirectory() || stat.isSymbolicLink()) {
    throw new Error(`Expected a directory without symlinks: ${path}`);
  }
}

async function sqlInputs(path) {
  await requireDirectory(path);
  const files = [];
  for (const name of (await readdir(path)).sort()) {
    const source = join(path, name);
    const stat = await lstat(source);
    if (stat.isSymbolicLink()) {
      throw new Error(`Symlinks are forbidden: ${source}`);
    }
    if (name.endsWith(".sql")) {
      if (!stat.isFile()) throw new Error(`Expected SQL file: ${source}`);
      files.push([name, await readFile(source)]);
    }
  }
  return files;
}

async function main() {
  // Check before any filesystem access, including creation of the target.
  if (process.env.CI !== "true" || process.env.GITHUB_ACTIONS !== "true") {
    throw new Error("Requires CI=true and GITHUB_ACTIONS=true");
  }
  const args = process.argv.slice(2);
  const targetName =
    args.length === 0
      ? ".supabase-prm-tests"
      : args[0]?.slice("--target=".length);
  if (
    args.length > 1 ||
    (args.length === 1 && !args[0].startsWith("--target=")) ||
    ![".supabase-prm-tests", ".supabase-e2e"].includes(targetName)
  )
    throw new Error("Target must be .supabase-prm-tests or .supabase-e2e");
  const repo = fileURLToPath(new URL("../", import.meta.url));
  const source = join(repo, "supabase");
  const target = join(repo, targetName);
  await requireDirectory(source);
  try {
    await lstat(target);
    throw new Error(`Refusing preexisting staging target: ${target}`);
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
  const configPath = join(source, "config.e2e.toml");
  const configStat = await lstat(configPath);
  if (!configStat.isFile() || configStat.isSymbolicLink()) {
    throw new Error("Expected a regular config.e2e.toml without symlinks");
  }
  const migrations = await sqlInputs(join(source, "prm-migrations"));
  const tests = await sqlInputs(join(source, "prm-tests"));
  const baselinePath = join(source, "prm-fixtures", "baseline.sql");
  const baselineStat = await lstat(baselinePath);
  if (!baselineStat.isFile() || baselineStat.isSymbolicLink())
    throw new Error("Expected synthetic CI baseline file");
  const baseline = await readFile(baselinePath);
  migrations.unshift(["00000000000000_ci_baseline.sql", baseline]);
  if (!migrations.length) throw new Error("No reviewed PRM migrations found");
  const contract = JSON.parse(
    await readFile(join(repo, "docs", "PRM-COLUMN-CONTRACT.json"), "utf8"),
  );
  const expected = Object.entries(contract.tables).flatMap(
    ([table, definition]) =>
      definition.columns.map((column) => {
        if (
          !/^[a-z_][a-z0-9_]*$/.test(table) ||
          !/^[a-z_][a-z0-9_]*$/.test(column.name) ||
          !/^[a-z ]+(\[\])?$/.test(column.sql_type)
        )
          throw new Error("Invalid contract identifier/type");
        const direct = ![
          "computed_warm_paths",
          "computed_pitch_resonance",
          "snapshot_generations",
          "snapshot_head",
          "snapshot_targets",
          "publication_authorizations",
          "pitch_atom_approval_events",
          "pitch_atom_requests",
          "dedupe_decisions",
          "dismissed_paths",
          "sales",
          "trusted_identities",
        ].includes(table);
        return {
          table_name: table,
          column_name: column.name,
          sql_type: column.sql_type,
          nullable: column.nullable,
          can_insert: direct && column.insert === "owner_only",
          can_update: direct && column.update === "owner_only",
        };
      }),
  );
  const data = JSON.stringify(expected);
  tests.push([
    "contract.test.sql",
    Buffer.from(`BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SET LOCAL search_path=pg_catalog,extensions;
SELECT no_plan();
CREATE TEMP TABLE expected_contract AS SELECT * FROM jsonb_to_recordset($prm_contract$${data}$prm_contract$::jsonb)
 AS c(table_name text,column_name text,sql_type text,nullable boolean,can_insert boolean,can_update boolean);
SELECT is((SELECT count(*) FROM information_schema.columns WHERE table_schema='prm' AND table_name IN (SELECT table_name FROM expected_contract)),
 (SELECT count(*) FROM expected_contract),'complete contract column inventory');
SELECT col_type_is('prm',table_name,column_name,sql_type,'contract type '||table_name||'.'||column_name) FROM expected_contract;
SELECT is((SELECT NOT a.attnotnull FROM pg_attribute a WHERE a.attrelid=('prm.'||e.table_name)::regclass AND a.attname=e.column_name),
 nullable,'contract nullability '||table_name||'.'||column_name) FROM expected_contract e;
SELECT is(has_column_privilege('authenticated','prm.'||table_name,column_name,'INSERT'),can_insert,
 'contract INSERT grant '||table_name||'.'||column_name) FROM expected_contract;
SELECT is(has_column_privilege('authenticated','prm.'||table_name,column_name,'UPDATE'),can_update,
 'contract UPDATE grant '||table_name||'.'||column_name) FROM expected_contract;
SELECT ok(NOT has_table_privilege('authenticated','prm.'||table_name,'DELETE'),'no direct DELETE '||table_name) FROM (SELECT DISTINCT table_name FROM expected_contract) t;
SELECT * FROM finish();
ROLLBACK;
`),
  ]);
  // The e2e SDK uses the repository's published synthetic signing key.
  let signingKeys;
  if (targetName === ".supabase-e2e") {
    const keyPath = join(source, "signing_keys.json");
    const keyStat = await lstat(keyPath);
    if (!keyStat.isFile() || keyStat.isSymbolicLink())
      throw new Error("Expected regular CI signing_keys.json without symlinks");
    signingKeys = await readFile(keyPath);
  }
  const original = await readFile(configPath, "utf8");
  let section = "";
  let sawProject = false;
  let sawSchemas = false;
  const lines = [];
  for (let line of original.split(/\r?\n/)) {
    const header = line.match(/^\s*\[([^\]]+)\]/);
    if (header) section = header[1];
    // Do not inherit Edge Function definitions or external template/key files.
    if (
      section.startsWith("functions.") ||
      section.startsWith("auth.email.template.") ||
      section === "db.seed" ||
      section === "db.migrations"
    )
      continue;
    if (/^\s*signing_keys_path\s*=/.test(line)) continue;
    if (header && section === "auth" && signingKeys !== undefined) {
      lines.push(line, 'signing_keys_path = "./signing_keys.json"');
      continue;
    }
    if (section === "" && /^\s*project_id\s*=/.test(line)) {
      line = 'project_id = "sovereign-prm-ci"';
      sawProject = true;
    }
    if (section === "api" && /^\s*schemas\s*=/.test(line)) {
      const match = line.match(/^\s*schemas\s*=\s*(\[[^\]]*\])\s*(?:#.*)?$/);
      if (!match) throw new Error("Expected a single-line API schema array");
      const schemas = JSON.parse(match[1]);
      if (!schemas.includes("prm")) schemas.push("prm");
      line = `schemas = ${JSON.stringify(schemas)}`;
      sawSchemas = true;
    }
    if (section === "db" && /^\s*major_version\s*=/.test(line))
      line = "major_version = 17";
    // The top-level switch denies new accounts. The email switch enables
    // the provider itself: disabling it also rejects existing-user login.
    if (section === "auth" && /^\s*enable_signup\s*=/.test(line))
      line = "enable_signup = false";
    if (section === "auth.email" && /^\s*enable_signup\s*=/.test(line))
      line = "enable_signup = true";
    if (section === "auth.sms" && /^\s*enable_signup\s*=/.test(line))
      line = "enable_signup = false";
    lines.push(line);
  }
  if (!sawProject || !sawSchemas)
    throw new Error("Missing required config fields");
  const config = `${lines.join("\n").trimEnd()}\n\n[db.seed]\nenabled = false\n\n[db.migrations]\nschema_paths = []\n`;
  // All inputs are validated and read before the first write. Exclusive creation
  // refuses existing targets, including symlinks; failures leave evidence intact.
  await mkdir(target);
  const staged = join(target, "supabase");
  await mkdir(staged);
  await writeFile(join(staged, "config.toml"), config, { flag: "wx" });
  if (signingKeys !== undefined)
    await writeFile(join(staged, "signing_keys.json"), signingKeys, {
      flag: "wx",
    });
  for (const [folder, files] of [
    ["migrations", migrations],
    ["tests", tests],
  ]) {
    const destination = join(staged, folder);
    await mkdir(destination);
    for (const [name, contents] of files) {
      await writeFile(join(destination, name), contents, { flag: "wx" });
    }
  }
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
