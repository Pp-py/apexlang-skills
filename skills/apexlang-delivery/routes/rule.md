# Route `rule` — what a value or a flow does

**When:** the diff touches a process, validation, computation, branch or dynamic action; code, a condition, or an
item's required / format / default / source; a package or supporting object; or adds, removes or renames a page.
A format mask is here, not in `ui`: it changes the value saved.

Sequence: architecture → validation → package → sync → import → record-sync → runtime → security → ui → delivery

1. **dispatch** — read the lines of `apex-style/<alias>.md` for the page types touched and build to them
   ([Dispatch](../../apex-style/SKILL.md#dispatch)).
2. **architecture** — native CRUD or the owning package, per operation (`apexlang-architecture`).
3. **style** — before Validation, on the changed files, even for a one-line change:
   `python3 <apex-style>/scripts/style-scan.py check --guide apex-style/<alias>.md <changed .apx files>`, then
   [Evaluate and fix](../../apex-style/SKILL.md#evaluate-and-fix). Report its count of deviations, 0 included. No guide:
   say so. Never blocks; not in the manifest.
4. **rehearse** — the static scans before the first import, `ux-check.py` on each changed page after it, all without
   `--task`; fix what they find **before** capturing Runtime ([why](../SKILL.md#rehearse-then-record)).
5. **validation**, **package**, **sync**, **import**, **record-sync** — as in [full](full.md).
6. **runtime** — the changed journey, its edge cases, **and the values that passed before the change**
   (`apex-sentinel` step 5): a fix for `1500,5` must still save `150000`. Confirm the saved row in SQL.
7. **security** — `sec-scan.py`, `plsql-scan.py`, `secrets-scan.py` (the runtime probes belong to `access`).
8. **ui** — the pages the change touched, `--page` for each.
9. **delivery** — `delivery.py --task <id> --base <rev> --route rule`.

**Does not establish:** who may run the changed flow (that is `access`).
