# PRM to DXD IR promotion contract v1

Status: V1 documentation contract; V2 implementation and consumer acceptance pending.
Owner: Systems (producer boundary); offered to Chief DXD (consumer owner).
Authority: SYSA-571, parent SYSA-561 plan revision 5, 15 December 2026.
Schema baseline: accepted main `42dae7e71ee67143baee560a5e6acffa664ace94`.
This document creates no endpoint, key, outbox or consumer.

## Scope and authority

V1 delivers this contract and an internal handoff. Producer/consumer code,
Supabase Edge Functions, Papermark and IR portal work belong to V2 after Chief
DXD accepts the exact reviewed contract. Acceptance of this document is not
activation, an external send grant, money movement or a legal commitment.
The accepted Phase 1 schema is the mapping baseline below. A production
exporter needs a separately reviewed implementation and resolved business mappings.

Use the isolated personal `prm` schema in the existing Madden Brain project,
per accepted docs/SHARED-PROJECT-ISOLATION.md and the parent revision 5 amendment.
Do not create a project, change shared Auth, or export PRM access to DXD.
DXD keeps its own database and Auth boundary. No consumer gets PRM database,
service-role, Auth, SQL, RPC or backup credentials, and this protocol supplies no
network path into PRM tables. The current absence of an implemented bridge is
not proof that future network isolation has been tested.

```mermaid
flowchart LR
  P[Personal PRM: prm schema] --> O[Future constrained outbound producer]
  O -->|HTTPS + signed minimal event| C[Future DXD-owned receiver]
  C --> D[DXD-owned durable inbox and reviewed consumer]
```

Only outbound event data and a bounded acknowledgement cross this boundary.
The sender never follows acknowledgement URLs, redirects or receiver-supplied
commands. No callback, inbound telemetry or reverse PRM write route is included.

## Events and exact business payload

An event describes a committed transition INTO either exact stage:
`Partner_Pitch_Data_Room` or `Wired`. Re-saving the same stage emits nothing.
An aborted transaction emits nothing. A future producer must capture the event
atomically with the committed source transition, or demonstrate an equivalent
durable, reconciled change feed before activation. No database trigger or Edge
Function is created in V1. Backfill/manual replay is separately scoped and
must preserve the original event identity.

The six-field `payload` has no optional or unknown properties:

| Field | Wire type and rule |
| --- | --- |
| `deal_id` | Positive base-10 string, no leading zeros; preserve bigint precision. Maps to the accepted canonical `prm.deals.id`, never an email/name match. Confirmed by the accepted column contract. |
| `investor_email` | One nonempty business contact email, max 254 UTF-8 bytes. Validate as a single mailbox; no recipient lists, display-name wrappers, controls or private evidence. Preserve the chosen source address; identity dedupe is not this protocol. |
| `entity_name` | Nonempty legal/entity display name, max 200 Unicode code points, no controls. A name is display data, not a legal identity assertion. |
| `stage` | Exactly `Partner_Pitch_Data_Room` or `Wired`, case-sensitive. |
| `committed_amount_usd` | `null` at data-room stage if unknown; otherwise a canonical nonnegative decimal string with exactly two fractional digits, no exponent/comma/sign and at most 15 integer digits. `Wired` requires a known strictly positive value. Never a JSON float. |
| `instrument_type` | `null` at data-room stage if unknown; otherwise one of `equity`, `safe`, `convertible_note`, `other`. `Wired` requires a non-null value. These wire codes are offered for Chief DXD acceptance; the current schema has no instrument field. Resolve in V2; do not guess from notes. `other` is an explicit source choice. |

Transmit only these six approved business facts. No message bodies, chunks,
vectors, contact graph, warm paths, family/friend evidence, arbitrary notes,
source credentials or database identifiers unrelated to the deal are allowed.
The two stage flags do not authorize transmission of any extra attachment or
invitation. A source stage is a recorded business assertion, not verification of
funds received, a new legal cap-table record or permission to send as Pat.

## Accepted schema mapping and V2 gaps

Sources: [column contract](PRM-COLUMN-CONTRACT.md), its
[machine-readable columns](PRM-COLUMN-CONTRACT.json), and
[PRM migration](../supabase/prm-migrations/20261215000000_prm.sql).
The inherited `supabase/schemas/` public-schema definitions are not this bridge’s source.

| Wire field | Accepted source and mapping status |
| --- | --- |
| `deal_id` | `prm.deals.id` is an immutable generated bigint; encode its exact positive decimal value as a string. |
| `stage` | `prm.deals.stage` already permits both exact trigger values. Capture the committed before/after transition; `updated_at` alone is not an event log. |
| `investor_email` | `prm.deals.contact_ids` can identify multiple contacts, and `prm.contacts.email_jsonb` can hold multiple addresses. V2 must persist an explicit promotion recipient and single business address; never choose array element zero or emit to every address. Family/friend rows are excluded from this bridge. |
| `entity_name` | `prm.deals.company_id` can reference `prm.companies.name`, but is nullable and does not assert a legal entity. V2 must resolve the intended entity explicitly; never substitute the deal title or infer it from private notes. |
| `committed_amount_usd` | Existing `prm.deals.amount` is nonnegative bigint defaulting to zero. The column contract establishes neither commitment meaning nor currency/unit. It is not an automatic mapping to USD commitment. V2 must establish provenance, currency and units before serialization; unknown is allowed only at data-room stage. |
| `instrument_type` | No dedicated instrument column exists. `categories` and free text are not a substitute. V2 must record an explicit structured choice and Chief DXD must accept its wire mapping. |

