# Wave 1 dedupe-only delivery

**Offline proposal for SYSA-803. Activation remains on hold.** The Pat operation
continues to use the reviewed [contact path](README.md). This alternative to
the general Engine path uses an existing, independently verified, previously
unmapped provider subject. It needs no general Engine registration, contact
reads, new login, role membership, table grant, database setting or service key.
The renderer makes no connection. Its installation cannot register an actor.

## Review inputs

Require controlled project and subject provenance, exact permission for this
operation, reconciled Pat source keys and independent approval of the professional
projection. Keep evidence and all generated files in private state. A digest
cannot establish ownership or permission. Never select a subject from a name,
an email match, a credential inventory or the presence of a provider account.

Run `python3 -B scripts/wave1/pairs_only.py PROJECTION MAPPED PINS NEW_DIRECTORY`
only against qualified private inputs. Use UTF-8 canonical JSON with sorted keys,
compact separators and no trailing line ending for the first two inputs.

- PROJECTION is golden-harness #223's `canonical(project_dedupe(payload, candidates))`.
  Only reviewed professional version-one candidates qualify.
- MAPPED is the reconciled source key UUID to positive bigint object for exactly
  those endpoints. Use lossless integers. Verify classification and source payload
  digests against the committed readback.
- PINS contains `actor` (SHA-256 of the verified canonical UUID text),
  `provenance` (private authorization evidence SHA-256), `projection` and
  `readback` (exact input SHA-256s), `as_of` (reviewed source clock), `expires`
  (short reviewed deadline), and `count` (exact count from 1 to 15).
  Use lowercase hex and UTC timestamps ending in Z.

## Authorization and closure

1. Require green CI, opposite-family review of the code and separate independent
   review of the exact installation, closure, subject, inputs, generated rows,
   target and retained-state fingerprints. Rehash before use. Confirm backups,
   actual owners and ACLs, all guards, primary key, timeouts, trigger order and
   a quiet window. Check for other PRM clients and schema changes. The proposal
   extends the existing capability constraint, resolver and two guard functions
   atomically. It preserves prior mappings and grants. Existing role and database
   defaults stay intact. Only the new invoker receives authenticated execution.
2. A controlled administrator must separately review and authorize registration
   of the exact subject for `wave1_rehearse`. The installation admits only the
   pinned, previously unmapped subject for these scoped states. A trusted actor
   cannot promote itself. The renderer emits no registration or promotion SQL.
3. Verify real provider subject, role, capability, schema cache, request size
   and writable READ COMMITTED transaction. Use the supported authenticated
   client in schema `prm` to POST `wave1_exact_pairs`, passing the literal
   contents of `rows.json` in `rows_in`. Disable payload logging and retries.
   The Engine request contains only the approved candidate rows with resolved
   IDs. No Pat bindings, original source keys or contacts travel with it.
4. The existing pair lock guard verifies all seven stored values with both
   source keys and their payload digest. The existing contact guard locks and
   checks professional endpoints. The primary key and a statement trigger
   require the full reviewed UUID set. A direct insert is subject to the same
   limits. Rehearsal always rolls back and returns a negative count via RPC.
   Verify zero drift before a separate independent review of the exact promotion
   to `wave1_commit` and commit request. An accepted commit returns the positive
   count. Reconcile every candidate and retained row through authorized readback.
   On ambiguous outcome stop and reconcile before any further attempt.
5. Use the separately reviewed `close.sql` even after an aborted rollout.
   It waits for table locks, disables the scoped policy, revokes the new RPC
   grant and closes only the matching scoped registration. If a lock timeout
   aborts closure, keep the incident open and verify actual state before retry.
   Verify both access paths are denied, prior identities are unchanged and all
   committed rows remain. Functions and scoped records are retained.

Run `python3 -B scripts/wave1/test_pairs_only.py` against the local disposable
PostgreSQL fixture. It uses synthetic subjects and 15 synthetic pairs, with
separate checks for direct writes, replay under contention and closure. This
proof cannot establish hosted identity, admission or execution authority.
