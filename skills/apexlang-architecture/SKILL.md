---
name: apexlang-architecture
description: Choose native APEX CRUD or a PL/SQL package per operation, review the choice against business rules and existing writers, and design APEXlang read and write screens.
---

# APEXlang Architecture

## Contract

- **Does:** decides where each rule lives and which path owns each write, before the `.apx` and the package are built.
- **Use when:** a screen writes data, a rule or validation is added, a read-side screen needs its data contract, or a page is reviewed.
- **Decides:** the single write path — a rule goes to a constraint, the UI or the owning package; an operation to an entity, `_flow` or `_api` package, or to no package at all (`package-boundaries.md`).
- **Output:** an `architecture-result` decision record (`<evidenceDir>/<task>/architecture.json`) — `references/decision-record.md`.
- **Evidence:** each decision tied to the code that implements it; the red-flag scan's commands and their output.
- **Gate:** Architecture (`framework/GATES.md`) — discipline. A missing input BLOCKS; a red flag FAILS.

## Overview

APEXlang turns an APEX app into declarative `.apx` source. Generating and validating components is Oracle's job (its APEXlang skills, `apex@oracle-skills`, routed by APEX version). What stays unsolved is **architecture**: a thin declarative front over a centralized PL/SQL core, instead of DML and rules scattered across pages.

## Choose the write path before implementing

1. **Propose.** Inspect the requirement, schema constraints, permissions, existing writers and package APIs. A read uses SQL or a view. For a one-table catalog with ordinary row edits, prefer native APEX CRUD (Automatic Row Processing, ARP) when database constraints and declarative authorization, retention and lost-update handling cover the requirements. Example: an administrator edits a type code and label with a unique code. Use the existing package API when it already owns the operation. Choose a package for a shared domain rule, coordinated transaction, side effect, or authorization/concurrency requirement that native CRUD cannot enforce. A small form that approves a booking can still require a package.
2. **Evaluate your own proposal.** Trace a normal write and the most relevant rejected write. Which layer enforces each rule? Would another writer see the same behavior? Would the proposed package merely repeat a constraint? Cite the concrete requirement and the schema or existing caller that settles the choice. Hypothetical future features do not decide it.
3. **Optimize.** If the review finds a bypass, a second write path or a redundant layer, revise and check the alternative against the same cases. Stop once one design satisfies the known requirements with fewer moving parts. Reuse this reasoning in the existing architecture decision record.
4. **Human step when inconclusive.** If a material fact is missing or the remaining trade-off depends on a product preference, pause that operation before implementation. Record BLOCKED and the open question in missingInputs. Present the two viable choices, their consequences, and ask for the missing fact or the user's decision (for example, “Should deletion of a referenced type be refused or should the type be retired?”). Resume the review with the answer. Clear cases proceed autonomously.

For native CRUD record branch B4, layer native-crud, with evidence for the process and safeguards. Put the reason in the ARP process's comments group, `comments { comments: native-crud: <specific reason> }` (a direct `comments:` property does not compile) so the scanner can locate the reviewed choice. Reviewers verify the reason against the decision and source. Use Oracle's version-specific form or grid instructions for implementation. Package recipes below apply when the review selects a package.

**2. Which package owns it?** One package per table is the **default, not the obligation**. An entity
package owns its table and its satellites; a `_flow` package coordinates an operation whose invariant
spans entities and writes nothing itself; a `_api` package isolates one external system. Some rules
belong in a constraint, in the UI, or in no package at all. The ordered procedure is in
`package-boundaries.md` — read it before adding a package, and whenever an operation writes more than
one entity.

## Which file to open

No signal fits: `component-catalog.md` — every region, template component and item, by need.

Read the **one** recipe the signal points to, plus its background file. Two recipes at most,
and only when the screen combines archetypes (a faceted list that opens a drawer).

**The screen writes** — what shape is the edit?

| Signal | Keywords | Read |
|---|---|---|
| Flat catalog, several rows edited in one sitting | interactive grid, inline edit, bulk edit, `save_row`, `APEX$ROW_STATUS` | `recipes/editable-ig-to-package.md` |
| One row at a time, few fields, opened from a master list | modal, popup, edit icon on a report row | `recipes/modal-crud-to-package.md` |
| Many fields in sections and its own URL — or edited without losing the list behind it | form page, drawer, `dialogFooter`, `pullOutEnd`, `formAutoRowProcessing` | `recipes/form-page-to-package.md` |
| Parent plus its child collection in one screen | master-detail, header + lines, FK stamped on save | `recipes/master-detail-edit.md` |
| The value has a validity period and history matters | vigency, rate/price history, `valid_from`/`valid_to`, append-only | `recipes/versioned-vigency-record.md` |
| Input the user cannot give in one screen | wizard, multi-step, `@/wizard-modal-dialog`, draft row, staging | `recipes/wizard-multi-step.md` |
| The verb is approve / reject / cancel, not "save" | workflow, state machine, status badge, transition guard | `recipes/workflow-state-transitions.md` |
| A file attached to a record | upload, `fileUpload`, BLOB | `recipes/attachments-to-package.md` |
| Rows that are *when* | calendar, booking, drag and drop | `recipes/calendar-scheduling.md` |

