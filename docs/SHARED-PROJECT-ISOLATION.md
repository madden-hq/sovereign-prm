# Sovereign PRM: shared-project isolation

Status: architecture and implementation order; **not implemented or deployed**.
Authority: SYSA-561 plan revision 5 and Pat’s decision of 15 December 2026.
Owner: Systems. Librarian owns the existing Engine graph and publisher/puller.

## Deployment boundary

Use the existing personal Madden Brain project `fxjlybssogcltbsskybf` in the
Shogun Madden organization `ljsxylvamffcfdhrxrlj`. The organization ID is not a
project reference. Create no organization or project; marginal spend stays $0.
The application owns objects in `prm` only. DXD remains a separate consumer
through the later Pattern B contract, with no DXD repository changes here.

A read-only catalog check on 15 December found no `prm` schema. The fork must
create its CRM objects directly there. “Move Atomic CRM objects” means adapting
the fork’s definitions; it does not authorize moving existing live `public`
objects. Never replay upstream migrations against the shared project.

Live migrations must be reviewed, forward, additive, transactional and scoped
to `prm`. Abort on unexpected existing objects; do not drop or replace them.
Never run live reset, DROP, destructive migrations or rollback scripts. Preserve
existing `public`, Auth, storage, shared roles, grants and other applications.
Before live application, inspect the complete SQL and compare its object
inventory with the reviewed manifest. A failed live change requires diagnosis
and a new reviewed forward change, not an automatic destructive rollback.

## Authentication and ownership

Keep the shared Auth configuration and its triggers unchanged. The PRM client
must not expose upstream signup, first-user promotion, invitations or user
administration. Provision an allowlist for Pat’s trusted Auth UUID through a
controlled administrative step. An authenticated session alone grants no PRM
access. Editable user metadata never grants administration. Keep the allowlist
unwritable by browser and publisher identities; an empty allowlist fails closed.

Protect all PRM tables, views and functions. Use caller-security views, explicit
function execution grants, fully qualified references and fixed safe function
search paths. Security-definer helpers must have narrowly defined behavior and
must not permit callers to choose arbitrary relations, columns or SQL.

Pat writes contact tiers and cadence, CRM notes/tasks, fundraising stages,
dedupe decisions and dismissed paths. Engine writes stable node mappings,
strength/leverage scores, relationships, computed paths/resonance and dedupe
candidates. Use separate constrained identities or scoped RPCs, with database
checks for insert, update and upsert. Neither writer may modify the other’s
columns. Do not use a service-role publisher that bypasses this boundary. The
column contract and CI ownership lint must cover every persisted field.

Dedupe acceptance records an auditable decision; Librarian applies reversible
aliases. Disable inherited destructive merge/delete routes. No message bodies,
chunks, embeddings or vectors leave Engine. Public-source excerpts are limited
to 280 characters with database constraints. Family/Friends are contact rows
only, with Pat-typed notes and no message-derived evidence. Existing source
systems and retired stores remain read-only.

## Upstream adaptation map

| Surface | Required adaptation |
| --- | --- |
| `supabase/schemas/01_tables.sql` and migration history | Create fresh PRM definitions; exclude global extension/role changes and inherited live migration replay. |
| `supabase/schemas/02_functions.sql` | Replace `public` references; omit HTTP enrichment, attachment callbacks and destructive merge behavior. |
| `supabase/schemas/03_views.sql` | Point to `prm`, preserve caller permissions and include strength/leverage fields. |
| `supabase/schemas/04_triggers.sql` | Keep PRM-local triggers only; omit triggers on shared `auth.users`. |
| `supabase/schemas/05_policies.sql` and grants | Replace broad authenticated access with trusted identity and writer checks. |
| `src/components/atomic-crm/providers/supabase/supabase.ts` | Configure the Supabase client explicitly for `prm`; never fall back to `public`. |
| Supabase auth/data providers and Edge Functions | Remove first-user bootstrap, account administration, email ingestion, destructive merge and implicit schema selection. |
| Generated types and FakeRest provider | Match PRM definitions; keep synthetic fixture mode isolated from cloud credentials. |
| `.github/workflows/` and remote setup scripts | CI-only reset/test/restore; prevent inherited automatic live deployment. |

