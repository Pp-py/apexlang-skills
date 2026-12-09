---
name: apex-sync-guard
description: Use when about to run `apex import` or `apex export` on an APEXlang app, when the APEX Builder may hold unexported changes (tweaks made directly in the Builder UI), or after discovering lost work following an import/export — detects Builder↔git divergence before either replica gets overwritten.
---

# apex-sync-guard

## Contract

- **Does:** gates every import and export of an APEXlang app behind a Builder↔git divergence check against a recorded syncpoint.
- **Use when:** before any `apex import` / `apex export` — Oracle's `deploy-apex-app.sh` and `apexctl … roundtrip` included — and right after either (`record-sync`).
- **Decides:** whether the operation destroys nothing *now*, for one app through one connection — one environment of it, named with `--env`, when it declares `environments` (`setup.md` §1) — never whether the change is right.
- **Output:** a `sync-result` (`.git/apex-sync/<alias>/last-<op>.json`; with `--task`, in the evidence dir) and exit 0 PASS · 1 FAIL/CONFLICT · 2 BLOCKED · 3 UNKNOWN. A check PASS also writes the hook's 5-minute marker, bound to the source it compared.
- **Evidence:** the Builder export, the comparison (`changes`, `payload`), the syncpoint commit — `references/sync-result.md`.
- **Gate:** Sync (`framework/GATES.md`); enforced in Claude Code by the `PreToolUse` hook.
- **Interface:** `scripts/apex-sync-check.sh check-import|check-export|record-sync|status|doctor|apps [--app <alias>] [--env <name>] [--task <id>] [--force]`

## Overview

A full `apex import` replaces the **entire app** in the Builder with the working tree. `apex export` writes the Builder over the **working tree**. These whole-app operations are silent overwrites: whichever side held unsynchronized changes loses them, irreversibly. Git and the Builder are two replicas of the same app with no built-in record of their last common state — this skill maintains that record (the **syncpoint**) and gates both directions.

**Principle: cleanliness is verified, never assumed. No `apex import` or `apex export` runs until a sync-check against the opposite replica has PASSED in this session.**

The check answers **two** questions, and both are reported. *Is anything destroyed?* — does the opposite replica hold work this operation would overwrite. *What is deployed?* — since a full import replaces the whole app, a PASS still pushes every LOCAL change accumulated since the syncpoint, not just today's edit. The second half never blocks (every legitimate import has a payload), but it is printed on every PASS: an app that quietly starts behaving like the last four days of commits is a surprise worth one paragraph of output.

Division of labor: this skill decides whether it is **SAFE** to import/export *now*. Oracle's APEXlang skills stay the **HOW** (grammar, `apexlang-compile`, `apexlang-deploy`); `apexlang-architecture` decides **WHERE** logic goes; `apex-sentinel` proves the result **WORKS**.

## The model

BASE is the last synchronized state (a git commit at `refs/apex-sync/<alias>`, always snapshotted from a Builder export), LOCAL the app's source dir, REMOTE the Builder exported to scratch. Same 3-way logic as `git pull` before `push`: if REMOTE moved since BASE, integrate before overwriting. Comparison is byte-exact and independent of your git config; files differing only in line endings are reported as `E` and never gate. Details: `references/model.md`.

## Protocol

All operations go through `scripts/apex-sync-check.sh` in this skill's directory, run from the project repo root. It reads `apex-sync.json` (per-project config: app id, alias, source dir, SQLcl connection — see `setup.md`; setup also covers the first-run bootstrap when no syncpoint exists yet). When it declares several apps (`apps[]`), every command below takes `--app <alias>` — the guard never guesses which one.

**Pre-import** — `apex-sync-check.sh check-import`:

1. Exports REMOTE (the Builder) to scratch — **always**, ~20 s (dictionary timestamps cannot gate this: `references/model.md`).
2. Byte-compares REMOTE vs BASE. Zero diff → Builder untouched → **PASS**. Diff, but LOCAL already contains every Builder-side change (captured/merged earlier) → **PASS** — importing rewrites those files identically, losing nothing.
3. Otherwise **CONFLICT** with the per-file diff plus the who/when report → resolve (next section), then re-run.
4. On every PASS it then prints the **deploy payload** — BASE vs LOCAL, plus how many commits touched the source dir since the syncpoint. Read it before importing: that is the change set the Builder is about to receive. `status` prints it too, without needing an export.

