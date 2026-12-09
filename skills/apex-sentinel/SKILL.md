---
name: apex-sentinel
description: Use every time an APEXlang page or component was built, imported or changed, before saying it works — it needs only a browser, a test user and the URL (no apex-sync.json, no sync marker). Confirms it in the running app — verifying an Interactive Grid saves, a modal closes, a workflow transition lands, or a KPI/report renders — before claiming the change works.
---

# apex-sentinel

## Contract

- **Does:** drives the running page in a real browser, as a verified test user, through the archetype's pass criteria — and reads the data side back with SQLcl.
- **Use when:** a page was imported or changed and someone is about to say it works.
- **Decides:** whether each required criterion holds on the running app — never grammar, never sync safety.
- **Output:** a `runtime-result` (`<evidenceDir>/<task>/runtime-<alias>[.<env>].json`): PASS · FAIL · BLOCKED (no browser, login not verified) · UNKNOWN — `references/runtime-result.md`; and, from `scripts/pkg-check.py`, a `package-result` (`package-<alias>[.<env>].json`).
- **Evidence:** per criterion, saved `eval` output or snapshots under `raw/runtime-<alias>[.<env>]/` with their sha256, and SQL reads — saved and written through `framework/scripts/evidence.py`, never by hand.
- **Gate:** Runtime (`framework/GATES.md`) — discipline, no hook; and Package, opt-in per app (`packageGate`) until 1.0.0.
- **Interface:** `scripts/pw.sh [--app <alias>] [--env <name>] login|open|goto|eval|run-code|snapshot|find|…|close-all` (exit 0 · 2 refused / login unverified · 3 recovered on a logged-out page); `scripts/pkg-check.py [--app <alias>] [--env <name>] [--task <id>] <file-or-dir>…` (exit 0 PASS · 1 FAIL · 2 BLOCKED · 3 UNKNOWN)

## Overview

`apex validate` proves **grammar**. `apex import` loads **metadata**. Neither proves the page **renders or works** — validate doesn't even resolve PL/SQL references (a process can call a package procedure that doesn't exist and still validate; the Package gate below looks it up). The browser is the only gate that proves behavior.

**Principle: a change isn't done at "import succeeded." It's done when you've driven the running page in a browser and watched the expected behavior happen.**

This skill is the runtime verification gate for the APEXlang loop. It does **not** export/validate/import — that's Oracle's APEXlang skills (`apexlang-compile`, `apexlang-deploy`). It pairs with `apexlang-architecture`: each check here confirms the behavior a construction recipe there promises (an editable IG routes writes through its package; a duplicate raises a *friendly* error; a modal closes; a KPI renders a number).

Oracle's 26.1 `apexlang-generation` ships its own post-import check (`apexctl runtime verify-ui`; 26.2 ships none), but it is **off by default, never blocks a successful import, and through the CLI only fetches the page's HTML** — it does not replace this gate (`references/oracle-verify-ui.md`).

**REQUIRED SUB-SKILL:** Oracle's APEXlang skills for the (re-)import, behind `apex-sync-guard`. **PAIRS WITH:** `apexlang-architecture`. **REINFORCES (optional, if installed):** `superpowers:verification-before-completion`.

## Prerequisites — hard, this skill does NOT degrade gracefully

The browser IS the gate. This skill requires a **browser-automation tool**. Prefer the first available backend:

1. **Playwright CLI** through `scripts/pw.sh` keeps the authenticated browser session, saves snapshots as YAML and configures TLS for self-signed APEX instances.
2. **A browser-automation MCP** — Playwright MCP is the reference; any MCP exposing navigate / accessibility-snapshot / click / type / dialog-handling works. A legitimate fallback, but its TLS bypass and snapshot settings are **server-launch flags you cannot change mid-loop** — restart after changing TLS settings.

Also requires **SQLcl** (`sql -name <conn>`) for the data-side confirmation.

**Step 0 — before the loop:** resolve a **launcher**, not a binary. `which playwright-cli` is **not** the test — the CLI is very often available only through `npx`, and stopping at a missing global binary is the single most common reason this skill ends up on the slower MCP path:

```bash
# prints the resolved launcher, or nothing if the CLI genuinely cannot run
command -v playwright-cli >/dev/null 2>&1 && playwright-cli --version >/dev/null 2>&1 \
  && echo "playwright-cli" \
  || { npx -y @playwright/cli --version >/dev/null 2>&1 && echo "npx -y @playwright/cli"; }
```

Branch on the **exit code, never on the output text** — npx prints an "update available" banner that reads like a failure but is not one. `scripts/pw.sh` already does exactly this; just use it. Only if that probe resolves nothing may you fall back to a browser MCP.

If **neither** backend is available, **STOP and report**: "runtime verification impossible — no browser automation available." Do **not** substitute `apex validate`/`import` as proof of behavior; they prove grammar/metadata, not rendering. Faking verification is the exact failure this skill exists to prevent — so here, absence of the tool means *abort*, never *degrade*.

### Operation vocabulary

This skill names browser operations generically — navigate, login, snapshot, screenshot, click, type, fill form, eval, run code, handle dialog, wait — and maps each to the Playwright CLI (through `pw.sh`) and to Playwright MCP in `references/operations.md`. `pw.sh` is safe to call repeatedly and from any directory: it pins the workspace (one per project and app), resolves the launcher, and reuses the live session instead of restarting the browser. A backend with screenshots but no accessibility snapshot still verifies — slower. The browser itself is mandatory.

## Snapshot diet — why verification feels slow, and how not to

