#!/usr/bin/env bash
# ledger.py: one row per routed task — change type, controls, status, the sequence the gates
# completed in, and whether that order is the route's. Fixture manifests, read only.
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
LEDGER="$REPO/skills/apexlang-delivery/scripts/ledger.py"
PY=$(command -v python3 || command -v python || true)
[[ -n "$PY" ]] || { echo "ledger: BLOCKED — python3 is required" >&2; exit 2; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/ledger-XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cd "$WORK" || exit 2
pass=0; fail=0
ok()  { echo "ok   $1"; pass=$((pass + 1)); }
bad() { echo "FAIL $1"; fail=$((fail + 1)); sed 's/^/       | /' "$WORK/err.txt" | tail -8; }

# task(dir, route, status, [gate:status:timestamp ...]): a manifest citing one result per gate
task() {
  "$PY" - "$@" <<'PY'
import json, os, sys
d, route, status, *gates = sys.argv[1:]
os.makedirs(d, exist_ok=True)
out = []
for spec in gates:
    gate, st, ts = spec.split(":", 2)
    if st == "excluded":
        out.append({"gate": gate, "required": False, "status": "NOT_RUN", "excludedBy": "route", "notApplicableReason": "route"})
        continue
    f = os.path.join(d, f"{gate}.json")
    json.dump({"context": {"timestamp": ts}}, open(f, "w"))
    out.append({"gate": gate, "required": True, "status": st, "results": [{"kind": "x", "path": f, "sha256": "0" * 64}]})
m = {"kind": "verification-manifest", "status": status, "gates": out}
if route != "-":
    m["route"] = {"declared": route, "detected": route, "effective": route, "reasons": []}
json.dump(m, open(os.path.join(d, "manifest.json"), "w"))
PY
}
run() {  # $1 label, $2 expected exit, rest = ledger.py args
  local label=$1 want=$2 rc=0; shift 2
  "$PY" "$LEDGER" "$@" > "$WORK/out.txt" 2> "$WORK/err.txt" || rc=$?
  if [[ $rc -eq $want ]]; then ok "$label (exit $rc)"; else bad "$label: exit $rc, expected $want"; cat "$WORK/out.txt"; fi
}
has() { grep -qF -- "$1" "$WORK/out.txt"; }

E=.apex-evidence
task $E/T-1 ui PASS architecture:excluded:x validation:PASS:2026-12-09T10:00:00Z sync:PASS:2026-12-09T10:01:00Z \
  runtime:PASS:2026-12-09T10:02:00Z security:PASS:2026-12-09T10:03:00Z ui:PASS:2026-12-09T10:04:00Z
run "one ui task in order, PASS → exit 0" 0 --evidence-dir $E
if has "| T-1 | ui |" && has "architecture excluido (route)" && has "validation PASS" && has "validation → sync → runtime → security → ui" && has "| sí |"; then
  ok "  ...the row: type, controls, status, sequence, in order"; else bad "  ui row"; cat "$WORK/out.txt"; fi
if [[ -f $E/ledger.csv ]] && head -1 $E/ledger.csv | grep -q '^tarea,tipo de cambio,controles,estado,secuencia,en orden'; then
  ok "  ...and the csv with its header"; else bad "  no ledger.csv"; fi

task $E/T-2 rule FAIL architecture:PASS:2026-12-09T11:00:00Z validation:PASS:2026-12-09T11:01:00Z \
  runtime:FAIL:2026-12-09T11:02:00Z sync:PASS:2026-12-09T11:03:00Z
run "a rule task with runtime before sync → exit 1" 1 --evidence-dir $E
if has "| T-2 | rule |" && has "architecture → validation → runtime → sync" && has "| no |" && has "| T-1 | ui |"; then
  ok "  ...two rows, the second out of order"; else bad "  rule row"; cat "$WORK/out.txt"; fi
run "--format csv prints the csv" 1 --evidence-dir $E --format csv
if has "T-2,rule,"; then ok "  ...csv rows"; else bad "  csv"; fi

task $E/T-5 rule PASS validation:PASS:2026-12-09T13:00:00Z sync:PASS:2026-12-09T13:01:00Z runtime:PASS:2026-12-09T13:02:00Z \
  architecture:PASS:2026-12-09T13:03:00Z
"$PY" "$LEDGER" --evidence-dir $E > "$WORK/out.txt" 2> "$WORK/err.txt"
if grep -q "| T-5 | rule | .* | validation → sync → runtime → architecture | sí |" "$WORK/out.txt"; then
  ok "architecture recorded last (its result follows the build) is still in order"; else bad "architecture last read as out of order"; cat "$WORK/out.txt"; fi
rm -rf $E/T-5
# run from another directory: the cited paths are the evidence repo's, not the caller's
git init -q "$WORK" 2>/dev/null
(cd / && "$PY" "$LEDGER" --evidence-dir "$WORK/$E") > "$WORK/out.txt" 2> "$WORK/err.txt"
if grep -q "| T-2 | rule | .* | architecture → validation → runtime → sync | no |" "$WORK/out.txt"; then
  ok "from another directory: the sequence is still read from the evidence repo"; else bad "other cwd: sequence lost"; cat "$WORK/out.txt"; fi
mkdir -p $E/T-6; "$PY" -c "import json; json.dump({'status': 'PASS', 'gates': [{'gate': 'sync', 'required': True, 'status': 'PASS', 'results': [{'path': 'gone.json'}]}]}, open('$E/T-6/manifest.json', 'w'))"
"$PY" "$LEDGER" --evidence-dir $E > "$WORK/out.txt" 2> "$WORK/err.txt"
if grep -q "| T-6 | full | sync PASS | PASS |  | sin datos |" "$WORK/out.txt"; then ok "no cited file found → 'sin datos', never 'sí'"; else bad "no data read as in order"; cat "$WORK/out.txt"; fi
rm -rf $E/T-6
task $E/T-3 - PASS validation:PASS:2026-12-09T12:00:00Z
run "a manifest written before routing → type full, still read" 1 --evidence-dir $E
if has "| T-3 | full |"; then ok "  ...no route reads as full"; else bad "  old manifest"; fi

mkdir -p $E/T-4; printf '{ broken' > $E/T-4/manifest.json
run "an unreadable manifest → exit 2, named" 2 --evidence-dir $E
if grep -q "T-4/manifest.json" "$WORK/err.txt"; then ok "  ...names the file"; else bad "  unreadable: not named"; fi

rm -rf "$E"/T-*; run "no manifest at all → exit 2" 2 --evidence-dir $E

echo "ledger: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
