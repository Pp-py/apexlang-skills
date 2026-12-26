---
name: apexlang-delivery
description: Use when a change to an APEXlang app is to be delivered and called verified — to run the framework's gates in order for one task (Architecture, Validation, Package, Sync, import, Runtime, Security, UI), read what each produced, and write the task's verification-manifest; and whenever someone asks whether a task is done.
---

# apexlang-delivery

## Contract

- **Does:** orchestrates the other skills' gates for one task, in `framework/GATES.md`'s order, and records the outcome as a `verification-manifest`. It adds no rule of its own (P2, P6).
- **Use when:** a change is to be delivered; before anyone says a task is verified.
- **Decides:** nothing about the app. Each gate's verdict is its owner's; this skill reads them, judges whether they are valid and fresh, and aggregates the required ones.
- **Output:** `<evidenceDir>/<task>/manifest.json` (`framework/schemas/verification-manifest.schema.json`), its status the worst of the required gates.
- **Evidence:** the manifest cites every result it read by path and sha256, and Validation by the compiler's command, exit code and words; nothing of its own.
- **Gate:** none — it is the consumer of all seven (`framework/GATES.md` §The orchestration contract); it may skip a gate only as `required: false` with a reason.
- **Interface:** the agent runs each gate with its owning skill, passing `--app` (and `--env`) and `--task`; then `python3 scripts/delivery.py --task <id> [--app X] [--env E] [--base <rev>] [--route <type>] [--skip <gate>:<reason>]… [--exit <gate>[/<producer>]:<code>]… [--page <page>[:dialog]]… [--run <id>]` writes the manifest and says the next step. Exit 0 PASS · 1 FAIL/CONFLICT · 2 BLOCKED · 3 UNKNOWN · 4 NOT_RUN.

## Route the request before starting the loop

Preview delivery with [delivery.py --plan](references/gate-commands.md). Route by outcome and affected behavior.

| Requested outcome | Start here | Finish when |
|---|---|---|
| Explain, review, or diagnose existing work | Inspect the relevant source and available evidence. For a stale or incomplete delivery, inspect its task manifest and the producer it names. | Answer the question with findings and coverage. |
| Build or fix locally | Use Oracle's version-specific skills for page construction. For a write or rule change, use Architecture to choose native CRUD or a package. Follow shared components and package callers to identify affected pages. | Deliver the local change with the checks actually performed. |
| Verify a running behavior | Use Sentinel for the affected journey. Include focused UX observations for a changed interaction and Security for a change to access or data scope. | Report the observed behavior and its limits. |
| Deliver a change or certify the task as verified | Classify the change (below) and follow its route, with its app, environment, affected pages and configured gates. Prefer the guard's eligible file-import command in DEV. | The manifest explains each required verdict and exclusion. |

To deliver, classify the change by what it touches, and follow that route's file:

| Change type | Touches | Route |
|---|---|---|
| `docs` | Markdown only | [routes/docs.md](routes/docs.md) |
| `ui` | labels, regions, templates, layout | [routes/ui.md](routes/ui.md) |
| `rule` | processes, validations, code, conditions, format/required/default, packages, pages added or removed | [routes/rule.md](routes/rule.md) |
| `access` | authorization, authentication, escaping, protection, session state | [routes/access.md](routes/access.md) |
| `full` | a new app, `apex-sync.json`, anything not understood | [routes/full.md](routes/full.md) |

Pass the type as `--route` with `--base <commit before the task>`: `delivery.py` reads the type from the diff,
raises yours to it when the diff needs more (never lowers it), and leaves out the gates the type does not need
(`excludedBy: "route"`) — opted-in ones too: `packageGate` for `ui`, `sec-probe` for `ui` and `rule`.
Without `--route` (or without `--base`) every gate stays required: `--base` alone only reports the type. A change that mixes types is best split, one task per type: `--plan` lists the groups (`split`).
`scripts/ledger.py` reads every task's manifest into one row each — change type, controls, status, the sequence
the gates completed in and whether it is the route's — and writes `<evidenceDir>/ledger.csv`.

When a build request also asks for delivery, continue into the delivery loop. Reuse valid evidence for the same task, run, destination and source. Use the manifest's first outstanding gate to resume interrupted work. Routing chooses work and owners; it never authorizes a skip, import or promotion.

## The loop — one task

**No `apex-sync.json`, or sync marks forbidden?** Only Sync and `record-sync` need them: skip those two with the
reason and continue. Run Sentinel, Security and the focused `apex-ux` audit: scans take a source dir, browser
checks `pw.sh login <url>` with `$APEX_TEST_USER`/`$APEX_TEST_PASSWORD`; without `--task` nothing is written.
Never drop the checks because one gate cannot run.

Pick a task id (`T-42`) and use it for every command; run the route's steps in its `Sequence:` order
([full](routes/full.md) has every command, preflight included). After each gate, run `delivery.py`: it reads the
task dir and prints the next gate to run, or the gate to stop at.

