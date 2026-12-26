# Route `ui` — presentation only

**When:** the diff changes only how pages look: labels, titles, regions, templates, layout. No process, validation,
code, condition, format mask, required flag or security property. If the diff holds any of those, `delivery.py`
raises the route to what it needs and says why: follow that route instead.

Sequence: validation → sync → import → record-sync → runtime → security → ui → delivery

1. **dispatch** — read the lines of `apex-style/<alias>.md` for the page types touched and build to them
   ([Dispatch](../../apex-style/SKILL.md#dispatch)).
2. **style** — before Validation, on the changed files, even for a one-line change:
   `python3 <apex-style>/scripts/style-scan.py check --guide apex-style/<alias>.md <changed .apx files>`, then
   [Evaluate and fix](../../apex-style/SKILL.md#evaluate-and-fix). Report its count of deviations, 0 included. No guide:
   say so. Never blocks; not in the manifest.
3. **rehearse** — the static scans before the first import, `ux-check.py` on each changed page after it, all without
   `--task`; fix what they find **before** capturing Runtime ([why](../SKILL.md#rehearse-then-record)).
4. **validation**, **sync**, **import**, **record-sync** — as in [full](full.md). No Architecture: nothing to decide.
5. **runtime** — open each changed page as the test user and confirm what changed renders; no data journey needed.
6. **security** — `sec-scan.py` and `secrets-scan.py` only.
7. **ui** — `ux-scan.py`, and `ux-check.py` on each changed page; `--page` for each.
8. **delivery** — `delivery.py --task <id> --base <rev> --route ui`.

**Does not establish:** anything about data, rules or access — they did not change.
