# Phase 3 backend handoff for SYSA-754

**Offline only. Activation is on hold.** SYSA-805 implements the database portion of the [approved contract](PRM-PHASE3-CONTRACT.md) at `bc85d1ead40ad5f920d0cc757e0e039aa0ea12f2`. The base includes Wave 1 metadata and the separate offline load renderer through PR #14. No migration installs a publication authorization, a user, a schedule or a live data set.

## Deployment inputs

| File | SHA-256 |
| --- | --- |
| [Snapshot migration](../supabase/prm-migrations/20261216000001_prm_snapshot_contract.sql) | `aa608755500c3d16e7a3f61917f72c59892c656df6d11228d012db4ee9f9cd58` |
| [Decision migration](../supabase/prm-migrations/20261216000002_prm_approval_decisions.sql) | `f7695b6ae2269fc1fbdc222ca3fc9054226e61ec5bae27d5313a689ceee230c2` |
| [Fresh role grants fragment](../supabase/prm-activation/02-grants.sql) | `507052ea8435635de48e923febfac4ce562f6e2efb1647b0225d7b9c88c6b990` |
| [Atom bytes](../supabase/prm-fixtures/phase3/atom.jcs) | `a3da0664bd72a850174399cc6b9b7c19225042b9dc52855c8eb4ca2b916ee332` |
| [Request bytes](../supabase/prm-fixtures/phase3/request.jcs) | `5ecdd171c6a4edc2bbb1b8e7b39604b6da14a65316a6ce57638325252ee5c776` |

The fixtures contain synthetic UTF-8 bytes without a trailing newline. Use RFC 8785 on this restricted domain. Keys are fixed ASCII, arrays retain order, ranks and counts are small integers and IDs are canonical decimal strings or lowercase UUIDs. The contract uses UTC with six fractional digits and scores as decimal strings with no redundant zeros and scale at most 12. Sort targets by numeric ID and results by numeric target then rank. Include explicit nulls, required empty arrays, and every target with both counts. Reject duplicate keys before converting to JSONB, which loses duplicate key information. The request hash covers all six named arguments including the nullable predecessor. Do not pass a bigint through a JS number. Use a lossless decoder for typed decision and dismissal results.

## Effective invokers

All five RPCs are SECURITY INVOKER with search path fixed to pg_catalog. The paired read is STABLE. Writes require READ COMMITTED, a positive statement timeout at most 30 seconds and use a 5 second lock timeout. Application access uses the existing trusted capability. SQL EXECUTE alone never establishes identity.

| RPC in prm | authenticated | prm_pat | anon and service_role |
| --- | --- | --- | --- |
| replace_intelligence_snapshot_v1(uuid,uuid,uuid,jsonb,jsonb,jsonb) | Registered Engine only | Denied | Denied |
| read_intelligence_snapshot_v1() | Pat or Engine | Pat | Denied |
| record_pitch_atom_approval_v1(uuid,text,text,text,uuid) | Pat | Pat | Denied |
| record_dedupe_decision_v2(uuid,integer,text,text,uuid,bigint) | Pat | Pat | Denied |
| dismiss_path_v2(uuid,uuid,text) | Pat | Pat | Denied |

Empty invoker views grant INSERT on arguments and SELECT on the receipt. Direct input uses the same non-callable definer triggers. The controlled migration owner validates and stamps physical writes. No runtime role receives new ownership, role membership, BYPASSRLS, or ledger mutation grants. FORCE RLS applies to all 27 tables. Only Engine can stage immutable atom drafts. Eligibility to leave Engine requires upstream privacy review before staging. Syntax checks cannot establish that a claim is public. Pat must approve the exact content and deck. A public excerpt also needs an installed SHA-256 of the canonical array containing its HTTPS URI and excerpt.

Systems registers the **latest** reviewed standing configuration through the existing administrative route. Pin the actual installed publisher and schema commits, Engine actor, receipt digest and evidence permalink, exact manifest digests, ego, sorted target IDs, professional members, current approval event IDs, admitted public evidence digests and both capacity limits. The installer validates membership and locks contacts then atoms. A new configuration supersedes prior ones for new requests. Unchanged installations authorize routine generations without another approval. An identical retry returns its own stored generation receipt even after reconfiguration. Reconcile an unknown result by key and digest before any retry. Roll forward with a new generation, never rewind the head.

## Qualification and retention

Run `python3 -B scripts/test-phase3-postgres.py` with native PostgreSQL 17 tools on PATH. The runner starts disposable socket-only clusters, tests both role installation orders and stops them on exit. It checks G1–G7, I1 database constraints, A1–A3 and D1–D4 cloud boundaries, including observed lock waits, stale writes, rollback, retained rows, legacy refusal, replay and both approval and dismissal visibility. CI stages pgTAP and the column inventory through `scripts/stage-prm-ci.mjs`. Native SET LOCAL ROLE proof does not verify hosted login, verified JWT routing, HTTP response encoding or permission to open writable transactions.

Two synthetic generations of 189 targets, 945 paths and 567 resonance rows grew the five snapshot relations including indexes by 1,089,536 and 966,656 bytes in a local run. The database ended at 12,637,875 bytes. At a conservative 2 MiB per generation with 8 MiB reserved, that sample leaves at most 37 additional generations below 99,999,999 bytes. The test configuration explicitly stops at revision 8 with zero further writes allowed. Recalculate the lower limit from measured full deployment payloads, indexes, concurrent growth and free space before installation. Each manual run consumes a generation too. Aborts can allocate pages even when logical state rolls back. Keep the 300 MB alarm separate. No deletion or compaction is authorized. Librarian owns future archive custody.

## Release sequence

1. Obtain green CI and independent Claude review pinned to the OpenAI implementation head. Preserve the Wave 1 execution boundary under SYSA-798. Existing computed rows or atoms stop migration pending a reviewed retention and provenance plan. Existing v1 accepts remain unresolved for pull.
2. Librarian verifies the exact fixture bytes and completes SYSA-804 local identity, semantic evidence, alias conflict and crash recovery, dismissal, tied-cursor and no-feedback proofs. Keep SYSA-573 supply, reviewed admission, bulk import and Shogun-recorded walkthrough gates in force. Coordinate a fresh writer reservation before further integration.
3. Coordinate consumer cutover before applying either migration. Hubs, PathView and ContactViews need the paired read or generation pinning. PathView needs v2 dismissal and Dedupe needs an explicit survivor. Legacy dismissal fails closed. v1 decisions allow reject or exact legacy replay. Stop old writers and readers during the two migration transactions. A partial installation requires reconciliation before reopening.
4. Systems and Librarian assemble one exact-hash execution bundle with merged code, schema, loader, inputs, rendered SQL, admission evidence, manifests, Pat events, retained counts and digests, target fingerprint, runtime identity, grants, rollback and readback procedures. Qualify restricted hosted transactions, Auth and API denials separately. Rehash before use. A reviewed rehearsal with unchanged retained state precedes separately approved COMMIT, mapping and retention readback, registration and first activation. No live step is approved by this PR.
