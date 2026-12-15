# PRM migration input (planned)

This directory is intended to become the sole PRM migration input. No fresh SQL
exists here yet. The authoritative design contract is
[PRM-COLUMN-CONTRACT.json](../../docs/PRM-COLUMN-CONTRACT.json), which is not
implemented and remains pending independent repository review.

Upstream `supabase/migrations/` and `supabase/schemas/` remain archival inputs for
the PRM design until the next increment changes executable CI staging. This
README does not change existing executable migration paths or implement config
isolation; those changes and their synthetic verification are still pending.
Do not treat this directory's presence as proof of isolated execution.