Around the build, on the `ui`, `rule` and `full` routes: `apex-style`'s
[Dispatch](../apex-style/SKILL.md#dispatch) before it and [Evaluate and fix](../apex-style/SKILL.md#evaluate-and-fix)
after it, before Validation: numbered steps of those routes. Not a gate: it never blocks and is not in the manifest.
With `--base` and a guide, `delivery.py` repeats the check and lists what deviates on stderr: a net for a skipped
step, too late to be the step (a fix there makes every result stale).

### Rehearse, then record

Any fix to the source makes every result stale, so find the fixes before recording evidence:

1. **Before the first import:** the static scans the route reads (`arch-scan`, `sec-scan`, `plsql-scan`, `ux-scan`;
   `--plan` prints them ready to run in `parallelLocalWork`), with the style check. They need no database.
2. **After the import, before capturing Runtime:** when the app sets `uiGate`, `ux-check.py` on each changed page.
3. Fix it all in one round, import once more, and only then run the gates with `--task`.

Without `--task` these runs leave no result: a rehearsal is never evidence, and every gate still runs after it.

Optional (GAP-14): `export APEX_RUN_ID=<id>` (letters, digits, `.`, `_`, `-`; up to 64) before the first
producer, then `delivery.py --task <id> --run <id>`: a result written without that id is `NOT_RUN` (stale);
`--run` alone labels nothing. A new attempt takes a new id and reruns every required producer.

Never import outside the guard: only a fresh `check-import` PASS (or `deploy`) opens the import, never into an
environment the user did not name or a `protected` one; Validation's PASS is exit 0 **and** `Validation successful`.

Command and artifact lookup: [gate commands](references/gate-commands.md).

## What `delivery.py` reads, and how

Per gate, the files its producer writes in the task dir (the script's header lists them). Each
is validated against the core's schemas with `jsonschema`, which this skill **requires**
(`apt install python3-jsonschema`, or `python -m pip install jsonschema`): without it, or without
`framework/schemas/`, `delivery.py` stops `BLOCKED` (`NO_JSONSCHEMA`, `NO_SCHEMAS`) and writes no
manifest — there is no weaker check. The result must also be **fresh**: made for this task, on the
working tree as it is now (`GATES.md` §Freshness). Invalid → `UNKNOWN`. Missing or stale → `NOT_RUN`: a change to
any file but Markdown (notes: write them any time) — `apex-sync.json` included — makes the earlier
results stale, and they are run again. Package, Security and UI are required only when the app opts in (until 1.0.0).
The Runtime gate reads two results, `runtime-<key>.json` and `sync-<key>-record-sync.json`, and is `NOT_RUN`
when `record-sync` is missing, is not `operation: record-sync`, or when the walkthrough's verdict (`context.timestamp`)
is earlier than the `record-sync`'s (the same second is in order; a timestamp that cannot be read as a UTC time is
`UNKNOWN`). Only the runtime result is marked stale; `--exit runtime:<code>` speaks for it alone. The Sync gate stays
`check-import` alone: its PASS is what authorizes the import, so it cannot wait for the `record-sync` that follows it.
A valid, fresh result must also be *this destination's*: its `operation` or `scope`, `app.appAlias`
and, for Package, Sync, Runtime and the runtime scopes, `app.environment` and `app.appId` must match what
the file's name stands for; otherwise it reads `NOT_RUN` ("misfiled"), never PASS. The UI gate
reads exactly the page files `--page` names, each valid, fresh and with its own `runtimeUrl`
naming that page (a copy of another page's result is misfiled); a repeated or malformed
`--page` stops `BLOCKED` (`BAD_PAGE`). Other `ui-<key>-runtime-*.json` in the task still count in
the gate's worst status. `--skip ui:<reason>` skips the whole gate and wins over `--page`; a page is never skipped.
A gate that is not required carries `excludedBy` in the manifest (`config`: the app did not opt in; `skip`: `--skip`; `route`: the change type does not need it),
and stderr ends the gate list with `not evaluated: …`: read it before reporting a PASS. Every manifest lists the Package gate (`required: false` unless
the app sets `packageGate`). Setting `packageGate`, `securityGate` and `uiGate` to `true` at the top of
`apex-sync.json` is already the profile that requires all three.

## A pipeline

[`docs/examples/ci/apexlang-static-gates.yml`](../../docs/examples/ci/apexlang-static-gates.yml) runs the five
static scans on each pull request: green is the static scopes holding, never a verified task.

## What a PASS here does not establish

Anything its gates do not (each gate's "PASS does NOT establish" row); that a gate the user
skipped did not matter; that the pages declared with `--page` are all the pages the change touched
(your declaration, not a diff); that the import ran (a `record-sync` PASS records a syncpoint after a fresh
check — it also passes after an omitted import, and after an export, which writes the same file); that the walkthrough
was observed after the import (its timestamp is when the verdict was written, to the second); anything about another app, environment or task. `delivery.py` sees
files, not commands: pass a gate's exit with `--exit <gate>:<code>` whenever you just ran it —
a result it did not leave is then `BLOCKED` (exit 2) or `UNKNOWN`, and a result whose command's
exit disagrees with it is `UNKNOWN`; without `--exit`, a missing result reads `NOT_RUN`; one producer:
`--exit security/runtime:2`, `--exit ui/runtime-<page>:1`.

## Red flags — stop

- Importing because "the checks passed earlier" — the Sync PASS is minutes old at most, and for the LOCAL it compared.
- Calling a task verified on anything but `delivery.py` exit 0.
- Writing or editing a result, the manifest, a marker or a ref by hand; `record-sync --force`.
- Re-running a gate until it passes without saying it was re-run.
- Running `record-sync` again after the walkthrough was written, or `--skip runtime:<reason>` to get past a missing `record-sync` on a task that did import.
- Promoting an advisory (the 26.1 lint, `UX-AXE-MINOR`, `UX-ORACLE-OWNED`) to a verdict, or a verdict to an advisory.
