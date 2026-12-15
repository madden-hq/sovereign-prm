# Chief DXD handoff: PRM Pattern B contract v1

From: Systems. To: Chief DXD, internal DXD consumer owner.
Authority: SYSA-571 / SYSA-561. V1 documentation only.
Status: handoff content; delivery and acceptance receipts live in SYSA-571.

We offer the consumer side of the [PRM IR bridge contract](IR-BRIDGE-CONTRACT.md).
Review the exact merged contract commit named in the delivery receipt.
The six-field payload covers committed transitions into
`Partner_Pitch_Data_Room` and `Wired`; the contract defines HMAC-SHA256 raw-byte
signing, a 300-second-old/30-second-future delivery window, durable event
deduplication, per-deal ordering, bounded retry and key rotation.
A [public synthetic fixture](IR-BRIDGE-PUBLIC-FIXTURE.json) is included.

The producer remains in the personal `prm` schema. DXD owns a separate receiver,
database and Auth boundary; it receives no PRM credential or reverse route.
No endpoint, key, consumer, invitation or shareholder record is created by
this handoff. Edge Functions, Papermark and IR portal code remain V2 until
Chief DXD accepts the contract and owns the scoped consumer work.
No DXD repo, DXD Paperclip issue or OneDrive write is part of Phase 4.

Please record acceptance or proposed changes against the exact contract commit:

- Receiver destination and ownership, durable inbox/effect idempotency, ordering
  and reconciliation behavior.
- Explicit recipient and entity selection. Current deal contact arrays and
  nullable company references do not uniquely identify these facts.
- Structured USD commitment provenance and instrument choice. Current bigint
  `amount` has no declared currency/commitment semantics and no instrument
  column exists; neither is inferred from notes or categories.
- Key custody/rotation and synthetic negative proof of no consumer route into
  PRM, before any later activation.

Delivery is an offer, not acceptance. Acceptance is not deployment or a grant
to send as Pat, spend money, move funds or change legal records. Existing
business verification and invite approval requirements continue to apply.
