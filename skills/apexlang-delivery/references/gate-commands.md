# Gate commands

| Gate | Run by | Command (with `--app`, `--env`, `--task`) | Leaves in the task dir |
|---|---|---|---|
| Architecture | the agent (judgment), `arch-scan.py` (four red flags) | `evidence.py write --kind architecture` | `architecture.json` |
| Validation | Oracle's script, captured | `evidence.py capture --gate validation … validate -- <script> <dir>` | `raw/validation-<alias>/validate` and `.exit.json` |
| Package | script, read-only SQL | `pkg-check.py` | `package-<key>.json` |
| Sync | script | `apex-sync-check.sh deploy` (check-import, then on its PASS import + record-sync), or `check-import` alone | `sync-<key>-check-import.json` |
| Import | `deploy` above; otherwise the agent, by the lane above, with `record-sync` after | `apex import -id <appId>` / the deploy script; `apex-sync-check.sh record-sync` | `sync-<key>-record-sync.json` (read by Runtime, not by Sync) |
| Runtime | the agent in the browser (`pw.sh`), after `record-sync` | `evidence.py capture`, then `write --kind runtime` | `runtime-<key>.json`, `raw/runtime-<key>/` |
| Security | scripts | `sec-scan.py`, `plsql-scan.py`, `secrets-scan.py`, `sec-probe.py` | `security-<alias>-{static,plsql,secrets}.json`, `security-<key>-runtime.json` |
| UI | scripts; the pages by `--page` | `ux-scan.py`, `ux-check.py` per page | `ui-<alias>-static.json`, `ui-<key>-runtime-<page>.json` |
| The manifest | script | `delivery.py` | `manifest.json` |

`<key>` is the alias, or `<alias>.<env>` for an app with environments.

**Stop at the first required gate that is not PASS**, and report it with its result. What
happens next — fix and re-run, or not — is the user's call (P9). A re-run replaces the old
result; a gate skipped is `--skip <gate>:<reason>`, recorded as not required, never left out.


## Preview before delivery

Run `python3 <delivery.py> --plan --task T-42 --app demo --env dev --base <commit-before-task>` from the app repository. Use the actual configured destination and omit --env for an app without environments. The JSON lists changed paths, required checks, reusable evidence and the next gate; The plan lists observed failures and missing prerequisites in `deliveryBlockers`. Commands in `parallelLocalWork` are independent diagnostics over changed source. Run them from the repository root while waiting for a destination or connection. They do not write task evidence or authorize an import. Resolve blockers and resume the normal gate chain before claiming delivery. A successful preview means the plan was produced. Use --page for affected runtime pages, including indirect callers and dialogs.

With `--base`, the plan carries `route`: the change type read from the diff (`docs`, `ui`, `rule`, `access`, `full`), and the one applied when you declare yours with `--route`. With `--route`, gates the type does not need are `excludedBy: "route"` (opted-in ones included); the type is raised to the diff's, never lowered, and an empty diff is `full`. Without `--route`, the type is only reported. When the changed files need more than one type, `split` lists one group per type: deliver each as its own task (its own `--task` and `--base`), so a label change does not wait on a rule change's gates. Notes (`*.md`) go with the most demanding group. `split` is a suggestion; it blocks nothing.

Without --base the preview lists changes since HEAD and keeps Package required when configured. Supply the same task base to the normal manifest command to apply the same applicability decision. Exclusion requires a fresh PASS architecture decision (B4) citing each changed page by hash, only native processes with a rationale, and no opaque code, package source, other changed files or conflicting package result. Keep ordinary delivery arguments (including --run and --page) the same in both calls.