Missing/ambiguous required facts stop promotion for owner reconciliation. A
`Wired` stage alone cannot manufacture the amount, instrument, recipient or
entity. This Phase 4 documentation does not change schema, backfill records,
activate a producer, or hold delivery of the documentation on a V2 build.

## Envelope and transport

POST only to the future Chief-DXD-owned HTTPS endpoint with exact path
`/api/webhooks/crm-promotion`, no query string. A hostname is not selected or
provisioned by this contract. Sender pins the reviewed destination; no redirects.
Use TLS certificate validation. Content-Type must be `application/json` with
UTF-8 encoding; no compression. Limit the raw body to 8 KiB before allocation
or parsing. The exact object keys are:

- `schema_version`: JSON integer `1`.
- `event_id`: lowercase UUID, stable for the logical event and every retry.
- `sequence`: positive decimal string without leading zeros, contiguous per
  deal across emitted qualifying events, starting at `1`. Persist atomically
  with event creation; no caller-selected resets.
- `occurred_at`: immutable UTC RFC3339 timestamp with exactly millisecond
  precision, e.g. `2026-12-15T00:00:00.000Z`, recording source commit time.
- `payload`: the exact six-field object above.

Reject unknown/duplicate keys, invalid UTF-8, nonfinite values, unsupported
versions and missing/null values except the two explicitly nullable fields.
The producer serializes once to immutable UTF-8 body bytes and retains them
for retries. Object order/whitespace is not canonicalized by the receiver:
verify the original raw body, then parse. Even equivalent JSON has different
signatures if its bytes differ. A [public fixture](IR-BRIDGE-PUBLIC-FIXTURE.json) is stored beside this contract with
fully synthetic example.invalid data and a public test key.

## Signing headers and input

Exactly one occurrence of each header is required (header names are
case-insensitive; duplicate/coalesced values refuse):

| Header | Value |
| --- | --- |
| `X-PRM-Bridge-Version` | Literal `1`. |
| `X-PRM-Bridge-Key-Id` | Exact provisioned nonsecret ID matching `[A-Za-z0-9_-]{1,64}`. |
| `X-PRM-Bridge-Timestamp` | Current delivery time, Unix seconds as canonical positive decimal ASCII, no leading zeros. This is refreshed on each retry. |
| `X-PRM-Bridge-Event-Id` | Same exact lowercase UUID as the immutable envelope. |
| `X-PRM-Bridge-Signature` | Literal `sha256=` plus 64 lowercase hexadecimal characters, no list/truncation. |

With `K` the secret key bytes, sign the following concatenation. Each `LF`
is one byte `0x0a`; there is no extra LF after `raw_body`:

```text
prm-ir-bridge-v1 LF
POST LF
/api/webhooks/crm-promotion LF
header_timestamp LF
header_event_id LF
header_key_id LF
raw_body
```

`signature = "sha256=" + lowercase_hex(HMAC-SHA256(K, signing_input))`.
The key ID and timestamp are authenticated along with the method/path, event
ID and body. Header version must be exactly 1 before selecting this versioned
construction. No secret is put in a URL, body, process argument or log.

The receiver selects only the provisioned key for the exact ID, validates
syntax and computes the full MAC over the raw bytes. Compare fixed-length
MAC bytes with a constant-time comparison. Unsupported/unknown keys and invalid
MACs fail closed; do not fall back to an account, other key or another digest.
HMAC provides integrity/authentication between shared-key holders, not
confidentiality or third-party nonrepudiation. The consumer also holds a signing
secret, so a valid MAC alone cannot prove which holder created an event.

## Replay, order and exactly-once effects

After MAC validation, require delivery timestamp to be no more than 300 seconds
old and no more than 30 seconds in the future relative to receiver UTC. Invalid
or unavailable clock/key/inbox state refuses. Monitor clock offset before
activation. `occurred_at` stays original and is not a replacement for delivery
freshness. Freshly signing a retry does not change its event ID, sequence or
body bytes.

Use a durable consumer-side transactional inbox with unique `event_id`,
body SHA-256, canonical `deal_id`, sequence, and outcome. On the same event ID
and same bytes, return a duplicate acknowledgement without another business
effect. Same ID with different bytes is a conflict, including during concurrent
requests. For a new event, atomically require `sequence == last_sequence + 1`
for that deal (initial last sequence 0). Gaps, regressions, reused sequences
under another ID and concurrent claims refuse/retry for reconciliation.