**The screen only reads** — how does the user find the row?

| Signal | Keywords | Read |
|---|---|---|
| Filters over known columns, then browse | faceted search, facets, `filteredRegion`, cards, content row, directory | `recipes/master-faceted-search.md` |
| Pick on the left, read the detail on the right — list or hierarchy | split view, list + detail, `fullRowLink`, tree, `selectedNodePageItem` | `recipes/split-view-selection.md` |
| One record on its own page: facts, collections, comments, activity | item detail, `@/marquee`, tabs, `regionDisplaySelector`, contextual info, timeline | `recipes/item-detail-page.md` |
| Glanceable numbers and trends | dashboard, KPI, `metricCard`, chart, landing page | `recipes/dashboard-kpis-charts.md` |
| The working list of an entity: sort, filter, save a view, act on a row | interactive report, IR, browse list, row actions, `savedReport` | `recipes/browse-interactive-report.md` |
| Aggregated pivots and charts over the same data | analytical report, monthly/weekly view, `v_*` aggregation | `recipes/analytical-report.md` |
| Rows that are *where* | map, layer, branches | `recipes/map-locations.md` |
| Records known by sight | catalog, photos, `media` | `recipes/media-gallery-catalog.md` |

**Alongside the recipe, always:**

| Read when | File |
|---|---|
| Anything writes | `back-end-conventions.md` — the write path, validation, `-20xxx` catalog, no COMMIT, views, retention, vigencies, version token |
| Anything reads | `ui-contracts.md` — state tokens, drill-down URLs, derived columns, `cards` vs `contentRow`, selection state, deviating from an official default |
| A page is built or changed | load `apex-ux`, `apex-sentinel`, `apex-security` and run their checks (no `apex-sync.json` or sync marker needed): this skill verifies nothing |
| An operation writes more than one table | `package-boundaries.md` — which layer owns it, the satellite and cross-entity tests, when NOT a package, the god-package threshold |

Three runnable slices (DDL + package + `.apx`) live in `examples/` — start at `examples/README.md`. Recipe snippets are architectural shorthand, not import-ready grammar: copy grammar from Oracle's `apexlang-inventory` first and the examples second (they pass the 26.1 lint, the SQLcl compiler currently rejects them — KC-7), architecture from the recipes.

## Where each layer's authority comes from

Three sources, three jobs: Oracle for whether `.apx` is valid (the compiler, then the 26.1 lint, then the inventory, policies and templates — `framework/PRINCIPLES.md` P6); Oracle’s version-specific inventory and examples for UI construction; `apex-ux` for focused checks of the implemented UI; **this skill** for where the logic lives, what the data layer projects, and when to deviate — `references/official-standard.md`.

## Common mistakes (from agent baselines)

| Rationalization | Reality |
|---|---|
| "Uniqueness belongs in an IG column validation" | It fires only in that grid — bypassed by jobs, SQLcl, REST and the next page, and racy under concurrency. The rule lives in the package (a constraint as backstop), surfaced to the UI; why Oracle's validation ladder does not make the page its owner: `back-end-conventions.md` §2. |
| "It's read-only, so put the package there too" | No. Reads use inline SQL or a `v_*` view. Packages are the *write* path only. Don't invert it. |
| "The order is the centre of the business, so it all goes in `pkg_orders`" | That package now writes inventory, payments and customers — it is a flow package wearing an entity's name. One entity package per entity, one `_flow` to coordinate them (`package-boundaries.md` §God package). |
| "Every operation should have a service layer" | A `_flow` wrapping a single entity, or an `_api` with no external system, is a layer with nothing to abstract. Two tables is not by itself a reason for a third package (`package-boundaries.md` §When NOT a package). |

## Report rules

A report's link belongs to a column of `type: link`, never to the region. `source.sqlQuery` projects data, never markup. Page validations follow a fixed skeleton. Oracle's 26.1 lint enforces the first two, and SQLcl's compiler enforces neither (measured). This skill keeps both as its own rules. Where the lint contradicts the compiler, the compiler wins: the lint forbids `type: link` on an Interactive Report column, and that is the form the compiler requires. The measured table is in `references/oracle-26.1-lint.md`.

## Red flags — move the write and the rule into the table's package

- An ARP process lacks a reviewed native CRUD decision or bypasses an existing package.
- An `executeCode` process contains `INSERT`/`UPDATE`/`DELETE` instead of a package call.
- A business rule (uniqueness, "in use" guard) lives in a page/validation a job or REST call could bypass, instead of once in the package.
- A package writes a table it does not own — neither its own entity nor one of that entity's satellites.
- A `_flow` package contains `INSERT`/`UPDATE`/`DELETE` instead of calling the entity packages.
- A `_flow` package wraps a single entity, or an operation the `.apx` could just call in sequence.
- A write-path package updates by PK alone, with no version token — the lost-update guard that Automatic Row Processing used to provide (`back-end-conventions.md` §7).

`scripts/arch-scan.py` finds four of these; how to scan for the rest and record what was decided: `references/decision-record.md`.
