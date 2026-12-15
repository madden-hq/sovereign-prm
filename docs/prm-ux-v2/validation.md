# SYSA-721 validation and handoff

This is synthetic local verification of the native PRM UI, not live acceptance.
All source changes are confined to the PRM module, tests/docs and the axe-core test dependency. Provider, database, auth, activation and workflow files are unchanged.

## Commands and results

| Check | Result |
| --- | --- |
| Baseline `npm run test:unit:app -- --run src/components/atomic-crm/prm/PrmWorkspace.test.tsx` | 4 passed before UI edits. First attempt lacked Chromium; installed into worktree-local node_modules cache and reran successfully. |
| Final focused PRM browser regressions | 16 passed. Covers sections, one detail view, contact/search/section resets, query isolation, selected-contact filtering, privacy sentinels/unsafe citations, endpoint/type verification, hub targeting, persisted dismissal/decision filtering, retries, key-date payload, loading/error/empty and mobile keyboard/overflow. |
| `npm run test:unit:app -- --run` | Initial parallel run: 98 files passed, 4 failed; 1,086 tests passed, 14 failed, 1 skipped. Three browser suites reported interception-probe errors; two circuit-breaker tests timed out. This run is not a pass. |
| Serial rerun of the three affected browser suites | All 35 tests passed (`--maxWorkers=1 --no-file-parallelism`). |
| Full serial Vitest rerun (`--maxWorkers=1 --no-file-parallelism`) | 102 files passed; 1,100 tests passed, 1 skipped; no unhandled errors. This is the successful full-suite result. |
| `npm run typecheck` | Passed. |
| `npm run build` | Passed. Existing Vite/Tailwind sourcemap/config-loader warnings remain. |
| `npm run lint` | Passed; existing ESLint ignore-file deprecation warning. |
| `npm run prettier` | Passed across repository files after formatting scan JSON. |
| `npm ci --dry-run --ignore-scripts` | Passed: manifests/lockfile support clean installation. Only axe-core is added; no runtime dependency upgrade. |
| `PLAYWRIGHT_BROWSERS_PATH="$PWD/node_modules/.cache/ms-playwright" npx playwright test --config e2e/prm.config.ts` | 4 passed on final direct axe-core harness. 17 desktop/mobile/state screenshots; zero serious/critical axe violations across captured views. Initial mobile axe traversal exceeded 30s under concurrent test load; test limit is now 60s. |
| Gitleaks 8.30.1 | Source/test/docs/lockfile text streamed through `gitleaks stdin --redact`; no leaks. Empty report in `gitleaks.json`. This is a scoped content scan, not a historical repository scan. |
| OSV Scanner 2.7.1 | Executed against final package-lock.json (1,160 packages). Nonzero findings: 8 unique advisories across 7 package versions (11 package/advisory pairs). Every affected version already exists in the baseline lockfile, checked programmatically. See `osv.json` and `osv-baseline-comparison.json`. No vulnerability-free claim. |

Browser test runtime uses Chromium installed under `node_modules/.cache/ms-playwright`; set `PLAYWRIGHT_BROWSERS_PATH` as shown. The e2e harness has an isolated Vite configuration, injects a synthetic provider/RPC implementation only there, and never connects to Supabase. Persistence tests reload the browser against synthetic local storage; they do not establish remote live persistence. The existing narrow RPC contracts are unchanged.

## Artifacts

- Design: `../prm-ux-v2-design.md`
- Self-contained responsive design mockup: `../prm-ux-v2-mockup.html`
- Actual React screenshots: `screenshots/desktop-{first,brief,paths,public-intel,hubs,personal,dedupe}.png`, matching `mobile-*.png`, plus `desktop-{loading,error,empty}.png`.
- Ready-to-use PR description: `pr-description.md`.

## Publication and next gates

GitHub CLI publication is blocked in the isolated pod: `gh pr list --repo madden-hq/sovereign-prm --head pod/sysa-721-prm-ux-v2 ...` returned exit 4 requesting authentication; `gh auth status` reports no logged-in GitHub host. No credentials were read/copied from another home and no alternate transport was used. Mission Control Owner must restore the pod's authorized GitHub writer binding, then publish this branch and create the PR with `gh` using the prepared description. PR number/URL and CI status are unavailable until then.

Native opposite-family Reviewer must review the final head SHA; merge requires green CI. No merge or self-review was performed. Systems owns activation/deploy SYSA-683; Librarian owns the real starter slice SYSA-574. Live acceptance remains pending both.

Mission Control Owner owns coordination of the future touch feed with Systems/Librarian. It must expose only date/channel/cadence metadata and must not reinterpret `last_seen`, `source_at` or `computed_at` as touch evidence. Current touch history stays explicitly empty. There is no timeline schema or private-message rendering.

Contact, note, route, relationship and decision reads are bounded. Hubs discloses incomplete coverage, missing relationship evidence stays unverified, and incomplete dismissal/decision reads withhold actionable rows. Hub targets outside the loaded contact set show an honest unavailable message rather than a nonfunctional contact action.

## Reviewer round 2 delta

Restored the `Sovereign PRM` heading required by existing onboarding, search and task E2E specs; added that accessible-heading assertion to the focused PRM suite. The default Playwright configuration excludes the synthetic `prmWorkspace.spec.ts`; its dedicated configuration still discovers all four scenarios. The OSV source path is now relative, preserving the recorded findings.

Fresh delta checks: all 16 focused browser tests passed; changed TypeScript passed ESLint and formatting; default Playwright discovery targeted at `prmWorkspace.spec.ts` correctly reports zero tests, while `--config e2e/prm.config.ts --list` reports four. A full default discovery attempt is blocked locally by the existing hosted-CI-only fixture guard. The database E2E result must come from hosted CI; no Engine Docker stack or fixture-guard bypass was used. No P1 findings appear in the round-1 GitHub review. The nonblocking Hubs wording and bounded path pagination notes remain follow-ups.

## Mobile search correction

Restored the existing mobile `GlobalSearchButton` with its icon variant in the PRM header. The focused suite now mounts the real search component in its normal admin/query context and verifies that the mobile Search trigger opens and closes the search drawer before exercising the contact tabs and overflow check. No global-search specs or fixture guards were weakened.

Fresh checks: the PRM suite and shared GlobalSearchButton suite passed together (42 tests, two files); typecheck, changed-file ESLint, formatting and diff checks passed. Hosted CI must still verify the actual database-backed mobile global-search scenario. Two independent HOLD verdicts require escalation to Shogun under the merge standard before further review/merge; live acceptance remains pending Systems reactivation and starter-slice integration.