Commit the inbox and a durable local effect/outbox record in one transaction
before acknowledging acceptance. A crash must resume that record, not generate
a second shareholder or invite. Every downstream handler uses the same event
ID as its durable idempotency key. Keep minimal event identity/digest/outcome
and per-deal high-water state for the deal's lifetime; any later retention
change needs a reviewed protocol/recovery policy. Do not log or store more
personal payload than the accepted consumer data policy permits.

V2 stage handling is owned by Chief DXD. A data-room event can propose consumer
onboarding; `Wired` can propose a shareholder/invite workflow. Neither event
sends an invitation automatically or replaces business verification, grants or
admin approval. Later stage re-entry never silently revokes access, overwrites
accepted legal data, or undoes a prior completed effect; conflict goes to the
owning consumer for reconciliation. No consumer action may call back into PRM.

## Acknowledgement, retries and reconciliation

Responses contain only `event_id` and a bounded status/code; no PII, URL,
credentials, SQL or instructions. Sender checks returned event_id exactly.

| Status | Meaning and producer behavior |
| --- | --- |
| `202 accepted` | Durable inbox/effect-outbox committed; not proof of shareholder creation or invite delivery. Stop transport retries. |
| `200 duplicate` | Exact event already durably accepted; no repeated business effect. Stop transport retries. |
| `400`, `413`, `415`, `422` | Malformed, oversized, unsupported media/schema/business facts. Stop and reconcile; do not mutate a signed event to retry under its old ID. |
| `401` | Invalid MAC/key/freshness. Reconcile configuration/clock; no credential fallback or blind retry loop. |
| `409` | Identity/digest or sequence conflict. Reconcile original events; do not reset/relabel/reorder histories to force acceptance. |
| `429`, `5xx`, network timeout | Bounded exponential retry with jitter, max 24 hours from event creation; retain same immutable event/body/sequence, refresh delivery timestamp and MAC. Honor Retry-After within that bound. |

An uncertain timeout may already have committed. Reconcile by retrying the
same logical event, never inventing a new event ID for the same transition.
After the bound, mark pending-reconciliation and alert the named owner. A later
operator replay needs reviewed scope and retained idempotency evidence.
No response code grants business completion or permission to send as Pat.

## Keys and rotation (future procedure, no key created)

A future separately reviewed activation provisions a dedicated random key of
at least 32 bytes. Reuse neither a Supabase key nor an Auth/JWT/database token.
1Password holds the value; source and receipts hold item/field pointers only.
Producer and consumer each receive only this bridge's required runtime access;
no consumer PRM login is created. Production logs omit signatures and payloads;
record event ID, timestamps, key ID, digest, status and bounded failure code.

For routine rotation: prepare a distinct nonsecret new key ID, securely
provision its value to both owners, prove synthetic verification, then switch
the producer to signing new delivery attempts with the new key. Receiver
accepts old and new IDs for a documented 24-hour overlap; old-key retries can
instead be freshly signed under the new key without changing immutable event
bytes. Retire old verification only after in-flight reconciliation and the
retry bound; read back the active key-ID set, never the values. Rollback within
the overlap selects the existing documented key ID, not another account.

A suspected compromise is different: disable the affected ID immediately,
stop delivery and reconcile possibly forged accepted events. Do not retain a
compromised key for convenience or replay uncertain actions. Key custody,
recovery and readback are jointly owned by Systems and Chief DXD before V2.

## Acceptance and activation evidence

Before an exact version becomes active, both owners must bind the accepted
PR/commit and field mapping to a separately reviewed implementation. Required
synthetic cases: valid vector; UTF-8/raw-byte change; tampered key ID, timestamp,
path, event ID and body; duplicate headers/JSON keys; missing/unknown key;
expired/future delivery; duplicate and simultaneous event; ID/digest conflict;
sequence gap/regression; timeout after commit; crash before/after inbox commit;
rotation overlap and compromised-ID refusal; downstream idempotency; and an
explicit negative proof that the consumer has no PRM credential/network route.
Use no real contacts, message evidence or production secrets in CI artifacts.
A unit vector alone proves no deployed endpoint, replay store or isolation.

This phase’s exit is a source doc PR merged under green CI and exact-SHA
opposite-family independent review, plus proof an internal Chief DXD handoff
was delivered through a supported route. Consumer acceptance is a separate
record: it offers the consumer side and may promote scoped V2 work; delivery
alone never means acceptance or activation. See the
[handoff note](CHIEF-DXD-HANDOFF.md). Actual review, merge and delivery receipts
belong in SYSA-571, rather than being asserted by this source document.

References: [HMAC construction, RFC 2104](https://www.rfc-editor.org/rfc/rfc2104),
[HMAC-SHA256 test vectors, RFC 4231](https://www.rfc-editor.org/rfc/rfc4231), and
[GitHub's raw-payload signature validation guidance](https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries).
The custom headers, window, ordering and business protocol above are this
proposal, not a claim that GitHub's protocol or an RFC defines them.