**One gated cycle** — `apex-sync-check.sh deploy [--files]`: the way an agent imports. It runs `check-import` unchanged (its own result and marker); only on that PASS does it import LOCAL into the configured `appId` (`apex import -id …`; without `-id` SQLcl creates a new app) and export the Builder in the same SQLcl session, recording the syncpoint as `record-sync` would. One call, two SQLcl starts instead of five, and no window between the check and the import. Any other check verdict ends the deploy with nothing imported; a failed import is `UNKNOWN IMPORT_FAILED` with nothing recorded — run `check-import` before retrying. A `protected` environment is BLOCKED. The separate commands stay for the other lanes (Oracle's deploy script, a manual import).

**File-level DEV import (26.2+).** After a whole-app PASS with an unchanged Builder, the guard suggests a SQLcl command when LOCAL and the fresh export have matching 26.2+ MMD and the entire payload consists of added or modified page or LOV files. Confirm this is DEV, SQLcl supports `help apex import` → `-files`, and dependencies are deployed or included. Run from the repo root through the checked connection. Use the printed list exactly; recheck if it changes — or let `deploy --files` take it from the check (it falls back to the whole app when the payload is not eligible). Keep production, bootstrap, deletions, renames and unsupported components on the full path. Coordinate concurrent Builder edits until record-sync finishes: the marker does not lock the app. The guard still compares and records whole-app snapshots; unrelated Builder conflicts still require reconciliation. [Oracle SQLcl syntax](https://docs.oracle.com/en/database/oracle/apex/26.2/apxdc/using-sqlcl-apexlang.html) · [Oracle file-level import constraints](https://blogs.oracle.com/apex/introducing-file-level-import-with-apexlang-in-oracle-apex).

**What counts as an import.** Not just `apex import`: Oracle's `deploy-apex-app.sh` (26.1 and 26.2 — a full-app lane on 26.2) and the 26.1 `apexctl … runtime roundtrip` issue `apex import` where the command line never shows it. Same total overwrite, different text — `check-import` gates them all, and the hook recognizes them: `references/import-lanes.md`.

**Pre-export** — `apex-sync-check.sh check-export`:
Fails if the APEXlang source dir has uncommitted or untracked changes (other apps' dirs excluded) — the export would clobber them. Commit or stash first, then re-run.

**Export into an empty dir.** On its PASS the app's source dir is committed, so remove it and export into `apexlangDir`: SQLcl 26.2 writes `<file>_1.apx` beside every file already there, and with `-overwrite-files` keeps the files the Builder no longer has. After an import, one export the same way adopts the Builder's canonical form (it reorders and drops defaults); until then LOCAL and BASE differ in form only.

**After every successful import or export** — `apex-sync-check.sh record-sync`:
Updates the syncpoint (tree + timestamps). Skipping this poisons every future comparison — treat import/export as unfinished until `record-sync` ran.

`apex-sync-check.sh status` shows syncpoint age and both replicas' state at any time; `apex-sync-check.sh doctor` validates the whole wiring on a machine (platform, git, SQLcl, JSON parser, config, and that the saved connection can see this `appId`) — run it first on any machine where a check behaves oddly.

## Resolution when the Builder moved

Per differing file: changed only in the Builder → copy it from the kept export into LOCAL and commit; changed on both sides → a per-file 3-way merge (`git merge-file` against the BASE version from the syncpoint ref). Re-run `check-import` until it PASSes; then validate, run `check-import` once more as the last step before the import (its PASS lapses in 5 minutes and covers only the LOCAL it compared), import, `record-sync`. **Never `record-sync` to clear a CONFLICT** — it launders the Builder-only work into BASE. Step by step: `references/resolution.md`.

## When NOT to use

- No APEXlang source in git (Builder-only development) — nothing to diverge.
- Grammar / validate / import mechanics or round-trip questions → Oracle's APEXlang skills.
- Verifying that the imported page behaves → `apex-sentinel`.

## Rationalizations — every one of these means STOP and run the check

| Excuse | Reality |
|---|---|
| "The flow is source-first, so the Builder has no changes" | That exact assumption is how real work was lost. Assuming ≠ verifying; the check is one command (~20 s). |
| "`git status` is clean, so it's safe to import" | `git status` sees LOCAL only. The replica import destroys is the Builder, which git cannot see. |
| "The user is in a hurry — skip the check, mention the risk afterwards" | By "afterwards" the overwrite already happened, irreversibly. The check costs ~20 seconds; redoing lost Builder work costs hours. |
| "I'll export a backup first and sort it out later" | A backup nobody diffs is a graveyard. `check-import` both snapshots AND diffs — same cost, actual protection. |
| "It's only DEV, worst case we redo it" | The unexported Builder changes ARE the work being destroyed. |
| "I didn't run `apex import`, I ran `runtime roundtrip`" | Same write to the Builder, issued inside a SQLcl subprocess. The official lane is still an import; it needs the same PASS. |
| "The import only pushes the change I just made" | A full import replaces the whole app with LOCAL — every commit since the syncpoint lands at once. Read the deploy payload the PASS prints before you run it. |

## Red flags — you are about to violate the gate

- `apex import` / `apex export` is in the command you're about to run and there is no PASS from `check-import`/`check-export` minutes old.
- You wrote "assuming the Builder is unchanged" (or any equivalent assumption).
- An import/export finished and `record-sync` didn't run.
- You are treating a stale sync-check (from before someone opened the Builder) as still valid.
- There is no `apex-sync.json` and you are about to import or export anyway: the hook does not watch that repo (it only refuses a `cd` to a path computed at run time). Wire it first (`setup.md` §1) with values the user gives you — never invented ones.
