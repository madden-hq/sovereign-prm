# PRM migration input (draft, NOT activation-ready)

This directory contains the preserved draft SQL in
[20261215000000_prm.sql](20261215000000_prm.sql). It has never been executed
and is NOT activation-ready. Saving this draft is preservation only, not a PASS
or a ready build. The authoritative design contract is
[PRM-COLUMN-CONTRACT.json](../../docs/PRM-COLUMN-CONTRACT.json); implementation
remains incomplete and pending independent repository review.

The separate transactional [20261215000001_prm_guards.sql](20261215000001_prm_guards.sql)
adds draft CRM array/reference checks, local contact/deal clocks, professional
Engine endpoint guards (including every path intermediate), classification
transition rejection, and caller-security browser summaries/activity and path
signature views. It preserves the original column-level INSERT/UPDATE grants,
immutable atom category, immutable mapping keys, and append-only candidate
payloads. No table-wide write grants are added. Resonance category is checked
against the atom and remains covered by the existing composite foreign key.

The narrow Engine SECURITY DEFINER trigger locks referenced contacts FOR UPDATE
in sorted ID order, with a fixed pg_catalog search path and static table/column
branches. It checks trusted Engine capability. Contact classification checks run
under a narrow definer so caller RLS cannot hide dependents. Both reject writes
outside READ COMMITTED: fresh trigger-query snapshots after lock waits are
required. Multi-row transactions can still deadlock and must abort/retry; this
increment does not implement a publisher retry protocol. Trigger function
EXECUTE is revoked from PUBLIC, anon, authenticated, and service_role.

Neither SQL file has been executed in this task. Only `git diff --check` was
run; SQL syntax, authorization, concurrency behavior, and browser compatibility
remain unverified. No tested/PASS claim is made. Required later validation
includes separate positive Engine inserts and permitted-column updates,
negative immutable-key upserts/system-column assignment, malformed/null/unknown
array references, intermediate family/friend paths, and concurrent publish vs
classification changes in both transaction orders and isolation rejection.

Narrow dedupe-decision and path-dismissal RPCs, a reviewed narrow Engine
publishing/snapshot-refresh RPC, CI integration, independent cross-family review,
and application integration are still pending. Direct Engine upserts touching
immutable mapping keys remain denied; production publisher activation and
snapshot refresh are deferred. Nonempty configuration remains fail-closed until
its presentation-key validator is reviewed. This directory is intended to become the sole PRM migration input,
but executable migration isolation has not been implemented or verified.

Upstream `supabase/migrations/` and `supabase/schemas/` remain executable paths
and will be isolated in a later increment. This README does not change those
paths or implement config isolation. Do not treat this directory or its draft
SQL as proof of isolated execution.
