# Route `rule` — what a value or a flow does

**When:** the diff touches a process, validation, computation, branch or dynamic action; code, a condition, or an
item's required / format / default / source; a package or supporting object; or adds, removes or renames a page.
A format mask is here, not in `ui`: it changes the value saved.

Sequence: architecture → validation → package → sync → import → record-sync → runtime → security → ui → delivery

**style** — before building, [Dispatch](../../apex-style/SKILL.md#dispatch) the app guide's lines; after building and
before **validation**, [Evaluate and fix](../../apex-style/SKILL.md#evaluate-and-fix). Never blocks; not in the manifest.

1. **architecture** — native CRUD or the owning package, per operation (`apexlang-architecture`).
2. **validation**, **package**, **sync**, **import**, **record-sync** — as in [full](full.md).
3. **runtime** — the changed journey, its edge cases, **and the values that passed before the change**
   (`apex-sentinel` step 5): a fix for `1500,5` must still save `150000`. Confirm the saved row in SQL.
4. **security** — `sec-scan.py`, `plsql-scan.py`, `secrets-scan.py` (the runtime probes belong to `access`).
5. **ui** — the pages the change touched, `--page` for each.
6. **delivery** — `delivery.py --task <id> --base <rev> --route rule`.

**Does not establish:** who may run the changed flow (that is `access`).
