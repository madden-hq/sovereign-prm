# PRM migration input (draft, NOT activation-ready)

This directory contains the preserved draft SQL in
[20261215000000_prm.sql](20261215000000_prm.sql). It has never been executed
and is NOT activation-ready. Saving this draft is preservation only, not a PASS
or a ready build. The authoritative design contract is
[PRM-COLUMN-CONTRACT.json](../../docs/PRM-COLUMN-CONTRACT.json); implementation
remains incomplete and pending independent repository review.

Guards, views, RPCs, CI integration, and application integration are still
missing. This directory is intended to become the sole PRM migration input,
but executable migration isolation has not been implemented or verified.

Upstream `supabase/migrations/` and `supabase/schemas/` remain executable paths
and will be isolated in a later increment. This README does not change those
paths or implement config isolation. Do not treat this directory or its draft
SQL as proof of isolated execution.
