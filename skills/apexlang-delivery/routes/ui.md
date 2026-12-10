# Route `ui` — presentation only

**When:** the diff changes only how pages look: labels, titles, regions, templates, layout. No process, validation,
code, condition, format mask, required flag or security property. If the diff holds any of those, `delivery.py`
raises the route to what it needs and says why: follow that route instead.

Sequence: validation → sync → import → record-sync → runtime → security → ui → delivery

**style** — before building, [Dispatch](../../apex-style/SKILL.md#dispatch) the app guide's lines; after building and
before **validation**, [Evaluate and fix](../../apex-style/SKILL.md#evaluate-and-fix). Never blocks; not in the manifest.

1. **validation**, **sync**, **import**, **record-sync** — as in [full](full.md). No Architecture: nothing to decide.
2. **runtime** — open each changed page as the test user and confirm what changed renders; no data journey needed.
3. **security** — `sec-scan.py` and `secrets-scan.py` only.
4. **ui** — `ux-scan.py`, and `ux-check.py` on each changed page; `--page` for each.
5. **delivery** — `delivery.py --task <id> --base <rev> --route ui`.

**Does not establish:** anything about data, rules or access — they did not change.
