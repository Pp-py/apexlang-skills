#!/usr/bin/env bash
# apex-style's scan (skills/apex-style/scripts/style-scan.py) against its fixture app:
#   propose   counts each key's units and values; two or more values → decide, no suggestion
#   check     lists deviations from a guide's [chk:] lines and still exits 0 (it never blocks);
#             a missing guide or no input → 2; unknown keys and keys missing a value are reported
set -euo pipefail

REPO=$(cd "$(dirname "$0")/../.." && pwd)
SCAN="$REPO/skills/apex-style/scripts/style-scan.py"
FIX="$REPO/tests/integration/fixtures/style-scan"
PY=$(command -v python3 || command -v python || true)
[[ -n "$PY" ]] || { echo "style-scan: BLOCKED — python3 is required" >&2; exit 2; }

pass=0; fail=0
ok()  { echo "ok   $1"; pass=$((pass + 1)); }
bad() { echo "FAIL $1"; fail=$((fail + 1)); }

expect_rc() {  # $1 = label, $2 = expected exit, rest = scan args
  local label=$1 want=$2 rc=0; shift 2
  "$PY" "$SCAN" "$@" >/dev/null 2>&1 || rc=$?
  if [[ $rc -eq $want ]]; then ok "$label (exit $rc)"; else bad "$label: exit $rc, expected $want"; fi
}

assert_json() {  # $1 = label, $2 = JSON, $3 = python expression over `d` that must be true
  if "$PY" -c 'import json,sys
d = json.loads(sys.argv[1])
sys.exit(0 if eval(sys.argv[2]) else 1)' "$2" "$3" 2>/dev/null; then ok "$1"; else bad "$1: $3"; fi
}

# ---- propose ----
expect_rc "propose with no input is BLOCKED" 2 propose
expect_rc "propose over the fixture app" 0 propose "$FIX/app"
out=$("$PY" "$SCAN" propose "$FIX/app" 2>/dev/null || true)
P='{p["key"]: p for p in d["proposals"]}'
assert_json "report.altRows: 2 reports, mixed → decide" "$out" \
  "(lambda p: p['report.altRows']['units'] == 2 and p['report.altRows']['decide'] and p['report.altRows']['suggest'] is None)($P)"
assert_json "button.create.slot: create 1, rightOfTitle 1 → decide" "$out" \
  "(lambda p: p['button.create.slot']['values'] == {'create': 1, 'rightOfTitle': 1} and p['button.create.slot']['decide'])($P)"
assert_json "nav.breadcrumb: 3 pages (not home, not login, not the LOV), yes 1 no 2" "$out" \
  "(lambda p: p['nav.breadcrumb']['units'] == 3 and p['nav.breadcrumb']['values'] == {'yes': 1, 'no': 2})($P)"
assert_json "msg.success.custom: 1 process (login excluded) → suggest yes" "$out" \
  "(lambda p: p['msg.success.custom']['units'] == 1 and p['msg.success.custom']['suggest'] == 'yes' and not p['msg.success.custom']['decide'])($P)"
assert_json "app.language: es-py → suggest es-py" "$out" \
  "(lambda p: p['app.language']['values'] == {'es-py': 1} and p['app.language']['suggest'] == 'es-py')($P)"
assert_json "chart.valueLabels: 2 series, mixed → decide" "$out" \
  "(lambda p: p['chart.valueLabels']['units'] == 2 and p['chart.valueLabels']['decide'])($P)"
one=$("$PY" "$SCAN" propose "$FIX/app/pages/p00011-form.apx" 2>/dev/null || true)
assert_json "a key with no unit: units 0, no suggestion, no decide" "$one" \
  "(lambda p: p['report.altRows']['units'] == 0 and p['report.altRows']['suggest'] is None and not p['report.altRows']['decide'])($P)"

echo
echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