A full accessibility snapshot of an APEX page is tens of thousands of tokens; a check needs a handful of facts. **Ask the page with `eval` and the APEX JS API** (`apex.region(…).call('getViews').grid.model.getTotalRecords()`, `apex.item('Px_Y').getValue()`, `#t_Alert_Notification`), **snapshot only to discover refs** (and Grep the YAML on disk, never read it whole), **batch fixed sequences** (login, the IG add-row dance) into one `run code` round-trip, and **assert cheaply** (`pw.sh find <text>`, a wait for text). See `references/snapshot-diet.md`.

## The loop

Use the observed outcome of each step as the starting point for the next. Keep the same browser session and row identity throughout a journey.

1. **Establish the starting state.** Select the archetype below and its criterion IDs. Log in as the intended test user (`setup.md` §2), navigate with the verified session, and confirm the page, role and record needed for the action. For a write, capture the initial SQL value or count when the assertion depends on a before/after comparison.
2. **Exercise one transition.** Perform the user's action and assert its immediate result in the browser: the expected row appears, the dialog closes, or an invalid submission leaves the form open with a useful error. Use that observed state to choose the next action from the archetype checklist.
3. **Continue from the resulting screen.** For example, after a rejected save, correct the value in the open form and submit it. When saving or cancelling shows a success notification, use the [post-save mobile tap check](../apex-ux/references/by-hand.md#ux-reflow-320-and-375-px) while it is visible and verify the destination. Navigating directly to the destination would skip the interaction being checked.
4. **Confirm the data outcome.** For a write, read back the same row or business key with SQLcl. For a rejected write, check that the protected value or count stayed unchanged. For a read-only journey, use the archetype's display or navigation assertion.
5. **Record and branch.** Save the observation for each criterion in `references/runtime-result.md`. If an assertion fails, preserve the symptom and evidence. Mark unexercised dependent criteria NOT_RUN; continue independent checks where their starting state still holds. For a fix within scope, rebuild and sync, then repeat the affected journey from a verified start, with the values that passed before the fix. If a prerequisite is unavailable, report the blocker.

## Checks (by archetype)

| Page archetype | Check |
|---|---|
| Editable Interactive Grid | `checks/editable-ig.md` |
| Master + create/edit modal | `checks/modal-crud.md` |
| Full-page / drawer form | `checks/form-page.md` |
| Split view (list or tree + detail) | `checks/split-view.md` |
| Browse & faceted search | `checks/browse-search.md` |
| Workflow / state transition | `checks/workflow-state.md` |
| Calendar | `checks/calendar.md` |
| Dashboard / analytical report | `checks/dashboard-report.md` |

**Read `setup.md` before any check** — base-URL/TLS resolution, login, session preservation, and IG inline-edit mechanics are non-obvious and block everything.

## The Package gate — no browser

Where the app sets `packageGate`, run `scripts/pkg-check.py --app X [--env E] --task <id> <the .apx files or directories>` after Validation and before Sync. It reads, with `SELECT`s only, whether the packages and procedures the `.apx` names (`invokeApi` processes and workflow activities, named-notation calls in its sql/plsql blocks) exist in the app's parsing schema, are `VALID` with no compile error, and declare the procedure called: criteria `PKG-EXISTS`, `PKG-COMPILED`, `PKG-PROC-EXISTS`, all three needed for a PASS. It never runs DDL or recompiles; a `protected` environment may be read. FAIL: absent or broken. UNKNOWN: `INVALID` with no error to read, not visible to the session's user, a synonym, a name it cannot follow: compile through your usual database path and run it again, never read it as PASS. BLOCKED: nothing to look up, no SQLcl, no connection, the app not in the database yet. PASS is not "the PL/SQL is right": the walkthrough above is. Criteria, reasons and limits: `checks/package.md`; connection: `setup.md` §5.

## Prefer non-mutating checks

Verify the **rejection/negative path** first (duplicate code → error, illegal transition → blocked): it exercises the full write path + business rule **without persisting test data**. When you must write, use an obvious throwaway value and clean up; confirm the DB with SQLcl (`sql -name <conn>`) — UI "saved" and the row existing are two different claims.

## When NOT to use

- Backend-only changes with no page to drive (pure PL/SQL or view work) — there's nothing to render (the Package gate still reads the names a `.apx` calls, and a change naming none is `--skip package:<reason>`).
- No running instance reachable — see Prerequisites; stop and report, don't fake it.
- Grammar / validate / import / round-trip questions — that's Oracle's APEXlang skills.
- Generic "did I finish?" checks with no APEX runtime — that's `superpowers:verification-before-completion`.

## Relationship to `apexctl runtime verify-ui`

Oracle's opt-in post-import check fetches the page's HTML through the CLI and reports diagnostics; it never drives the UI and never fails an import. Keep it if your team runs it — and still run this loop before saying the change works: "reported no findings" is not "I saw it save" (`references/oracle-verify-ui.md`).

## Red flags — you have NOT verified

- You answered "done / it works" after `validate`/`import` without opening the browser.
- **You changed the URL's scheme, port or host to get past a cert or connection error** — e.g. dropping to `http://…:8080` because `https://…:8443` threw `ERR_CERT_AUTHORITY_INVALID`. That verifies a different transport than the one under test, and hides exactly the class of defect (mixed content, secure-cookie, proxy-only rewrite) that only appears on the real one. Fix the backend's TLS setting (`setup.md` §1) or stop and report.
- You asserted on an optimistic client state without a reload or a SQL read.
- You saw "an error appeared" and stopped — without checking it's the *right*, *friendly* error (a raw `ORA-NNNNN:` prefix leaking to the user is a defect, see `checks/editable-ig.md`).
- You only tested the happy path; the rejection path is unverified.
