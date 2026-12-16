# Wave 1 authenticated delivery proposal

**Held for review.** This offline renderer has no database or network client.
It produces one installation and one access closure for independent review.
Neither file is a migration. Neither belongs in the ordinary activation sequence.
The renderer does not provision users, register identities, change role settings,
or authorize execution. See [the Phase 3 contract](../../docs/PRM-PHASE3-CONTRACT.md).

## Before installation

1. Verify the target project against controlled provisioning records. Privately
   match each provider-verified subject, current actor and capability to its
   approved mapping. Pin SHA-256 of the lowercase canonical UUID text. Never
   derive authority from a name, email address, editable metadata or supplied hash.
   Preserve every existing user. A missing Engine mapping stops the Engine path.
   Current Engine policies include writes outside dedupe. Before any registration
   obtain explicit authority for the precise actor and those rights, or require
   a separately reviewed narrower database boundary. This RPC cannot restrict
   direct grants. Provisioning requires its own protected change and independent
   review of exact change and closure bytes.
2. Verify merged schema and renderer commits, actual Wave 1 objects, guard
   ownership, policies, ACLs, trigger hashes, role flags, default privileges,
   timeouts, write window and retained UTC fingerprints. Review a fresh backup,
   restoration evidence and reconciliation procedure. Coordinate a quiet window
   for other CRM writers. An advisory lock serializes only cooperating clients.
3. Use the pinned golden-harness renderer in `render.py`. Require reviewed
   admission, source, local identity decisions and projections. Produce private
   JSON pins with only these keys. Use lowercase hex SHA-256 for all digests.
   - `lane` is `contacts` or `pairs`. `mode` is `rehearse` or `commit`.
   - `actor` is the verified subject digest. `count` is the positive reviewed
     count for that operation. The upper bounds are 1,209 keys and 15 pairs.
   - `as_of` is the exact UTC timestamp from the reviewed contact projection.
     `expires` is the short UTC window end. Both use ISO 8601 with a trailing Z.
   - `payload` is the digest of UTF-8 `canonical(payload)` from `project()`.
     Contacts also require `bindings`, the digest of `canonical(projected)`.
     Pairs instead require `candidates`, the digest of the entire
     `canonical(project_dedupe(payload, candidates))` object.
4. Run `python3 -B scripts/wave1/render.py RENDERER PINS NEW_PRIVATE_DIRECTORY`
   outside shared storage. Use a fresh directory under private state. Review the
   emitted install and close files, the precise input bytes and target receipts
   at their exact hashes. Require independent opposite-family PASS for each
   installation and closure before any execution. Rehash immediately before use.
   Install only one reviewed operation at a time. Reject preexisting overloads
   or stale schema cache. Verify effective ACLs after installation and closure.
   Never replay the broader activation grants.

## Transport and reconciliation

Use the project's supported authenticated app client bound to schema `prm`.
The REST POST names are `wave1_contacts_rehearse` and `wave1_pairs_rehearse`.
Commit names end in `_commit` and require **separate** installation and review.
Send strings with exact canonical bytes, without file terminators. Pat sends
`payload_text_in` and `bindings_text_in`. Engine sends only `candidates_in`
containing the professional projection. Never send SQL, private identity
evidence, credentials in payloads, or contact bindings to Engine. Disable body
and parameter logging and automatic retries. Verify request limits and the real
authenticated POST transaction mode. The functions require writable READ
COMMITTED transactions and an existing positive statement timeout of at most
30 seconds. They bound lock waits to five seconds.

Rehearsal returns the negative reviewed count after a server-side subtransaction
rollback. Sequence gaps are possible. Confirm retained-state equality, no new
rows and no errors before review of commit. Close rehearsal access after use.
Commit returns a positive count. Require read-only reconciliation of all expected
keys, activity, pair versions, counts and retained UTC fingerprints. Complete
Pat reconciliation before Engine rehearsal. Any missing mapping, conflict,
wrong count or invalid pair aborts the whole operation. On uncertain outcome
stop, reconcile by immutable keys and pair IDs, and never retry blindly.
Close access by the reviewed revoke file, wait for in-flight work to finish,
and independently verify denial. Closure retains functions and data.
A later attempt after closure requires a new reviewed change.

## Disposable proof

Run `python3 -B scripts/wave1/test_rpc.py RENDERER` with the pinned
`scripts/prm_wave1_sql.py` and local PostgreSQL binaries on PATH. The existing
fixture runs on a private Unix socket with synthetic rows. The test uses only
fixture identities. Also run `python3 -B scripts/test-wave1-postgres.py` for
both installation orders and classification races.
