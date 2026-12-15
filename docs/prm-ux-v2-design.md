# SYSA-721 native calm PRM

## Locked design

Reference inspected: `$HOME/.gemini/antigravity/brain/e2c2e377-5a11-484e-90f5-e40462e719eb/scratch/prm-walkthrough/index.html` (host user home; pod HOME is isolated). Rebuild in React inside the existing PRM module. No OpenSpec root exists; do not initialize one. Architecture and regression critics passed before dispatch with the constraints in the task.

Personal, Strategic, Hubs, Dedupe are the four exact section labels. The quiet top navigation and left people list frame a generous, left-aligned reading canvas. Inside a selected contact, Brief / Intro Paths / Public Intel are mutually exclusive keyboard tabs. Desktop uses a 17rem list; mobile stacks a bounded list above the reading canvas. No pills, metrics, invented quality claims or research actions. Native system/Inter typography: 15px body, 28px contact heading, 16px section heading. Color tokens: paper #fafaf8, surface #ffffff, ink #162422, muted #52635f, accent #2d5a4c, rule #e0e6e1. All colors live in one scoped token stylesheet. Design follows the supplied reference; no decorative dashboard cards.

```
Sovereign   Personal  Strategic  Hubs  Dedupe       Search people
People                  Selected person
                        Brief | Intro Paths | Public Intel
                        One reading view
```

First screen asks for a contact. Search/section/contact changes reset the panel to Brief and reset route selection. Loading, error and empty lists never retain old details. `/intelligence` defaults to Strategic and `/dedupe-review` to Dedupe; navigation uses those existing routes.

## Data and privacy

- Personal mounts an isolated component and uses `personal_contacts` (existing bypass); no Engine queries mount. Selected-contact notes/tasks have server filters and defensive client filters. Context and authored notes remain outside the timeline. Existing Pat-authored note/task contracts contain no imported-message field; no activity/private message feed is fetched or rendered.
- Last touch is unknown. The empty timeline contains no inferred timestamps or private text. A future date/channel/cadence-only feed belongs to the owner; this build adds no schema.
- Public Intel requires exactly `public_source`, a validated HTTPS URL without credentials, and an excerpt bounded to 280 characters. Unknown/private rows, citations and raw errors are never displayed.
- Ordered routes retain contact IDs and edge types. Only matching relationship endpoints AND edge type can establish verification. Symmetric relations match in either direction; `intro_confirmed` remains directed. Missing/false evidence is dashed and labelled unverified. No evidence blobs are rendered.
- Hubs uses a separate bounded cross-target query. Group by primary connector, deduplicate target IDs, exclude direct connector=target routes. Counts describe loaded unique targets only, never complete coverage. Target opens Strategic Brief.
- Read persisted dismissals and decisions before rendering actionable rows. Compare canonical parsed path signatures, target IDs and candidate versions. Narrow RPCs remain unchanged; transport retries retain dedupe version and idempotency key. Successful rows disappear immediately and remain filtered after refresh.

## Implementation tasks and acceptance

1. Run existing baseline tests before UI edits; create this plan and the self-contained mockup.
2. Add scoped tokens and small shared state/privacy/graph helpers. Replace workspace chrome and isolated Personal panel; keep providers/auth/schema/workflows untouched.
3. Implement one ordered route, verified edges, public citations, connector fan-out, reversible link decisions and selected-contact key-date creation.
4. Add meaningful browser regressions for section/detail exclusivity, state reset, Personal query isolation, selected filters, privacy sentinels (including unsafe URLs/errors), edge evidence, target navigation, persisted suppression/retry and key-date writes.
5. Run Vitest, typecheck, build, lint/format; capture Playwright desktop/mobile screenshots and run axe for serious/critical violations. Run gitleaks and osv-scanner if available; report limitations exactly.
6. Commit scoped changes and open PR via gh. No self-review, merge, activation or deployment. Opposite-family Reviewer reviews the final SHA and merges on green CI. Systems SYSA-683 owns activation; Librarian SYSA-574 owns the real starter slice. Live acceptance remains pending both.