V1 attachments require a separate portable design before enabling storage.
No global storage policy changes or inherited attachment-cleanup triggers ship.
The table contract must publish SQL names/types, nullability, canonical ID
mapping, writer ownership, unique path/category ranks and decision replay
semantics before Librarian integrates `prm-publish` and `prm-pull`.

## API exposure and verification

Add `prm` to the Data API exposed-schema list only after independent review and
RLS verification. Preserve the entire current list and read it back after the
change. All clients, RPCs, generated types and Engine jobs explicitly target
`prm`; object names must never silently resolve to another schema.

Reset, pgTAP/RLS tests and restore drills run only in ephemeral GitHub Actions
containers. No Docker or database reset runs on Engine. Required populated CI
checks include:

- Anon and a second authenticated non-admin see zero PRM rows through base
  tables, views and RPCs, and cannot mutate data or the allowlist.
- Pat can perform permitted CRM operations; Engine can publish permitted
  computed fields. Cross-writer mutations fail, including bulk/upsert paths.
- An unrelated application’s seeded `public` objects, definitions, grants and
  data survive migrations unchanged, and its Auth user gains no PRM access.
- Ownership lint, typecheck/build, and synthetic `/intelligence` and Dedupe
  Review screenshots pass. Fixtures never fall through to a live connection.

## Portable backups and size budget

Nightly native Homebrew libpq runs `pg_dump --schema=prm`, including PRM data.
This is **not** `--schema-only`. Write atomically with `umask 077`, validate the
completed dump, record its checksum, and keep files at `0600` under
`$HOME/.foundry-state/prm-backups/` in a `0700` directory. This location flows
into the nightly VaultBackup/Backblaze sync. `$HOME/03_Cold_Archive` is `0555`
read-only and must never be written directly. Rotate completed backups older
than 30 days into dated trash; never purge them irreversibly. Resolve credentials through 1Password
pointers at runtime without credential-bearing command arguments or logs.

A schema-filtered dump excludes external roles, Auth identities and storage.
Document the minimal prerequisites, `auth.uid()` behavior, required extensions,
and identity rebinding needed when moving to another project. The CI restore
drill starts from that declared baseline with synthetic identities and data,
restores the dump, then verifies counts, representative Pat-owned rows,
constraints, RLS and writer boundaries. Do not upload production dumps or real
contact data to CI artifacts/logs. A synthetic round-trip proves the procedure;
it does not by itself prove recovery of the nightly production backup.

Measure `prm` allocation by summing `pg_total_relation_size` for its physical
ordinary tables and materialized views. Include indexes and TOAST once; exclude
separate index/TOAST rows and partition-parent totals. Target below 100 MB;
alarm at 300 MB. Whole-database `pg_database_size()` is not the PRM budget.

## Delivery sequence and remaining work

1. Approve this boundary and complete the table/column contract.
2. Build fresh PRM definitions, safe authorization and ownership enforcement;
   adapt client/providers and remove inherited integration entry points.
3. Build fundraising stages, contact strength/leverage, reversible Dedupe Review,
   and the target picker, top-five path tree and top-three resonance panel.
4. Pass CI access, preservation, restore, ownership and build checks; capture
   synthetic UI proof and obtain exact-SHA opposite-family Reviewer PASS.
5. Apply only reviewed additive live SQL, verify scoped access, then expose
   `prm` with existing API schemas preserved. Activate reviewed backup launchd
   configuration and collect a real backup listing and schema-size reading.

No SQL, UI, API setting or daemon activation is delivered by this document.
Phase 1 stays open until the original exit gates, adjusted by v4, have proof.
