# Route `full` — every gate

**When:** a new app, `apex-sync.json`, an `.apx` that does not parse, a file the router does not know, or no `--base`.
The reference loop: the other routes run a subset of these steps, with the same commands.

Sequence: architecture → validation → package → sync → import → record-sync → runtime → security → ui → delivery

**style** — before building, [Dispatch](../../apex-style/SKILL.md#dispatch) the app guide's lines; after building and
before **validation**, [Evaluate and fix](../../apex-style/SKILL.md#evaluate-and-fix). Never blocks; not in the manifest.

0. **Preflight** — before the first gate, once per task and per machine:
   `apex-sync-check.sh apps` (offline: alias, `appId`, source dir, connection, test user, URL, per app and
   environment) and `apex-sync-check.sh doctor` (tools and connectivity). If setup is incomplete, hold the dependent
   steps, report the missing input and continue the independent source reviews from `--plan`. Read which of
   `packageGate`, `securityGate`, `uiGate` the app sets: a gate that is not required reads `not required`, which is
   not `passed`. An exit 0 from `apps` or `doctor` authorizes nothing — only a fresh `check-import` PASS opens the import.
1. **architecture** — decide with `apexlang-architecture` before building; after the build, its result through
   `framework/scripts/evidence.py write --kind architecture --task <id>`, with `arch-scan.py`'s command as evidence.
2. **validation** — Oracle's compiler, captured:
   `evidence.py capture --gate validation --app X --task <id> validate -- <validate-apex-app.sh> <source dir>`.
   It passes on exit 0 **and** `Validation successful` — nothing else (pin the JVM to English:
   `JAVA_TOOL_OPTIONS='-Duser.language=en -Duser.country=US'`, UP-1). The 26.1 lint never makes it pass.
3. **package** — when the app sets `packageGate`: `pkg-check.py --app X [--env E] --task <id> <the .apx files or
   directories>` looks up, read-only, the packages and procedures the change names. A change that touches no page,
   or a first import (the app is not in the database yet), is `--skip package:<reason>`. A FAIL or an UNKNOWN stops
   the lane before Sync.
4. **sync** — `apex-sync-check.sh deploy --app X [--env E] --task <id> [--files]`: its check-import is this gate; on
   its PASS it runs the next two steps itself. (`check-import` alone also works.)
5. **import** and **record-sync** — done by `deploy`; otherwise the import lane, each step only on the previous one's
   exit 0, never chained with `;`: Validation PASS → `check-import` PASS (it lapses in 5 minutes, and speaks only for
   the LOCAL it compared) → `apex import` (or Oracle's deploy script) → `record-sync --task <id>`. Nothing imports
   into an environment the user did not name, or into a `protected` one: those are the user's to run.
6. **runtime** — the `apex-sentinel` walkthrough as the test user, **after** the `record-sync` (log in again after the
   import: it ended every session), its result through `evidence.py write --kind runtime`. Run `record-sync` again
   later in the task and this walkthrough's verdict reads as older than it: write it again. A task with no import
   has no `record-sync`: `--skip runtime:<reason>`, or a no-op `record-sync` (basis `builder-unchanged`) first.
7. **security** — when the app sets `securityGate`: `sec-scan.py`, `plsql-scan.py`, `secrets-scan.py` and
   `sec-probe.py`, each with `--task`.
8. **ui** — when the app sets `uiGate`: `ux-scan.py`, and `ux-check.py` on each page the change touched, each with
   `--task`. Then tell `delivery.py` which pages those are: `--page <page>` for each (the `<page>` of
   `ui-<key>-runtime-<page>.json`: the f?p= page id or the URL's last segment), `--page <page>:dialog` for one that
   opens a dialog (its `--dialog` opener must have been exercised). With no `--page` the UI gate is `NOT_RUN`.
9. **delivery** — `delivery.py --task <id> --base <rev> --route full`; only its exit 0 calls the task verified.

**Does not establish:** anything its gates do not; that `--page` names every page the change touched.
