# SYSA-721: Native calm Sovereign PRM

Replace the crowded PRM overview with Personal, Strategic, Hubs and Dedupe. A selected contact shows exactly one of Brief, Intro Paths or Public Intel. Introduction routes retain their recorded order and mark ties verified only when endpoints and relationship type match. Hubs groups loaded unique targets under their connector and opens each loaded target's Brief.

Personal mounts no Engine-query components and scopes notes/tasks to the selected contact. Touch history remains explicitly empty. Public Intel filters to bounded public excerpts with validated HTTPS citations. Dismissals and reversible dedupe decisions use the existing narrow RPCs, filter persisted decisions and retain version/idempotency keys on retry. Personal key-date creation is preserved.

Design and first-screen/drill-down mockup were written before UI code. Desktop/mobile screenshots, validation notes, vulnerability findings and a synthetic Playwright harness are in `docs/prm-ux-v2/` and `e2e/prm*`. Only `axe-core` is added as a test dependency.

## Validation

See `docs/prm-ux-v2/validation.md` for exact commands, results and the initial parallel-run failures. The final implementation has 16 focused browser regressions and four Playwright scenarios; desktop/mobile axe checks reject serious/critical violations. Typecheck, build and ESLint run against the existing app configuration. Gitleaks scanned source/test/docs/lockfile content. OSV findings occur at package versions already present in the baseline lockfile; the tree is not vulnerability-free.

## Gates and limits

Synthetic verification only; bounded lists honestly disclose incomplete coverage. No database/provider/auth/activation/workflow changes, real-data imports, deployment or merge. Mission Control Owner coordinates any future date/channel/cadence-only touch feed with its data owners; no timeline schema is added here.

Native opposite-family Reviewer must review the final SHA; merge requires green CI. Systems owns SYSA-683 activation/deploy and Librarian owns SYSA-574 real starter slice. Live acceptance remains pending both dependencies.
