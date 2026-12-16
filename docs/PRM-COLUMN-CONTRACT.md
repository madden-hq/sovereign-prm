# PRM column design contract

[PRM-COLUMN-CONTRACT.json](PRM-COLUMN-CONTRACT.json) is the authoritative
19-table, 155-column design inventory for SYSA-601 (parent SYSA-561 Plan revision5).
It is a design contract, not implemented, and pending independent repository review.
The JSON defines column types, nullability, defaults, insert/update ownership,
constraints, views, RPC contracts, omissions, and deferred work.

Writer boundaries are isolated: Pat owns CRM inputs and narrow decision/dismissal
RPCs; Engine owns only the specified derived data; system fields require explicit
spoof guards. Trusted identity/profile provisioning belongs to the controlled
administrative bootstrap. Grants and references must remain within `prm`; application
identities cannot delete rows or cross writer boundaries. Family/friend contacts
allow contact rows and Pat-typed notes only, with no Engine-derived state/evidence.
These are requirements for later implementation, not verified enforcement here.

Production Engine publisher and snapshot activation remain deferred pending a
reviewed atomic generation/retirement contract, including replacement and rank-swap
tests. Table presence or synthetic one-batch positives do not prove publishing.
Engine CRM create/import is not enabled; its create-only RPC contract is deferred.
Inherited admin, signup, storage, inbound email, merge, and MCP routes must remain
disabled and configuration must not re-enable them. This documentation increment
does not implement or verify those route restrictions.

The only current backup path is `$HOME/.foundry-state/prm-backups/`.
Backup activation, ingestion, algorithms, intelligence UI, live exposure, and daemons
remain deferred. No live project action or SQL/application implementation is
included in this increment.

The proposed [Phase 3 successor contract](PRM-PHASE3-CONTRACT.md) specifies
Wave 1 metadata/source-key policies, atomic snapshot generations, exact identities,
Pitch Atom approval evidence and decision pull semantics (SYSA-758). It remains
unimplemented and does not activate SQL, imports or publishing.
