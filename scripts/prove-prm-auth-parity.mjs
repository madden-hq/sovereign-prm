import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { isAbsolute, join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

// Hosted synthetic CI proof only. Never run against a deployed Auth database.
const sql = `
BEGIN READ ONLY;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '2s';
WITH definitions AS (
 SELECT 'schema' AS kind, n.nspname AS name, n.oid AS id,
 jsonb_build_array(n.nspname,n.nspowner,n.nspacl) AS value
 FROM pg_catalog.pg_namespace n WHERE n.nspname='auth'
 UNION ALL
 SELECT 'relation',c.relname,c.oid,
 jsonb_build_array(c.relname,c.relkind,c.relowner,c.relacl,c.relrowsecurity,c.relforcerowsecurity,c.reloptions,c.relpersistence,c.relreplident,c.reltablespace,c.relam,c.relispartition,pg_catalog.pg_get_expr(c.relpartbound,c.oid))
 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='auth'
 UNION ALL
 SELECT 'view',c.relname,c.oid,jsonb_build_array(c.relname,pg_catalog.pg_get_viewdef(c.oid))
 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname='auth' AND c.relkind IN ('v','m')
 UNION ALL
 SELECT 'rule',c.relname || '.' || r.rulename,r.oid,
 jsonb_build_array(c.relname,r.rulename,pg_catalog.pg_get_ruledef(r.oid),r.ev_enabled)
 FROM pg_catalog.pg_rewrite r JOIN pg_catalog.pg_class c ON c.oid=r.ev_class
 JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='auth'
 UNION ALL
 SELECT 'type',t.typname,t.oid,
 jsonb_build_array(t.typname,t.typtype,t.typowner,t.typacl,t.typbasetype,t.typtypmod,t.typnotnull,t.typdefault,t.typcollation)
 FROM pg_catalog.pg_type t JOIN pg_catalog.pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='auth'
 UNION ALL
 SELECT 'enum',t.typname || '.' || e.enumlabel,e.oid,
 jsonb_build_array(t.typname,e.enumlabel,e.enumsortorder)
 FROM pg_catalog.pg_enum e JOIN pg_catalog.pg_type t ON t.oid=e.enumtypid
 JOIN pg_catalog.pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='auth'
 UNION ALL
 SELECT 'default_acl',d.defaclrole::text || '.' || d.defaclnamespace::text || '.' || d.defaclobjtype::text,d.oid,to_jsonb(d)
 FROM pg_catalog.pg_default_acl d LEFT JOIN pg_catalog.pg_namespace n ON n.oid=d.defaclnamespace
 WHERE n.nspname='auth' OR d.defaclnamespace=0
 UNION ALL
 SELECT 'column',c.relname || '.' || a.attname,a.attnum::oid,
 jsonb_build_array(c.relname,a.attname,a.atttypid,a.atttypmod,a.attnotnull,a.attidentity,a.attgenerated,a.attacl,pg_catalog.pg_get_expr(d.adbin,d.adrelid))
 FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid=a.attrelid
 JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
 LEFT JOIN pg_catalog.pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum
 WHERE n.nspname='auth' AND a.attnum>0 AND NOT a.attisdropped
 UNION ALL
 SELECT 'constraint',c.relname || '.' || x.conname,x.oid,
 jsonb_build_array(c.relname,x.conname,pg_catalog.pg_get_constraintdef(x.oid))
 FROM pg_catalog.pg_constraint x JOIN pg_catalog.pg_namespace n ON n.oid=x.connamespace
 LEFT JOIN pg_catalog.pg_class c ON c.oid=x.conrelid WHERE n.nspname='auth'
 UNION ALL
 SELECT 'index',c.relname,c.oid,jsonb_build_array(c.relname,pg_catalog.pg_get_indexdef(c.oid))
 FROM pg_catalog.pg_index x JOIN pg_catalog.pg_class c ON c.oid=x.indexrelid
 JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='auth'
 UNION ALL
 SELECT 'trigger',c.relname || '.' || t.tgname,t.oid,
 jsonb_build_array(c.relname,t.tgname,pg_catalog.pg_get_triggerdef(t.oid),t.tgenabled,t.tgisinternal)
 FROM pg_catalog.pg_trigger t JOIN pg_catalog.pg_class c ON c.oid=t.tgrelid
 JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='auth'
 UNION ALL
 SELECT 'function',p.proname,p.oid,
 jsonb_build_array(p.proname,p.prokind,pg_catalog.pg_get_functiondef(p.oid),p.proacl,p.proowner)
 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='auth' AND p.prokind IN ('f','p')
 UNION ALL
 SELECT 'policy',c.relname || '.' || p.polname,p.oid,
 jsonb_build_array(c.relname,p.polname,pg_catalog.pg_get_expr(p.polqual,p.polrelid),pg_catalog.pg_get_expr(p.polwithcheck,p.polrelid),p.polroles,p.polcmd,p.polpermissive)
 FROM pg_catalog.pg_policy p JOIN pg_catalog.pg_class c ON c.oid=p.polrelid
 JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='auth'
)
SELECT jsonb_build_object(
 'roles',(SELECT md5(COALESCE(jsonb_agg(to_jsonb(r) ORDER BY rolname)::text,'[]')) FROM pg_catalog.pg_roles r WHERE rolname <> 'prm_pat'),
 'memberships',(SELECT md5(COALESCE(jsonb_agg(to_jsonb(m) ORDER BY m.roleid,m.member,m.grantor)::text,'[]')) FROM pg_catalog.pg_auth_members m WHERE NOT (m.roleid=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='prm_pat') AND m.member=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='authenticator'))),
 'runtimeMembership',(SELECT CASE WHEN count(*)=0 THEN 'closed' WHEN count(*)=1 AND bool_and(NOT m.admin_option AND NOT m.inherit_option AND m.set_option) THEN 'active' ELSE 'invalid' END FROM pg_catalog.pg_auth_members m WHERE m.roleid=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='prm_pat') AND m.member=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='authenticator')),
 'definitions',(SELECT md5(COALESCE(jsonb_agg(value ORDER BY kind,name,id)::text,'[]')) FROM definitions),
 'users',(SELECT COALESCE(jsonb_object_agg(u.id::text,md5(to_jsonb(u)::text)),'{}'::jsonb) FROM auth.users u),
 'identities',(SELECT COALESCE(jsonb_object_agg(i.id::text,jsonb_build_object('userId',i.user_id,'hash',md5(to_jsonb(i)::text))),'{}'::jsonb) FROM auth.identities i)
);
COMMIT;
`;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const digest = /^[0-9a-f]{32}$/;
const object = (v) => v !== null && typeof v === "object" && !Array.isArray(v);
const keys = (v, expected) =>
  object(v) && Object.keys(v).sort().join() === [...expected].sort().join();
function requireProof(condition) {
  if (!condition) throw new Error("parity");
}
function validate(state) {
  requireProof(
    keys(state, [
      "roles",
      "memberships",
      "runtimeMembership",
      "definitions",
      "users",
      "identities",
    ]),
  );
  requireProof(
    typeof state.memberships === "string" && digest.test(state.memberships),
  );
  requireProof(
    typeof state.runtimeMembership === "string" &&
      ["active", "closed"].includes(state.runtimeMembership),
  );
  requireProof(typeof state.roles === "string" && digest.test(state.roles));
  requireProof(
    typeof state.definitions === "string" && digest.test(state.definitions),
  );
  requireProof(object(state.users) && object(state.identities));
  for (const [id, hash] of Object.entries(state.users)) {
    requireProof(
      uuid.test(id) && typeof hash === "string" && digest.test(hash),
    );
  }
  for (const [id, identity] of Object.entries(state.identities)) {
    requireProof(uuid.test(id) && keys(identity, ["userId", "hash"]));
    requireProof(
      typeof identity.userId === "string" && uuid.test(identity.userId),
    );
    requireProof(Object.hasOwn(state.users, identity.userId));
    requireProof(
      typeof identity.hash === "string" && digest.test(identity.hash),
    );
  }
}
try {
  const [stage, ...extra] = process.argv.slice(2);
  requireProof(
    process.env.CI === "true" && process.env.GITHUB_ACTIONS === "true",
  );
  requireProof(
    extra.length === 0 &&
      ["before", "after-auth", "after-close"].includes(stage),
  );
  const temp = process.env.RUNNER_TEMP;
  requireProof(typeof temp === "string" && isAbsolute(temp));
  const baselinePath = join(temp, "prm-auth-parity.json");
  const current = JSON.parse(
    execFileSync(
      "psql",
      [
        "-X",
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
        "-c",
        sql,
      ],
      {
        cwd: dirname(dirname(fileURLToPath(import.meta.url))),
        env: {
          PATH: process.env.PATH,
          PGPASSWORD: "postgres",
          PGCONNECT_TIMEOUT: "10",
          LC_ALL: "C",
        },
        timeout: 15000,
        maxBuffer: 1024 * 1024,
        encoding: "utf8",
        stdio: ["ignore", "pipe", "pipe"],
      },
    ),
  );
  validate(current);
  requireProof(
    current.runtimeMembership ===
      (stage === "after-close" ? "closed" : "active"),
  );
  if (stage === "before") {
    requireProof(
      Object.hasOwn(current.users, "77777777-7777-4777-8777-777777777777"),
    );
    writeFileSync(baselinePath, JSON.stringify(current), {
      mode: 0o600,
      flag: "wx",
    });
  } else {
    const baseline = JSON.parse(readFileSync(baselinePath, "utf8"));
    validate(baseline);
    requireProof(baseline.runtimeMembership === "active");
    requireProof(
      Object.hasOwn(baseline.users, "77777777-7777-4777-8777-777777777777"),
    );
    requireProof(
      current.roles === baseline.roles &&
        current.memberships === baseline.memberships &&
        current.definitions === baseline.definitions,
    );
    const allowed = new Set();
    for (const filename of stage === "after-close"
      ? ["prm-auth-session.json", "prm-unrelated-auth-session.json"]
      : ["prm-auth-session.json"]) {
      const session = JSON.parse(readFileSync(join(temp, filename), "utf8"));
      requireProof(
        object(session) &&
          typeof session.userId === "string" &&
          uuid.test(session.userId),
      );
      const id = session.userId;
      requireProof(
        !Object.keys(baseline.users).some(
          (prior) => prior.toLowerCase() === id.toLowerCase(),
        ),
      );
      requireProof(
        ![...allowed].some((prior) => prior.toLowerCase() === id.toLowerCase()),
      );
      requireProof(Object.hasOwn(current.users, id));
      allowed.add(id);
    }
    for (const [id, hash] of Object.entries(baseline.users))
      requireProof(current.users[id] === hash);
    for (const id of Object.keys(current.users))
      requireProof(Object.hasOwn(baseline.users, id) || allowed.has(id));
    for (const [id, prior] of Object.entries(baseline.identities)) {
      const now = current.identities[id];
      requireProof(
        now && now.userId === prior.userId && now.hash === prior.hash,
      );
    }
    for (const [id, identity] of Object.entries(current.identities))
      requireProof(
        Object.hasOwn(baseline.identities, id) || allowed.has(identity.userId),
      );
  }
  process.stdout.write(`PASS Auth parity ${stage}\n`);
} catch {
  console.error("FAIL Auth parity");
  process.exitCode = 1;
}
