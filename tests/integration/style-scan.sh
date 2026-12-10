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

# ---- check ----
expect_rc "check with a missing guide is BLOCKED" 2 check --guide "$FIX/nope.md" "$FIX/app"
expect_rc "check with no guide argument is BLOCKED" 2 check "$FIX/app"
expect_rc "check guide-ok: no deviation" 0 check --guide "$FIX/guide-ok.md" "$FIX/app"
out=$("$PY" "$SCAN" check --guide "$FIX/guide-ok.md" "$FIX/app" 2>/dev/null || true)
assert_json "guide-ok: 0 deviations over 2 checks" "$out" "d['deviations'] == 0 and len(d['checks']) == 2"
expect_rc "check guide-deviate: deviations, still exit 0" 0 check --guide "$FIX/guide-deviate.md" "$FIX/app"
out=$("$PY" "$SCAN" check --guide "$FIX/guide-deviate.md" "$FIX/app" 2>/dev/null || true)
C='{c["key"]: c for c in d["checks"]}'
assert_json "guide-deviate: 5 deviations in all" "$out" "d['deviations'] == 5"
assert_json "guide-deviate: an English heading still yields its [chk:] lines" "$out" \
  "(lambda c: 'report.altRows' in c and 'button.create.slot' in c)($C)"
assert_json "report.altRows deviates on p00020's report" "$out" \
  "(lambda c: [x.split(':')[0].endswith('p00020-list2.apx') for x in c['report.altRows']['deviations']] == [True])($C)"
assert_json "button.create.slot=create deviates on p00020's button" "$out" \
  "(lambda c: c['button.create.slot']['expected'] == 'create' and [x.split(':')[0].endswith('p00020-list2.apx') for x in c['button.create.slot']['deviations']] == [True])($C)"
assert_json "nav.breadcrumb deviates on p00011 and p00020" "$out" \
  "(lambda c: sorted(x.split(':')[0].rsplit('/',1)[-1] for x in c['nav.breadcrumb']['deviations']) == ['p00011-form.apx', 'p00020-list2.apx'])($C)"
assert_json "chart.valueLabels deviates on the second series" "$out" \
  "(lambda c: [x.split(':')[0].endswith('p00001-home.apx') for x in c['chart.valueLabels']['deviations']] == [True])($C)"
expect_rc "check guide-bad: still exit 0" 0 check --guide "$FIX/guide-bad.md" "$FIX/app"
out=$("$PY" "$SCAN" check --guide "$FIX/guide-bad.md" "$FIX/app" 2>/dev/null || true)
assert_json "guide-bad: the unknown key is reported with its line" "$out" "d['unknownKeys'] == [{'key': 'report.zebra', 'line': 4}]"
assert_json "guide-bad: a valued key without a value, and a boolean key with one, are bad lines" "$out" "d['badLines'] == [5, 6]"
assert_json "guide-bad: no check runs from a bad line" "$out" "d['checks'] == []"
out=$("$PY" "$SCAN" check --guide "$FIX/guide-deviate.md" "$FIX/app/pages/p00010-list.apx" 2>/dev/null || true)
assert_json "a key with no unit is no deviation (chart.valueLabels over p00010 only)" "$out" \
  "(lambda c: c['chart.valueLabels']['units'] == 0 and c['chart.valueLabels']['deviations'] == [])($C)"

# ---- unparsed ----
expect_rc "an .apx the parser cannot follow is UNKNOWN (propose)" 3 propose "$FIX/unparsed.apx"
expect_rc "an .apx the parser cannot follow is UNKNOWN (check)" 3 check --guide "$FIX/guide-ok.md" "$FIX/unparsed.apx"

# ---- paths are shown with / on every platform (Windows CI) ----
if "$PY" - "$SCAN" <<'PYCHK' 2>/dev/null; then ok "paths are shown with /, also under Windows separators"; else bad "paths are shown with /, also under Windows separators"; fi
import importlib.util, ntpath, sys
spec = importlib.util.spec_from_file_location("style_scan", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.os.path, m.os.sep = ntpath, "\\"
try:
    sys.exit(0 if m.shown("pages\\p00010-list.apx") == "pages/p00010-list.apx" else 1)
finally:
    import os, posixpath; m.os.path, m.os.sep = posixpath, "/"
PYCHK

echo
echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
