# Phase 3 data and publication contract

Status: proposed design for SYSA-758; NOT IMPLEMENTED OR ACTIVATED. Independent
exact-SHA review and green CI are required. This document defines successor
contracts; it does not claim that existing migrations enforce them. Systems owns
the schema/API design; Librarian owns operations, scoring, retrieval, identity
resolution and the subsequent exact-payload review. No UI or DXD change is included.

## Authority and pinned baseline

- [SYSA-758](/SYSA/issues/SYSA-758): five contract gaps.
- SYSA-574 plan revision `08404f12-d52b-43f6-93d9-683d93438e9b` and parent
  SYSA-561 validated plan; the later Shogun-recorded Pat walkthrough gate remains
  binding. SYSA-754 continues execution; this contract cannot close Phase 3.
- [golden-harness PR #212 review](https://github.com/madden-hq/golden-harness/pull/212#pullrequestreview-6363566490)
  at `66cbc6397921931ff1bd897ac4ec85c1865ab752`: offline staging only.
- `sovereign-prm` baseline `53a9e81595c66c35eb7a7abe98c88badf20a6837`.
  The existing [column inventory](PRM-COLUMN-CONTRACT.json) remains the baseline
  inventory; this successor design is additive except for the explicitly listed
  uniqueness, grants, read routing and decision RPC changes below. Its table and
  column counts are not counts for the future implementation.

| Baseline file | SHA-256 |
| --- | --- |
| `docs/PRM-COLUMN-CONTRACT.json` | `d26561ba873a943ffde3bce1675050ba4194d483097434814887f416a12e9b0f` |
| `supabase/prm-migrations/20261215000000_prm.sql` | `eff0fc2db539857658d51a16343855eb1817b8a3764bbd00d91c0bf4daaba39f` |
| `supabase/prm-migrations/20261215000001_prm_guards.sql` | `f11b00430499e1187706d6528e9c3726cb84ceff596d907ada60e65537b92946` |
| `supabase/prm-migrations/20261215000003_prm_decisions.sql` | `eb4d12ebd3973cd58069aec0994500a5d7dd2aa51147018aa751c487e8363eca` |

## Shared invariants

All new objects live in `prm`. Enable and FORCE RLS on every new table. No new
role, service-role access, BYPASSRLS grant, impersonated JWT/GUC capability, dynamic
SQL or cross-schema application grant is authorized. Existing trusted capability
resolution remains authoritative. Application identities get no DELETE/TRUNCATE.
Use finite numeric values and finite UTC timestamps, bounded input sizes, and
READ COMMITTED with a 30-second statement / 5-second lock timeout. Fail closed
before writes on missing identity, classification, hash or policy prerequisites.

New application RPCs use SECURITY INVOKER. Necessary underlying column grants
must have equivalent database constraints/triggers/RLS: calling raw DML must never
skip an RPC invariant. System-generated actor, timestamps, hashes and receipts
cannot be supplied by callers. Existing narrow definer guards may be extended
only through their existing reviewed ownership pattern, without new bypass grants;
no loader may adopt their privileged owner. Review catalog ACLs, function search
paths and effective runtime roles rather than assuming the role name proves safety.

Lock all referenced contacts in ascending bigint order before professional checks;
classification writes use the same contact locks and a fresh post-wait scan of
all new tables. Family/friend rows remain contact-only with Pat-typed notes;
message-derived metadata, paths, scores and evidence stay on Engine. Opaque source
keys for contact identity are not permission to upload message-handle hashes.

## 1. Wave 1 additive tables

`prm.contact_source_keys`:

| Column | Type and rule |
| --- | --- |
| `contact_key` | uuid primary key, immutable opaque reviewed contact key |
| `contact_id` | bigint NOT NULL, FK `prm.contacts(id)`, immutable |
| `payload_sha256` | text NOT NULL, lowercase `[a-f0-9]{64}`, immutable |

Multiple reviewed contact keys may point to one contact; a key cannot be rebound.
Pat may SELECT/INSERT, never UPDATE/DELETE. Engine may SELECT only keys whose
current referenced contact is professional; Engine cannot create contacts or keys.
No PUBLIC/anon/service_role access. Use the existing authenticated capability
policies and explicitly reviewed restricted `prm_pat` session privileges required
by the loader; do not create/change a login as a side effect of this design.
Source keys identify a committed load; their existence never proves human approval.

`prm.contact_activity_metadata` (all NOT NULL except cadence):

| Column | Type and rule |
| --- | --- |
| `contact_id` | bigint FK `prm.contacts(id)` |
| `channel` | text: `imessage`, `sms`, `email`, `meeting`, `call` |
| `observation_basis` | text: `direct_message` or `header_or_roster` |
| `first_seen_at`, `last_seen_at`, `source_at` | timestamptz, finite; first <= last <= source |
| `cadence_days` | integer NULL or 1..3650; header_or_roster requires NULL |
| `event_count` | bigint > 0 |
| `payload_sha256` | text, lowercase SHA-256 of reviewed load-only payload |

PK `(contact_id, channel, observation_basis)`. Pat SELECT/INSERT. For this one-time Wave 1
loader, Pat may UPDATE
only observation values and payload hash for a separately reviewed full replacement
of that key, with nondecreasing source_at. No additive event-count increment on
retry and no automatic upsert. Ongoing activity refresh is outside this one-time
load contract and needs its own implementation route; this is not a standing
per-refresh review requirement. Identity/key columns immutable. Engine professional
SELECT only; no Engine writes. Professional classification is required for writes
by either route, including Pat. Read filtering alone is insufficient. Unknown
capabilities see zero rows; denied writes must error or affect zero rows as tested.

No source IDs, handles, bodies, private excerpts, warmth, graph node IDs, arbitrary
JSON, chunks or vectors. Header/roster observations do not imply a direct interaction
or permit computing a personal cadence. These clocks never replace CRM
`contacts.first_seen`, `last_seen` or `cadence_days`.

The PR #212 renderer is NOT compatible unchanged: it accepts personal classifications
and then inserts both metadata arrays. Librarian's successor renderer must project
only reviewed load rows; omit all personal activity metadata, deferred rows, source
IDs, node IDs and warmth before serializing any SQL, and bind the projected bytes'
SHA separately from the frozen source batch SHA and binding-manifest SHA. Personal
contact creation may proceed without activity rows only under its reviewed binding.
All key collisions/replays reconcile read-only; never blindly repeat COMMIT.

Baseline fingerprints detect reviewed-state drift, not authentication/approval or
a global concurrent CRM freeze. The loader never overwrites retained CRM rows.
For a stronger unchanged-baseline rehearsal, use an explicitly reviewed coordinated
write window/locking protocol; an advisory lock alone does not stop unrelated writers.
Rehearsals can advance sequences despite ROLLBACK; ID gaps prove nothing.

## 2. Atomic generation and retirement API

One stream `phase3-v1` replaces the complete declared cohort's paths AND resonance
in one transaction. This is cohort-wide atomicity, not independent target upserts.
New tables, with immutable identity and no application delete:

- `prm.snapshot_generations`: `id uuid PK` (server generated), `stream_key text`,
  `revision bigint` (serialized monotonic), `expected_generation_id uuid NULL`,
  `idempotency_key uuid UNIQUE`, `payload_sha256 text`, `identity_manifest_sha256 text`,
  `cohort_manifest_sha256 text`, `approval_manifest_sha256 text` (all SHA-256),
  `source_at timestamptz`, `created_at timestamptz`, `actor_id uuid` (system),
  `sealed_at timestamptz NULL`, `activated_at timestamptz NULL` (system).
  UNIQUE(stream_key,revision). Activation stamps the generation exactly once in
  the head-switch transaction; its timestamp and receipt fields remain immutable
  after later head changes. Counts/hashes in the sealed generation reconstruct
  its original receipt. The sole permitted post-seal update is that initial
  system activation stamp under the validated head transition.
- `prm.snapshot_targets`: `(generation_id uuid FK, target_contact_id bigint FK)` PK;
  expected `path_count smallint` 0..5 and `resonance_count smallint` 0..3.
  Include a row for every declared target, even when both counts are zero.
- `prm.snapshot_head`: `stream_key text PK`, `generation_id uuid FK`,
  `revision bigint`, `activated_at timestamptz` (system). Composite FK ensures the
  generation's stream/revision agree. Absence means no active generation.
- Add NOT NULL `generation_id uuid` to both existing computed tables, with
  `(generation_id,target_contact_id)` FK to snapshot_targets. Any existing rows
  require an explicitly reviewed legacy retained generation; never silently activate.

Replace target-global unique constraints with generation/target/path_rank and
resonance generation/target/rank, generation/target/category,
generation/target/atom uniqueness. Preserve row UUID PKs and all bounded array,
score, category, professional and privacy checks. Revoke existing Engine UPDATE
grants/policies on computed rows. Child rows are immutable once inserted, including
unsealed rows; no update means rank/category swaps use new rows. Generations/targets
are Engine insert-only except a single validated seal transition; head is the only
mutable activation pointer. Sealed generations/targets cannot change except the one system activation stamp
above. Reject INSERT of children or target memberships into any sealed generation
under the stream lock.

A hash is byte identity, not review evidence. Add `prm.publication_authorizations`
as a standing authorization for the reviewed publisher/schema code SHAs and exact
identity/cohort/approval manifest SHA-256s. Its immutable fields are server
`id uuid PK`, `publisher_commit_sha`, `schema_commit_sha`, those three manifest
hashes, stream_key, intended trusted Engine actor UUID, `review_receipt_sha256`
and its committed evidence permalink. A controlled Systems deployment registers
this configuration from its independent review bundle under the existing reviewed
administrative path. Runtime Engine and Pat identities cannot INSERT/UPDATE/DELETE
authorizations or register their own review evidence; Engine can read the necessary
value-free authorization. No new role/bypass is introduced. Add non-unique
`authorization_id uuid FK` to snapshot_generations and carry it in each request.

This record is reusable: after first activation and the existing walkthrough/supply
gates are satisfied, routine 05:15 and --now generations under unchanged reviewed
code/manifests publish automatically. The authorization does NOT bind a generation's
payload hash, source_at, expected predecessor or idempotency key; those vary per run
and are recorded in the generation receipt. No new Reviewer verdict, Systems admin
insert or Pat approval is required for each routine generation. DB triggers still
enforce CAS, freshness, exact cohort scope, professional members, approved immutable
atom content and complete paired results. Installation proof establishes the reviewed
code SHAs; caller-provided version labels alone do not attest the running binary.

The head trigger checks the request's authorization ID, code version labels and
manifest hashes against the registered configuration, including for raw DML.
First activation, code changes, identity/cohort/approval manifest changes and Wave 1
or bulk SQL retain their applicable exact-SHA/exact-hash review paths. Changed
configuration requires a new reviewed standing authorization; changed routine
results alone do not. Per-run idempotency remains scoped to the exact request,
so an identical retry returns its own original receipt without reactivation.

`prm.replace_intelligence_snapshot_v1(expected_generation_id uuid NULL,
idempotency_key uuid, authorization_id uuid, manifest jsonb, paths jsonb, resonance jsonb)` returns one
server receipt containing generation UUID/revision, exact payload/manifest hashes,
counts and activation timestamp. JSON is a strictly validated transport, never
stored as arbitrary metadata. Reject unknown keys, oversized arrays and noncanonical
bigint values. Canonical bigint IDs travel as decimal strings (avoid JS rounding).
Use a versioned canonical UTF-8 encoding (RFC 8785 with bigint strings and UTC
microsecond timestamps); server and local renderer must agree on golden hash vectors.
Hashes bind the complete allowed payload, exact target membership, identity and
approval manifests, source timestamp, stream and expected predecessor.

Transaction protocol:

1. Require trusted restricted Engine, READ COMMITTED, matching standing authorization
   and explicit full target scope. Acquire one transaction advisory lock for the
   stream, including first publication; all head/child mutations use this lock.
2. Look up idempotency key BEFORE predecessor freshness. Identical caller/stream/
   request hashes return the original receipt even if a newer generation is active;
   never reactivate the replayed generation. Changed request/key reuse fails.
3. Compare the locked head with expected_generation_id (NULL only for first use).
   Lock referenced contacts in sorted order and current atom approval records;
   validate every member and hash after waits. Reject stale source_at. No omitted,
   duplicate or substituted targets relative to the exact cohort manifest.
4. Insert generation, explicit targets (including empty results), and both result
   sets. Validate row counts, rank uniqueness, category/atom linkage, semantic paths,
   approved content hashes and dismissal filtering. Seal only when complete.
5. Head transition trigger independently checks the same manifest, completeness,
   professional, approval, freshness and predecessor invariants; it cannot be skipped
   with direct DML. Atomically switch the one head and return the stored receipt.
   Any error rolls back rows, seal and pointer together. No internal COMMIT.

Retirement means old generations cease to be active, with all rows retained.
An explicit empty new generation retires all old results; no stale-row fallback.
Targets intentionally removed require a newly reviewed cohort manifest and disappear
only at the atomic switch. Reactivating an old generation is forbidden: a rollback
is a new generation with its own receipt under the standing authorization (or a
new reviewed configuration when code/manifests change), not a pointer rewind.

Replace `computed_warm_paths_summary` and direct computed-table read policies with
active-generation semantics; add equivalent resonance read routing. Every active
path read also anti-joins current exact dismissed signatures, so dismissal hides
the path immediately without awaiting another generation; keep shared-connector
alternatives visible. Pat cannot
read staging/retired rows through application reads; Engine reconciliation may read
retained professional rows. Engine still cannot read a path with any personal member.
Use SECURITY INVOKER views with underlying RLS, never a view-owner bypass.
`prm.read_intelligence_snapshot_v1()` captures head once and returns generation,
manifest hashes and both result sets in one statement/snapshot. Separate REST reads
must explicitly pin the returned generation and detect head changes before rendering;
they cannot claim atomic paired reads. Existing consumers must migrate before activation.

Retained historical references continue to block professional-to-personal
reclassification under the existing guard. Extend scans to all new metadata, targets,
approval/identity references as appropriate; retirement does not remove references.
Any future archival/reclassification workflow requires a separate design, not deletes.

Retention is subject to the existing <100 MB database exit budget, not an assumption
of infinite cloud history. Before activation, measure row/index/receipt size with
the full cohort and forecast nightly growth; record a finite retention horizon
within that budget and the existing 300 MB alarm. Librarian owns a reviewed Engine
archive/durable-receipt custody path before cloud compaction can be implemented;
this document grants no delete. Until that lifecycle is implemented, retained
generations are bounded by the measured <100 MB budget, report capacity runway
and stop before violating it. Preserve the active generation and replay receipts.
G2/G4 acceptance includes measured storage growth and capacity-limit rollback;
retention implementation remains a required follow-up, not a claimed solution here.

## 3. Semantic edges, ego and cohort identities

Do not add or emit an `ego` edge type. It is a node role, not E2 relationship evidence.
For every hop, including ego's first hop, use exactly one evidenced existing type:
`co_founder`, `board`, `intro_confirmed`, `co_invested`, `colleague`,
`meeting_coattend`, `alumni`, `military`, `email_cc`. Channel/status/strength alone
cannot select one. Calendar coattendance can support meeting_coattend; email requires
actual CC evidence for email_cc. Unmapped channel/status-only edges stay local.
Do not fabricate intro_confirmed from a direct-message count or a warm status.
Semantic evidence references stay local/opaque; add no message content to cloud.

Librarian produces a private versioned identity manifest with exact reviewed
`node_id -> contact_id` decimal-string bigint bindings, source identity evidence
hash, classification admission timestamp and identity-admission fingerprint. The
fingerprint covers node/contact binding, professional classification and any
selected firm/representative binding; ordinary notes, tier, CRM edit clocks and
deal stages are excluded. Current classification is rechecked per publication,
without changing the admission manifest timestamp/hash on every run. No
positional IDs, display-name joins, org/person substitutions or bigint creation
by publisher. Every path member maps bijectively within the path to an existing
professional contact; no loops, missing IDs, duplicated aliases or personal members.
All paths start at the manifest's one explicit professional ego contact, end at
the target contact, have 1..3 hops, and connector = ordered_contact_ids[2]. Ego is
not an investor and is excluded from the cohort count. If a reviewed professional
ego mapping is unavailable, publication is HOLD; never coerce classification.

The 189-cohort manifest is an exact membership contract, not permission to load
189 arbitrary rows. Each original local investor identity has one disposition:
`publish` with exact professional target person/contact ID and optional company ID,
or `defer` with reason. An organization requires an independently verified human
representative, their evidence hash and role-at-firm verification; a company ID
cannot substitute for a contact. Never select first match, first employee or highest
score as representative. Multiple people at a firm remain distinct identities.
An org-only record without a verified representative stays deferred.

Bind the frozen 189 source-key set/hash, each disposition, chosen representative,
source-to-canonical mapping and final distinct cloud target set/hash. Duplicates may
share an explicitly reviewed canonical target but cannot inflate target counts.
Report source_count=189 separately from published_target_count and deferred_count.
Any membership/representative change changes the manifest hash and needs exact-payload
review. Local raw identity evidence remains local; cloud receives only necessary
reviewed bindings/hashes. This design does not supply or approve real mappings.

## 4. Pitch Atom approval evidence

Existing pitch_atoms rows, source_badge and computed_at prove no approval. Engine
may stage only privacy-approved bounded draft fields in pitch_atoms for Pat's review;
raw deck text, private excerpts, bodies or vectors stay local. Local drafts are
unapproved. Public excerpt syntax/HTTPS alone never proves that a source is public.

Make cloud atom content immutable: revoke Engine UPDATE, including title/claim/proof.
Add server-computed `content_sha256` over canonical versioned JSON containing exact
id, slug, category, title, claim_summary, ordered proof_points and source deck SHA-256.
Add `source_deck_sha256`; deck edits or any covered field edit create a new atom ID
and versioned slug (existing slug uniqueness stays intact). Retain old atoms.

`prm.pitch_atom_approval_events`: system `id uuid PK`, `actor_id uuid`,
`created_at timestamptz`; immutable `atom_id uuid FK`, `content_sha256 text`,
`source_deck_sha256 text`, `action text` approve/revoke, `idempotency_key uuid UNIQUE`,
and serialized per-atom `revision bigint`. No notes/free-form evidence field.
Pat-only `prm.record_pitch_atom_approval_v1(atom_id, content_sha256,
source_deck_sha256, action, idempotency_key)` verifies current immutable content and
records authenticated actor/time; Engine may read but cannot approve or revoke.
An approve when the latest event already approves identical content/deck returns
that existing event without appending another, even with a fresh request key; keep
a request-key receipt binding to that event and reject conflicting key reuse.
No backfill from mere table presence. A staged draft or issue comment from an agent
cannot substitute for a Pat event. Pat approval reviews the exact displayed bounded
claim/proofs and their eligibility to leave Engine.

Resonance stores immutable atom content hash and approval-event ID with FKs/checks.
All resonance atoms require a current Pat approve event for that exact content/deck,
regardless of badge. approved_deck additionally requires that provenance; neither
public_source nor private_pointer bypasses claim approval. Existing badge privacy
rules still apply, including public <=280 excerpts and opaque private pointers.

Publication and approval/revocation serialize on per-atom locks in sorted UUID order,
after contact locks. Revocation immediately hides affected resonance rows at read
time, including retained generation reads; paths remain available. Render no-evidence
for missing resonance rather than returning a prior version. Read filters check the
latest serialized event AND require it to equal the row's pinned approval-event ID.
A subsequent approve is a new event, never an edit; it does not re-enable resonance
pinned to an older event. Publish a new generation against the new approval.

## 5. Decision pull mapping

Accept is intent to resolve an alias, not a destructive CRM merge. Preserve contact,
notes, tasks, source-key bindings and all historical evidence.

Add nullable `survivor_contact_id bigint FK` to dedupe_decisions. Versioned
`prm.record_dedupe_decision_v2(candidate_id, candidate_version, decision, note,
idempotency_key, survivor_contact_id)` retains current pair locks, latest-version
checks and replay-before-freshness behavior. Accept requires exactly one pair member
as survivor; reject requires NULL. Survivor participates in full replay equality.
The other member is the alias; never infer direction from left/right order, minimum
ID, score or name. Existing v1 accepts with NULL survivor remain unresolved for pull;
disable new v1 accepts (allow explicit reject/replay) when v2 activates. No guessed
backfill. Add constraints permitting historical unresolved accepts without admitting
new unresolved accepts through DML. Actor/time remain system guarded.

Pull resolves both cloud IDs through the exact reviewed local mapping. A missing
mapping, cycle, conflict with the 14 approved historical merges, or changed canonical
owner is quarantined, not overwritten. Apply local alias updates atomically with a
persistent processed-decision ledger keyed by immutable decision UUID and hash.
A reject never creates an alias; no cloud contact deletion/reassignment follows.

Cloud dismissal identity remains exactly `(target_contact_id,
jsonb_build_array(ordered_contact_ids,ordered_edge_types)::text)` as produced by
PostgreSQL. Add no rank, score, timestamp or generation to this identity. Pull fetches
and preserves exact arrays/signature, resolves each member through the manifest,
and writes a versioned exact-path section in Librarian's dismissed-paths store.
Legacy `(target_org,connector)` tombstones remain separately interpreted; never call
the legacy broad record_dismissal route to apply a cloud exact path. If the reader
cannot represent exact paths, quarantine the decision and block activation.

New `prm.dismiss_path_v2(path_id, expected_generation_id, reason)` serializes on the
stream lock before contact locks and requires that generation active on first use.
An already recorded identical dismissal returns its original receipt after retirement.
A new stale request fails and must refresh. Publication filters the persisted exact
signature under that same stream lock. A dismissal applies to that same ordered
signature in future generations; another route via the same connector stays eligible.
Keep the existing same-actor/reason replay conflict checks; no silent broadening.

Deals pull updates a local stage mirror only, retaining cloud deal ID, stage,
updated_at and exact row digest. Stage/amount/name/contact-list changes never write
intro outcomes, seeker success/failure, Bayesian feedback, training labels, edges
or strength. A network outcome needs a separate explicit evidenced outcome event.
Use a repeatable paginated read and stable (updated_at,id) cursor with tie overlap,
plus per-record hashes; decision/dismissal immutable UUID ledgers handle replay.
Advance local checkpoints only after all corresponding atomic local writes succeed.

## Implementation and review path (not an activation grant)

Do not implement this as one unreviewable multi-repo build. Systems opens scoped
child work under SYSA-758's existing Relationship Intelligence Engine project only
when implementation is assigned; no duplicate ingestion/scoring/UI lane. Each build
over 10 minutes uses pod-launch, one writer per repo and two pre-build critics.

| Order / owner | Exact implementation surfaces | Acceptance evidence required |
| --- | --- | --- |
| 1 / Systems | `sovereign-prm/supabase/prm-migrations/20261216000000_prm_wave1_metadata.sql` (new); extend classification guard; `supabase/prm-tests/wave1_metadata.test.sql` | M1-M4 below; catalog ACL/RLS assertions and no CRM-field writes |
| 2 / Librarian | `golden-harness/scripts/prm_wave1_sql.py`, `scripts/tests/test_prm_wave1_sql.py`, `docs/PRM-WAVE1-STAGING.md` | load-only projection, personal metadata omission, replay/baseline tests; source/projected/binding/SQL hashes; no real identity implied |
| 3 / Systems | `sovereign-prm/supabase/prm-migrations/20261216000001_prm_snapshot_contract.sql` (new); computed tables/summary read policies; `supabase/prm-tests/snapshot.test.sql` | G1-G7 and I1; real two-session races; legacy retained-row proof |
| 4 / Systems | `sovereign-prm/supabase/prm-migrations/20261216000002_prm_approval_decisions.sql` (new); `supabase/prm-tests/approval_decisions.test.sql` | A1-A3, D1-D4; current decision pair serialization preserved |
| 5 / Librarian | new `golden-harness/bin/prm-publish`, `bin/prm-pull`, `scripts/tests/test_prm_publish.py`, `scripts/tests/test_prm_pull.py`; existing `bin/network-graph` / `bin/network-seeker` exact-path reader | I1-I3, D2-D4, hand-computed paths, privacy egress and deterministic hash vectors; no daemon change |

Names above are reserved proposed paths, not claims that files exist. Reconcile
migration numbering with main at implementation. Update the authoritative column
JSON, generated inventories, provider contracts and old-reader routing in those PRs;
new RPCs cannot activate while old direct reads/upserts remain in use. Any later
publisher schedule change is a separate protected PR with existing walkthrough gate.

## Required tests and activation evidence

These are required future tests, not executed results of this documentation PR.
Run SQL tests against isolated disposable PostgreSQL (native on Engine, Docker only
in CI). No cloud SQL rehearsal is authorized here.

| ID | Positive and negative proof |
| --- | --- |
| M1 | Pat inserts contact key; binding immutable/replay refused; Engine reads professional only; personal key/metadata invisible to Engine; unknown/anon/service_role denied; FORCE RLS catalog checks |
| M2 | Professional metadata accepted; personal metadata rejected for Pat too; invalid/NaN/infinite/unordered clocks, zero counts, bad hashes/channels/cadence rejected; header/roster cadence remains NULL |
| M3 | Two-session classification-vs-metadata/key and snapshot races cannot create personal derived rows; historical references continue to block reclassification |
| M4 | Load-only SQL excludes deferred/source IDs/handles/warmth/node IDs and all personal activity; hash mismatch, stale baseline and uncertain/replayed commit refuse; existing contacts/notes/tasks retained |
| G1 | G1->G2 swaps path ranks and resonance rank/category/atom choices; no unique collision; G1 rows unchanged; no application DELETE/UPDATE escape |
| G2 | G2 removes a target, a stale path and category; explicit zero paths/resonance/whole snapshot hides old rows with no fallback; changed cohort requires new reviewed hash |
| G3 | Failure between either row set, seal and head switch rolls everything back; current head/read sets remain G1; base/summary/REST cannot reveal staging/retired data to Pat |
| G4 | Two publishers same predecessor yield one winner; stale CAS fails; lost-response retry after G2 returns the byte-equivalent original G1 receipt without reactivation; changed payload with same key fails |
| G5 | Paired read pins one generation through concurrent activation; all target reads agree; no mixed G1 paths/G2 resonance; sorted locks and bounded waits verified |
| G6 | Raw DML cannot seal/activate incomplete, invalid or old generations; Engine cannot self-register a manifest authorization; post-seal child/target INSERT denied; direct update spoofing actor/time/hash/stream/revision denied; effective invoker roles cannot bypass RLS |
| G7 | Two routine generations with different payloads/source_at/predecessors/keys reuse one standing authorization automatically; no per-generation registration/review; changed code or identity/cohort/approval hashes reject until reviewed configuration registration; first activation gates still apply |
| I1 | Wrong/missing ego, personal/missing member, loop, unsupported type, channel->semantic guess, organization-as-contact and unsafe bigint reject; each admitted hop has evidenced E2 type |
| I2 | Same count/different 189 membership rejects; org-only/unresolved/shared identities defer; duplicate aliases do not inflate target count; representative/hash drift rejects |
| I3 | Hand-computed 4-node path scores, pruning/symmetry/3-hop/top-5, exact first-hop mapping, target ordering and category top-3 reproducible; no second decay model |
| A1 | Table-only/local drafts cannot publish; content/deck change invalidates approval; Engine cannot approve; all badges require exact approved atom hash |
| A2 | Publication-vs-revoke serializes; revocation hides only affected resonance immediately; no old-version fallback; repeat approve of identical approved content returns the same event and preserves visibility; repeat approve/revoke idempotency compares all fields; approve after revoke needs a new generation and cannot resurrect old-event resonance |
| A3 | Private claims/proofs/URI queries/body-like fields fail egress; public HTTPS alone insufficient; private pointer never carries excerpt; canonical content hash vectors agree |
| D1 | Survivor left/right both work; absent/outside survivor and reject-with-survivor fail; same key/different survivor fails; newer candidate race rejects stale first use while exact historical retry succeeds |
| D2 | Pull alias direction explicit; legacy accept without direction quarantines; conflicting approved alias/cycle/missing mapping does not overwrite; crash/retry makes one atomic local change |
| D3 | Dismiss exact path across generations stays dismissed; changed member/order/type remains distinct; same connector alternative survives; stale first request vs activation rejects, exact replay succeeds; successful dismissal immediately vanishes from every active read without republication |
| D4 | Every deal stage change leaves outcomes/edges/strength untouched; tied pagination/crash/retry loses no decision and duplicates no feedback |

For each PR: record author family, full head SHA, actual commands/results, green
GitHub CI and exact-SHA opposite-family Reviewer PASS. OpenAI author routes to
Reviewer Claude `49222b6e-6912-4f63-83a1-06432ee04619`. Changed SHA requires delta
review; never interpret a design PASS as payload/SQL execution approval.

Before any schema/loader SQL rehearsal/COMMIT, first publisher activation, or
reviewed configuration change, Librarian and Systems assemble one reviewed
execution bundle: merged schema/loader/publisher SHAs; exact migration, source,
load-only, identity/cohort/approval manifests and rendered SQL SHA-256s; restricted
runtime identity/ACL catalog proof; retained-state counts/digests; target-state
fingerprint; rollback/reconciliation procedure; independent exact-hash verdict.
Rehash immediately before use. Rehearsal exit 0, no SQL errors and unchanged retained
state precede separately reviewed COMMIT. Only successful COMMIT plus read-only
mapping/count/retention readback is an execution receipt. Unknown outcome reconciles
by immutable source keys/generation receipt; no blind retry. This exact-SQL bundle
is not required for every routine publisher RPC: unchanged authorized configurations
use automatic database-enforced generation transactions and retain their receipts.

Bulk 763/189 import and 05:15 publishing remain HOLD until Shogun records Pat's
walkthrough signoff; SYSA-573 supply gate remains open. No approval is inferred from
this contract. Full Phase 3 still needs >=1,000 edges across >=3 channels, the approved
dedupe gate, publish/pull round-trip proof, <150 ms p95 UI load over 20 targets and
Supabase <100 MB. This task neither closes those gates nor marks its parent done.
