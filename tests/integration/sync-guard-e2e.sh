#!/usr/bin/env bash
# E2E harness for apex-sync-guard: exercises the full protocol offline.
# A stubbed SQLcl answers `apex export` by copying from a fixture "remote"
# dir (the fake Builder), so no database or real SQLcl is needed.
set -euo pipefail

REPO=$(cd "$(dirname "$0")/../.." && pwd)
SKILL_DIR="$REPO/skills/apex-sync-guard"
CHK="$SKILL_DIR/scripts/apex-sync-check.sh"
HOOK="$SKILL_DIR/scripts/apex-sync-hook.sh"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/sync-guard-e2e-XXXXXX")
trap 'rm -rf "$WORK"' EXIT
export TMPDIR="$WORK"                       # keep the scripts' scratch dirs inside WORK
mkdir -p "$WORK/bin" "$WORK/proj/src/demo"

# --- stub SQLcl: 'apex export -dir X' copies the fixture; selects return a fixed stamp
cat > "$WORK/bin/sql" <<'EOF'
#!/usr/bin/env bash
# One SQLcl session may carry several statements (the guard batches them to save JVM
# starts), so each is answered in turn. Every start is counted in $FAKE_SQL_STARTS.
stmts=$(cat)
[[ -n "${FAKE_SQL_STARTS:-}" ]] && echo x >> "$FAKE_SQL_STARTS"
count=1
if grep -q 'apex-sync-appcount' <<<"$stmts"; then
  # a SQLcl that errors is "cannot tell", never "no app here"
  if [[ -n "${FAKE_APPCOUNT_FAIL:-}" ]]; then
    echo "ORA-12541: TNS:no listener" >&2
    grep -q 'whenever sqlerror continue' <<<"$stmts" || exit 1
  else
    # Unset means "1 row" — the app exists, which every other case here assumes.
    # Empty means the answer came back unreadable: "cannot tell", never "no app".
    count=${FAKE_REMOTE_APP_COUNT-1}
    echo "apex-sync-appcount $count"
  fi
fi
if grep -q 'apex import' <<<"$stmts"; then
  # what SQLcl 26.2 prints; it exits 0 after a failed import too
  id=$(sed -n 's/.*apex import -id \([0-9]*\).*/\1/p' <<<"$stmts" | head -1)
  echo "Importing application ID: ${FAKE_IMPORT_ID:-$id} into workspace: DEMO"
  grep 'apex import' <<<"$stmts" >> "${FAKE_IMPORT_LOG:-/dev/null}"
  if [[ -n "${FAKE_IMPORT_FAIL:-}" ]]; then
    echo "APEXlang Compile Errors:"; echo "Error: Invalid token"
  else
    # the fake Builder becomes what was imported
    src=$(sed -n 's/.*apex import -id [0-9]* -input \([^ ]*\).*/\1/p' <<<"$stmts" | head -1)
    rm -rf "${FAKE_REMOTE:?}/demo" && mkdir -p "$FAKE_REMOTE/demo" && cp -r "$src/." "$FAKE_REMOTE/demo/"
    echo "Import successful."
  fi
fi
if grep -q 'apex export' <<<"$stmts" && [[ "$count" != 0 ]]; then
  [[ -n "${FAKE_EXPORT_FAIL:-}" ]] && { echo "SQL Error: simulated export failure" >&2; exit 1; }
  # what a reader of the result file sees while the run is still going
  [[ -n "${FAKE_PEEK_FROM:-}" ]] && cp "$FAKE_PEEK_FROM" "$FAKE_PEEK_TO"
  # sabotage after the check has started: a directory where the marker goes, or a
  # state dir that can no longer be written
  [[ -n "${FAKE_MARKER_DIR:-}" ]] && mkdir -p "$FAKE_MARKER_DIR"
  [[ -n "${FAKE_LOCK_DIR:-}" ]] && chmod a-w "$FAKE_LOCK_DIR"
  # LOCAL edited while the Builder exports: the check compared a LOCAL that is gone
  [[ -n "${FAKE_LOCAL_EDIT:-}" ]] && echo "-- edited during the check" >> "$FAKE_LOCAL_EDIT"
  if grep -q -- '-dir "' <<<"$stmts"; then          # the guard quotes paths holding spaces
    dir=$(sed -n 's/.*-dir "\([^"]*\)".*/\1/p' <<<"$stmts")
  else
    dir=$(sed -n 's/.*-dir \([^ ]*\).*/\1/p' <<<"$stmts")
  fi
  # SQLcl writes each app under its own alias dir; the fixture maps ids to aliases
  # ($FAKE_REMOTE/ids: "<id> <alias>" lines) and means demo when it does not say.
  id=$(sed -n 's/.*-applicationid \([0-9]*\).*/\1/p' <<<"$stmts" | head -1)
  alias=$(awk -v id="$id" '$1 == id { print $2 }' "$FAKE_REMOTE/ids" 2>/dev/null)
  alias=${alias:-demo}
  # FAKE_EXPORT_EMPTY: SQLcl exits 0 and exports nothing (wrong workspace, wrong app id)
  [[ -n "${FAKE_EXPORT_EMPTY:-}" ]] || { mkdir -p "$dir/$alias" && cp -r "$FAKE_REMOTE/$alias/." "$dir/$alias/"; }
  # what a real SQLcl prints for the `version` and apex_release lines after the export
  echo "Oracle SQLDeveloper Command-Line (SQLcl) version: 26.2.0.0 build: 26.2.0.181.2110"
  echo "apex-sync-apex-version 24.2.0"
fi
if grep -q 'greatest' <<<"$stmts"; then
  if grep -q 'apex-sync-stamp' <<<"$stmts"; then echo "apex-sync-stamp 2026-07-17T10:00:00"
  else echo "2026-07-17T10:00:00"; fi
fi
if grep -q 'apex-sync-doctor' <<<"$stmts"; then
  echo "apex-sync-doctor ${FAKE_APP_COUNT:-1}"
elif grep -q 'apex-release' <<<"$stmts"; then
  echo "apex-release ${FAKE_APEX_RELEASE:-26.2.0}"
elif grep -q 'apex validate' <<<"$stmts"; then
  # what SQLcl 26.2.0 answered on APEX 26.2's own export (R-8)
  if [[ -n "${FAKE_SQLCL_TOO_OLD:-}" ]]; then echo "APEXlang version 26.2.0+3479 is not supported by this SQLcl version. Upgrade SQLcl to a version compatible with your APEX version."
  else echo "Validation successful"; fi
fi
EOF
chmod +x "$WORK/bin/sql"
export PATH="$WORK/bin:$PATH" FAKE_REMOTE="$WORK/remote"

# --- project repo: apex-sync.json + LOCAL source; remote fixture starts identical
cd "$WORK/proj"
git init -q
git config user.email sync-guard-e2e@example.com
git config user.name  sync-guard-e2e
git config commit.gpgsign false; git config tag.gpgsign false
printf '{ "appId": 100, "appAlias": "demo", "apexlangDir": "src", "sqlclConnection": "fake", "ignorePaths": ["apex-exports/"] }\n' > apex-sync.json
printf 'application 100 (\n  name: Demo\n)\n' > src/demo/application.apx
printf 'page 30 (\n  name: One\n)\n' > src/demo/p30.apx
mkdir -p src/demo/apex-exports && echo legacy > src/demo/apex-exports/old.sql   # repo-only, must be ignored
git add -A && git commit -qm init
mkdir -p "$WORK/remote" && cp -r src/demo "$WORK/remote/demo" && rm -rf "$WORK/remote/demo/apex-exports"

pass=0; fail=0
touch_at() {  # $1 = file, $2 = epoch seconds → its mtime (POSIX touch -t; GNU date, else BSD date)
  touch -t "$(date -d "@$2" +%Y%m%d%H%M.%S 2>/dev/null || date -r "$2" +%Y%m%d%H%M.%S)" "$1"
}
crlf() { awk '{ printf "%s\r\n", $0 }'; }
expect() {  # $1 = description, $2 = expected exit code, rest = command
  local desc=$1 want=$2; shift 2
  local out got=0; out=$("$@" 2>&1) || got=$?
  if [[ "$got" == "$want" ]]; then
    echo "ok   $desc"; pass=$((pass+1))
  else
    echo "FAIL $desc (exit $got, wanted $want)"; fail=$((fail+1))
    # printed, not swallowed: these failures usually only reproduce on another
    # platform's CI, where this output is the only evidence available
    while IFS= read -r l; do printf '       | %s\n' "$l"; done <<<"$out"
  fi
}
expect_out() {  # $1 = description, $2 = ERE the combined output must match, rest = command
  local desc=$1 want=$2; shift 2
  local out; out=$("$@" 2>&1) || true
  if grep -qE "$want" <<<"$out"; then
    echo "ok   $desc"; pass=$((pass+1))
  else
    echo "FAIL $desc (output did not match /$want/)"; fail=$((fail+1))
    while IFS= read -r l; do printf '       | %s\n' "$l"; done <<<"$out"
  fi
}
expect_out_not() {  # $1 = description, $2 = ERE the combined output must NOT match, rest = command
  local desc=$1 unwanted=$2; shift 2
  local out; out=$("$@" 2>&1) || true
  if grep -qE "$unwanted" <<<"$out"; then
    echo "FAIL $desc (output matched /$unwanted/)"; fail=$((fail+1))
    while IFS= read -r l; do printf '       | %s\n' "$l"; done <<<"$out"
  else
    echo "ok   $desc"; pass=$((pass+1))
  fi
}
hook_in_proj()  { printf '{"tool_name":"%s","tool_input":{"command":"%s"},"cwd":"%s"}' "${2:-Bash}" "$1" "$WORK/proj" | "$HOOK"; }
hook_out_repo() { printf '{"tool_input":{"command":"apex import"},"cwd":"/"}' | "$HOOK"; }

# --- wrapper protocol
expect "status before any syncpoint exits 0"                 0 "$CHK" status
expect "bootstrap: equal replicas -> PASS + first syncpoint" 0 "$CHK" check-import
sed 's/One/OneEditedInBuilder/' "$WORK/remote/demo/p30.apx" > "$WORK/remote/demo/p30.apx.new" \
  && mv "$WORK/remote/demo/p30.apx.new" "$WORK/remote/demo/p30.apx"
expect "builder moved -> check-import FAIL"                  1 "$CHK" check-import
cp "$WORK/remote/demo/p30.apx" src/demo/p30.apx && git add -A && git commit -qm "capture Builder changes"
expect "builder changes captured in LOCAL -> PASS"           0 "$CHK" check-import
expect "record-sync"                                         0 "$CHK" record-sync
# a page deleted in the Builder is a Builder-side change too: importing would
# recreate it. Exercises the comparator's "only in BASE" branch.
mv "$WORK/remote/demo/p30.apx" "$WORK/p30.apx.away"
expect "builder deleted a page -> check-import FAIL"         1 "$CHK" check-import
mv "$WORK/p30.apx.away" "$WORK/remote/demo/p30.apx"
expect "page restored -> PASS again"                         0 "$CHK" check-import
echo "-- local edit" >> src/demo/p30.apx
expect "dirty source dir -> check-export FAIL"               1 "$CHK" check-export
git checkout -q -- src/demo/p30.apx
expect "clean source dir -> check-export PASS"               0 "$CHK" check-export
expect "status runs"                                         0 "$CHK" status

# --- scratch hygiene and honest snapshots. The export/snapshot helpers used to run
# inside $(...): the scratch dirs they registered were lost with the subshell (every
# check leaked a full Builder export into TMPDIR), and errexit does not reach into a
# command substitution, so a failed git step still printed "syncpoint recorded".
count_scratch() { find "$WORK" -maxdepth 1 -name 'apex-sync-*' | wc -l | tr -d '[:space:]'; }
before=$(count_scratch)
"$CHK" check-import >/dev/null 2>&1 || true
expect "a PASS leaves no scratch export behind"              0 test "$(count_scratch)" = "$before"
cp "$WORK/remote/demo/p30.apx" "$WORK/p30.saved"
printf 'page 30 (\n  name: HygieneEdit\n)\n' > "$WORK/remote/demo/p30.apx"
before=$(count_scratch)
"$CHK" check-import >/dev/null 2>&1 || true
expect "a FAIL keeps exactly the Builder export it printed"  0 test "$(count_scratch)" = "$((before + 1))"
mv "$WORK/p30.saved" "$WORK/remote/demo/p30.apx"
"$CHK" check-import >/dev/null                         # back in sync: a fresh PASS for record-sync
mkdir -p "$WORK/gitfail"
# shellcheck disable=SC2016   # the stub's "$@" must reach the file unexpanded
printf '#!/usr/bin/env bash\nfor a in "$@"; do [[ "$a" == commit-tree ]] && { echo "fatal: simulated commit-tree failure" >&2; exit 128; }; done\nexec "%s" "$@"\n' \
  "$(command -v git)" > "$WORK/gitfail/git" && chmod +x "$WORK/gitfail/git"
# shellcheck disable=SC2030,SC2031   # the subshell-local PATH is the point
with_git_fail() { ( export PATH="$WORK/gitfail:$PATH"; "$@" ); }
ref_before=$(git rev-parse refs/apex-sync/demo)
expect         "a failed snapshot exits 3, not 0"            3 with_git_fail "$CHK" record-sync
expect_out_not "and is never reported as recorded"           'syncpoint recorded' with_git_fail "$CHK" record-sync
expect         "and the syncpoint ref is untouched"          0 test "$(git rev-parse refs/apex-sync/demo)" = "$ref_before"

# --- the marker is the hook's whole authorization, so it must only ever mean "the
# last check of this direction PASSed". It used to be written before the verdict was
# final and never withdrawn: a FAIL three minutes after a PASS left the PASS's marker
# fresh, and the hook let the import through.
MK="$WORK/proj/.git/apex-sync/demo"
"$CHK" check-import >/dev/null
expect "a PASS writes the import marker"                     0 test -f "$MK/check-ok.import"
last_line() { "$@" | tail -1; }
expect_out "the marker note is the last line of a PASS"      'marker: [^[:space:]]+check-ok\.import$' last_line "$CHK" check-import
cp "$WORK/remote/demo/p30.apx" "$WORK/p30.saved"
printf 'page 30 (\n  name: EditedAfterThePass\n)\n' > "$WORK/remote/demo/p30.apx"
expect "Builder moved after a PASS -> check-import FAIL"     1 "$CHK" check-import
expect "the FAIL withdrew the earlier PASS's marker"         1 test -f "$MK/check-ok.import"
expect "so the hook now blocks the import"                   2 hook_in_proj "apex import -input src/demo"
mv "$WORK/p30.saved" "$WORK/remote/demo/p30.apx"
"$CHK" check-export >/dev/null
echo "-- local edit" >> src/demo/p30.apx
expect "dirty tree after an export PASS -> check-export FAIL" 1 "$CHK" check-export
expect "the FAIL withdrew the export marker"                 1 test -f "$MK/check-ok.export"
git checkout -q -- src/demo/p30.apx
"$CHK" check-import >/dev/null
expect "an export that fails part-way -> exit 3 (UNKNOWN)"   3 env FAKE_EXPORT_FAIL=1 "$CHK" check-import
expect "and leaves no marker behind"                         1 test -f "$MK/check-ok.import"
cp "$MK/state.json" "$WORK/state.saved"
printf 'not json\n' > "$MK/state.json"
printf 'page 99 (\n  name: Payload\n)\n' > src/demo/p99.apx        # makes payload_report read state.json
expect     "a crash after the PASS line -> exit 3"           3 "$CHK" check-import
expect     "and no marker: the gate stays closed"            1 test -f "$MK/check-ok.import"
expect_out "the crash is named UNKNOWN, not PASS"            'reached PASS, then failed .* UNKNOWN' "$CHK" check-import
mv "$WORK/state.saved" "$MK/state.json"; rm -f src/demo/p99.apx
"$CHK" check-import >/dev/null

# --- record-sync rewrites BASE to whatever the Builder holds now. Run at the wrong
# moment — to "clear" a CONFLICT, or after an export that never happened — it
# launders Builder-only work into BASE: the next check-import PASSes and the import
# destroys that work. It now needs a basis that rules this out, or the user's --force.
ref_before=$(git rev-parse refs/apex-sync/demo)
cp "$WORK/remote/demo/p30.apx" "$WORK/p30.saved"
printf 'page 30 (\n  name: BuilderOnlyWork\n)\n' > "$WORK/remote/demo/p30.apx"
expect "Builder moved -> check-import CONFLICT"                 1 "$CHK" check-import
expect "record-sync to clear the CONFLICT -> BLOCKED"            2 "$CHK" record-sync
expect "and the syncpoint did not move"                          0 test "$(git rev-parse refs/apex-sync/demo)" = "$ref_before"
"$CHK" check-export >/dev/null
expect "a fresh EXPORT marker is no basis -> BLOCKED"            2 "$CHK" record-sync
printf '{"check":"import"}\n' > "$MK/check-ok.import" && touch_at "$MK/check-ok.import" $(( $(date +%s) - 660 ))
expect "an import marker past the TTL is no basis -> BLOCKED"    2 "$CHK" record-sync
expect "--force is refused outside record-sync"                  2 "$CHK" check-import --force
expect     "record-sync --force records it anyway"               0 "$CHK" record-sync --force
expect_out "and state.json keeps the basis"                      '"basis":"forced"' cat "$MK/state.json"
expect_out "and status shows the forced syncpoint"               'FORCED by record-sync --force' "$CHK" status
mv "$WORK/p30.saved" "$WORK/remote/demo/p30.apx"
"$CHK" check-import >/dev/null && "$CHK" record-sync >/dev/null      # back to a clean syncpoint
rm -f "$MK/check-ok.import"
expect_out "no marker but Builder == BASE -> recorded"           'basis: +builder-unchanged' "$CHK" record-sync

# --- content comparison must not depend on git's content filters.
# `git diff --no-index` applies .gitattributes/core.autocrlf to whichever side git
# resolves inside the repo and not to the scratch export, so its verdict tracked the
# user's git config instead of the bytes. Comparison is byte-exact now; a difference
# that is only in line endings is reported apart and does not gate.
printf 'src/** text eol=lf\n' > .gitattributes
git add -A && git commit -qm "line-ending attributes"
crlf < src/demo/p30.apx > "$WORK/remote/demo/p30.apx"                # same text, CRLF in the Builder
expect     "EOL-only difference -> check-import PASS"        0 "$CHK" check-import
expect_out "EOL-only difference is named, not silent"        'only in line endings' "$CHK" check-import
printf 'page 30 (\r\n  name: OneChangedInBuilder\r\n)\r\n' > "$WORK/remote/demo/p30.apx"
expect     "real change under CRLF still FAILs"              1 "$CHK" check-import
git rm -q --cached .gitattributes && rm -f .gitattributes
cp src/demo/p30.apx "$WORK/remote/demo/p30.apx"                       # restore the fixture
git commit -qm "drop line-ending attributes"
expect "replicas back in sync -> PASS"                       0 "$CHK" check-import

# --- JSON parser resolution. `command -v python3` succeeding does not mean python3
# runs: the Microsoft Store stub satisfies it and then exits without doing anything.
# Both scripts must probe by execution, and the hook must not open the gate when the
# probe finds nothing.
mkdir -p "$WORK/stub"
printf '#!/usr/bin/env bash\necho "Python was not found; run without arguments to install from the Microsoft Store" >&2\nexit 49\n' \
  > "$WORK/stub/python3" && chmod +x "$WORK/stub/python3"
cp "$WORK/stub/python3" "$WORK/stub/python"
cp "$WORK/stub/python3" "$WORK/stub/py"        # the Windows launcher: without it the
                                               # resolver finds a real python behind the stubs
printf '#!/usr/bin/env bash\nexit 127\n' > "$WORK/stub/jq" && chmod +x "$WORK/stub/jq"   # jq present but broken
mkdir -p "$WORK/nojq"
printf '#!/usr/bin/env bash\nexit 127\n' > "$WORK/nojq/jq" && chmod +x "$WORK/nojq/jq"
# Probed by execution too: behind the Store stub the python cases cannot pass, and skip.
real_python=""; python3 -c 'import json' >/dev/null 2>&1 && real_python=$(command -v python3)
# shellcheck disable=SC2030,SC2031   # the subshell-local PATH is the point
with_stub_json() { ( export PATH="$WORK/stub:$PATH"; "$@" ); }   # no parser at all
# shellcheck disable=SC2030,SC2031
without_jq()     { ( export PATH="$WORK/nojq:$PATH"; "$@" ); }   # jq broken, real python behind it
# shellcheck disable=SC2030,SC2031
hook_no_json()   { ( export PATH="$WORK/stub:$PATH"; hook_in_proj "apex import" ); }

expect     "no working JSON parser -> check-import dies (exit 2)"  2 with_stub_json "$CHK" check-import
expect_out "the Microsoft Store stub is named in the error"        'Microsoft Store' with_stub_json "$CHK" check-import
rm -f "$WORK/proj/.git/apex-sync/demo/"check-ok.*
expect     "hook fails CLOSED without a JSON parser"               2 hook_no_json
"$CHK" check-import >/dev/null                       # restore the marker the hook section needs
if [[ -n "$real_python" ]]; then     # the python fallback path never runs in CI, where jq exists
  expect "python fallback works when jq is broken"                 0 without_jq "$CHK" status
else
  echo "skip the python-fallback case: no python3"
fi

# Isolate the file-level planner from the other replica histories.
file_import_case() (
  local version=$1 mode=$2
  mkdir -p "$WORK/file-$version-$mode"
  cd "$WORK/file-$version-$mode" || exit 1
  git init -q
  git config user.email test@example.com
  git config user.name test
  cp "$WORK/proj/apex-sync.json" .
  mkdir -p src/demo/{.apex,pages}
  cp "$WORK/proj/src/demo/application.apx" src/demo/
  printf '{"mmdVersion":"%s.0+1"}\n' "$version" > src/demo/.apex/apexlang.json
  git add -A && git -c commit.gpgsign=false commit -qm baseline || exit 1
  export FAKE_REMOTE="$WORK/remote-$version-$mode"
  mkdir -p "$FAKE_REMOTE" && cp -r src/demo "$FAKE_REMOTE/"
  "$CHK" check-import >/dev/null && "$CHK" record-sync >/dev/null || exit 1
  cp "$WORK/proj/src/demo/p30.apx" src/demo/pages/p00030-one.apx
  if [[ "$mode" == mixed ]]; then echo changed >> src/demo/application.apx; fi
  local output
  output=$("$CHK" check-import) || exit 1
  if [[ "$version/$mode" == 26.2/page ]]; then
    [[ "$output" == *'apex import -id 100 -input src/demo -files src/demo/pages/p00030-one.apx'* ]]
  else
    [[ "$output" != *' -files src/demo/'* ]]
  fi
)
expect "26.2 eligible page yields targeted SQLcl command" 0 file_import_case 26.2 page
expect "26.1 retains full import" 0 file_import_case 26.1 page
expect "26.2 mixed payload retains full import" 0 file_import_case 26.2 mixed

# --- deploy payload. A PASS says the import destroys nothing; it must also say what
# the import PUSHES, because `apex import` replaces the whole app with the LOCAL
# backlog accumulated since the syncpoint.
"$CHK" record-sync >/dev/null
expect_out "in sync -> payload says there is nothing to deploy" 'Nothing to deploy' "$CHK" check-import
printf 'page 31 (\n  name: Two\n)\n' > src/demo/p31.apx
printf 'application 100 (\n  name: Demo v2\n)\n' > src/demo/application.apx    # (no sed -i: BSD sed differs)
git add -A && git commit -qm "local work not yet imported"
expect_out "payload lists the files an import would deploy" 'A[[:space:]]+p31\.apx' "$CHK" check-import
expect_out "payload counts files and commits"              '2 file\(s\), 1 commit\(s\)' "$CHK" check-import
expect_out "payload warns the import replaces the whole app" 'replaces the WHOLE app' "$CHK" check-import
expect_out "status reports the payload too, without an export" 'A[[:space:]]+p31\.apx' "$CHK" status
# zero commits since the syncpoint (work not committed yet) must print "0", on one
# line: `git log | grep -c .` exits 1 on a zero count, which emitted count AND fallback.
"$CHK" record-sync >/dev/null
printf 'page 32 (\n  name: Three\n)\n' > src/demo/p32.apx
expect_out "payload prints a bare 0 when no commits followed the syncpoint" ', 0 commit\(s\)' "$CHK" check-import
rm -f src/demo/p32.apx
git rm -q src/demo/p31.apx && git checkout -q -- src/demo/application.apx
git commit -qm "back to the syncpoint"

# --- a JSON parser that emits CRLF (native tooling on Windows does) must not break
# ignorePaths: the entries are read line by line, so a trailing \r left the prefix
# match failing and the repo-only apex-exports/ showed up as a Builder-side deletion.
mkdir -p "$WORK/crlf"
printf '#!/usr/bin/env bash\nexit 127\n' > "$WORK/crlf/jq" && chmod +x "$WORK/crlf/jq"
# shellcheck disable=SC2016   # the $0 belongs to the awk program the stub runs
printf '#!/usr/bin/env bash\ncommand %s "$@" | awk '"'"'{ printf "%%s\\r\\n", $0 }'"'"'\n' "$(command -v python3)" \
  > "$WORK/crlf/python3" && chmod +x "$WORK/crlf/python3"
# shellcheck disable=SC2030,SC2031
with_crlf_json() { ( export PATH="$WORK/crlf:$PATH"; "$@" ); }
if [[ -n "$real_python" ]]; then
  expect "CRLF-emitting parser still honours ignorePaths"          0 with_crlf_json "$CHK" check-import
else
  echo "skip the CRLF-parser case: no python3"
fi

# --- apex-sync.json is validated as a whole before anything trusts it, with one
# reading shared by jq and python. Read key by key, the two parsers disagreed: python
# iterated a string-valued ignorePaths character by character, so nearly every file
# was excluded from the comparison and the check PASSed without comparing anything.
CFG_FILE="$WORK/proj/apex-sync.json"
with_config() {  # $1 = the JSON to use for one command; the real config is always restored
  local saved rc=0; saved=$(cat "$CFG_FILE"); printf '%s\n' "$1" > "$CFG_FILE"; shift
  "$@" || rc=$?
  printf '%s\n' "$saved" > "$CFG_FILE"; return "$rc"
}
APPCFG='"appId": 100, "appAlias": "demo", "apexlangDir": "src", "sqlclConnection": "fake"'
expect "ignorePaths as a string -> BLOCKED (jq)"              2 with_config "{ $APPCFG, \"ignorePaths\": \"apex-exports/\" }" "$CHK" check-import
if [[ -n "$real_python" ]]; then
  expect "ignorePaths as a string -> BLOCKED (python)"        2 without_jq with_config "{ $APPCFG, \"ignorePaths\": \"apex-exports/\" }" "$CHK" check-import
else
  echo "skip the python config case: no python3"
fi
cp "$WORK/remote/demo/p30.apx" "$WORK/p30.saved"
printf 'page 30 (\n  name: HiddenByAPrefix\n)\n' > "$WORK/remote/demo/p30.apx"
expect "ignorePaths matches segments: \"p\" does not hide p30.apx" 1 with_config "{ $APPCFG, \"ignorePaths\": [\"p\"] }" "$CHK" check-import
mv "$WORK/p30.saved" "$WORK/remote/demo/p30.apx"
NODIR='{ "appId": 100, "appAlias": "demo", "apexlangDir": "nope", "sqlclConnection": "fake" }'
expect "a source dir that does not exist -> check-export BLOCKED (was PASS)" 2 with_config "$NODIR" "$CHK" check-export
expect "a source dir that does not exist -> check-import BLOCKED"            2 with_config "$NODIR" "$CHK" check-import
expect "a connect string as sqlclConnection -> BLOCKED"       2 with_config '{ "appId": 100, "appAlias": "demo", "apexlangDir": "src", "sqlclConnection": "scott/tiger@db" }' "$CHK" check-import
expect "a non-numeric appId -> BLOCKED"                       2 with_config '{ "appId": "abc", "appAlias": "demo", "apexlangDir": "src", "sqlclConnection": "fake" }' "$CHK" check-import
expect "an alias that is not a plain name -> BLOCKED"         2 with_config '{ "appId": 100, "appAlias": "../x", "apexlangDir": "src", "sqlclConnection": "fake" }' "$CHK" check-import
expect "apps[] next to a top-level appId -> BLOCKED"          2 with_config "{ $APPCFG, \"apps\": [] }" "$CHK" check-import
expect "an empty object -> BLOCKED"                           2 with_config '{}' "$CHK" check-import
expect_out "and every missing key is named at once"           'sqlclConnection is missing' with_config '{}' "$CHK" check-import
expect     "doctor on an invalid config -> exit 1, not a crash" 1 with_config '{}' "$CHK" doctor
expect_out "doctor lists the config errors"                   'FAIL +apex-sync.json: appAlias is missing' with_config '{}' "$CHK" doctor
mkdir -p src/demo/deployments && printf '{ "app": { "id": 999 } }\n' > src/demo/deployments/default.json
expect     "deployments/default.json names another app -> BLOCKED" 2 "$CHK" check-import
expect_out "and both ids are named"                           'says app 999, apex-sync.json says 100' "$CHK" check-import
rm -rf src/demo/deployments
"$CHK" check-import >/dev/null

# --- doctor: one command that validates a machine, probing by doing
expect     "doctor passes on a wired project"                      0 "$CHK" doctor
expect_out "doctor names the resolved JSON parser"                 'JSON parser \(probed by execution\)' "$CHK" doctor
expect     "doctor fails when the app is invisible to the connection" 1 \
           env FAKE_APP_COUNT=0 "$CHK" doctor
expect_out "doctor reports the platform"                           'bash .* on ' "$CHK" doctor
# SQLcl must read the APEXlang version this APEX exports (R-8: SQLcl 26.2.0 refused 26.2's own)
mkdir -p src/demo/.apex && printf '{ "mmdVersion" : "26.2.0+3479" }\n' > src/demo/.apex/apexlang.json
expect_out "doctor: SQLcl reads the source's APEXlang version"     "SQLcl reads the source's APEXlang 26.2.0\+3479 \(APEX 26.2.0\)" "$CHK" doctor
expect     "doctor: a SQLcl that cannot read it fails"             1 env FAKE_SQLCL_TOO_OLD=1 "$CHK" doctor
expect_out "doctor: and says to upgrade SQLcl"                     'upgrade SQLcl before importing' env FAKE_SQLCL_TOO_OLD=1 "$CHK" doctor
rm -rf src/demo/.apex

# --- the registered matcher. Every payload below is piped straight into the script,
# which bypasses Claude Code's own matcher dispatch entirely — so a matcher regression
# would pass this suite green. Assert it statically instead, in BOTH places it lives:
# hooks/hooks.json (plugin install) and setup.md (local-clone install) drift apart
# silently otherwise. PowerShell is a separate tool, not an alias of Bash, so a
# Bash-only matcher stops policing a Windows-native session without any symptom.
MATCHER='"matcher": "Bash|PowerShell"'
expect "matcher: hooks.json covers both shell tools"         0 grep -qF "$MATCHER" "$REPO/hooks/hooks.json"
expect "matcher: setup.md documents the same string"         0 grep -qF "$MATCHER" "$SKILL_DIR/setup.md"

# --- first publication into a workspace that has never held this app.
# There is no second replica, so the premise of the gate is absent and blocking
# would leave no way to populate the workspace at all — which is the shape of a
# fresh PROD deploy: create the workspace, then publish. The shortcut must be
# taken ONLY on a definitive answer: an unreadable count means "cannot tell",
# and treating that as "no app" would open the gate on failure.
# And only where no syncpoint exists: with one on record, "not visible" means a wrong
# connection, workspace or appId (or a deleted app), never a fresh workspace.
rm -f "$WORK/proj/.git/apex-sync/demo/"check-ok.*
expect     "app invisible but a syncpoint exists -> BLOCKED"  2 env FAKE_REMOTE_APP_COUNT=0 "$CHK" check-import
expect_out "and the reason names the syncpoint"               'has a syncpoint' env FAKE_REMOTE_APP_COUNT=0 "$CHK" check-import
expect     "and it writes no marker"                          1 test -f "$WORK/proj/.git/apex-sync/demo/check-ok.import"
saved_ref=$(git rev-parse refs/apex-sync/demo)               # the documented escape: set the syncpoint aside
git update-ref -d refs/apex-sync/demo
expect_out "check-import PASSes when the app is not in the workspace yet" \
  "does not exist in the target workspace" env FAKE_REMOTE_APP_COUNT=0 "$CHK" check-import
expect "and it writes the marker, so the publication is allowed" \
  0 hook_in_proj "apex import -input src/app"
git update-ref refs/apex-sync/demo "$saved_ref"

rm -f "$WORK/proj/.git/apex-sync/demo/"check-ok.*
expect_out "an unreadable count does NOT take the shortcut (fails closed)" \
  "Builder exported to scratch" env FAKE_REMOTE_APP_COUNT= "$CHK" check-import
"$CHK" check-import >/dev/null                       # restore the marker for the hook section

# --- enforcement hook
expect "hook: fresh marker allows apex import"               0 hook_in_proj "apex import -applicationid 100"
expect "hook: fresh marker allows it under PowerShell too"   0 hook_in_proj "apex import -applicationid 100" PowerShell
rm -f "$WORK/proj/.git/apex-sync/demo/"check-ok.*
expect "hook: no marker blocks apex import"                  2 hook_in_proj "apex import -applicationid 100"
expect "hook: file-only import needs a fresh check too"       2 hook_in_proj "apex import -files pages/p00030-one.apx"
expect "hook: short file selector needs a fresh check"        2 hook_in_proj "apex imp -fi pages/p00030-one.apx"
# The verdict must come from the command TEXT, never from which shell tool asked:
# both tools carry the same tool_input.command, and the hook runs nothing of the
# caller's shell. That is what makes widening the matcher safe.
expect "hook: no marker blocks it under PowerShell too"      2 hook_in_proj "apex import -applicationid 100" PowerShell
expect "hook: no marker blocks apex export"                  2 hook_in_proj "sql <<< 'apex export -dir x'"
expect "hook: unrelated command passes"                      0 hook_in_proj "ls -la"

# --- the Preflight of apexlang-delivery (step 0) authorizes nothing: `apps` and `doctor` exit 0 on a wired repo,
# and still write no marker, so the hook keeps blocking the import. Only a PASSing check-import opens it (GATES.md).
expect "preflight: apps exits 0"                              0 "$CHK" apps
expect "preflight: doctor exits 0"                            0 "$CHK" doctor
shopt -s nullglob; check_ok_markers=("$WORK"/proj/.git/apex-sync/demo/check-ok.*); shopt -u nullglob
expect "preflight: neither wrote a marker"                    0 test "${#check_ok_markers[@]}" -eq 0
expect "preflight: the hook still blocks the import"          2 hook_in_proj "apex import -applicationid 100"
# --- a git repo WITHOUT apex-sync.json: the hook polices no import there (exit 0), but it is not inert — a `cd` to a
# directory computed at run time is refused (false positive reproduced by the F-03 audit). setup.md section 3 says so.
mkdir -p "$WORK/noconf-repo" && git -C "$WORK/noconf-repo" init -q
hook_noconf() { printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$1" "$WORK/noconf-repo" | "$HOOK"; }
expect "no config: an import is not policed (exit 0)"         0 hook_noconf 'sql -name dev <<< \"apex import -input src/app\"'
expect "no config: the deploy script is not policed (exit 0)" 0 hook_noconf 'bash deploy-apex-app.sh src/app'
# shellcheck disable=SC2016  # the $B is the point: the hook must see it unexpanded
expect_out "no config: a cd to a computed path is still refused" 'computed at run time' hook_noconf 'B=/x; cd $B/y; cat deploy-apex-app.sh'
# shellcheck disable=SC2016
expect "no config: ... with exit 2"                           2 hook_noconf 'B=/x; cd $B/y; cat deploy-apex-app.sh'

# --- mentioning the subcommand is not invoking it. These five all used to be
# blocked, because the matcher looked for the bare phrase anywhere in the
# command text. That made ordinary work impossible while the guard was on: a
# grep whose PATTERN contains the phrase, a commit message that explains what
# the guard does, and — the one that forced the change — editing the guard's own
# source. A gate that obstructs reading itself is a gate people disable.
# The rule now is that a flag the subcommand cannot run without must also be
# present, which every real invocation carries.
expect "hook: a grep whose pattern mentions it passes"       0 hook_in_proj "grep -n 'apex export' file.sh"
expect "hook: a commit message that mentions it passes"      0 hook_in_proj "git commit -m 'why apex import clobbers the replica'"
expect "hook: reading the guard source passes"               0 hook_in_proj "sed -n '1,40p' apex-sync-check.sh"

# The flag is searched for anywhere in the command, not right after the
# subcommand: grep is line-based, so a heredoc that puts the flag on the next
# line would otherwise slip through the narrowed matcher.
expect "hook: flag on the next line of a heredoc still blocks" 2 hook_in_proj "sql <<EOF\napex import -input src/app\nEOF"
expect "hook: outside an onboarded repo passes"              0 hook_out_repo

# --- Oracle's 26.1 apexlang-generation routes its import through apexctl, which runs
# `apex import` inside a SQLcl subprocess — the literal string never appears in the
# command the hook sees, so matching only that string stopped catching real imports.
RT='node tools/apexctl.mjs runtime roundtrip --app-path /a --db-connection-name c --import-intent validate-and-import'
expect "hook: apexctl roundtrip blocked without a marker"    2 hook_in_proj "$RT"
# The default intent is validate-only; blocking the bare roundtrip anyway is deliberate.
expect "hook: bare roundtrip (default validate-only) still blocked" 2 hook_in_proj "node tools/apexctl.mjs runtime roundtrip --app-path /a --db-connection-name c"
"$CHK" check-import >/dev/null
expect "hook: apexctl roundtrip allowed with a fresh marker" 0 hook_in_proj "$RT"
expect "hook: offline apexctl validate passes"               0 hook_in_proj "node tools/apexctl.mjs apexlang validate --app-path /a"

# --- every other import lane. A payload is built with real JSON escaping here, so
# commands can carry quotes and real newlines.
json_esc() { local s=$1; s=${s//\\/\\\\}; s=${s//\"/\\\"}; s=${s//$'\n'/\\n}; s=${s//$'\t'/\\t}; s=${s//$'\r'/\\r}; printf '%s' "$s"; }
hook_at()  { printf '{"tool_name":"%s","tool_input":{"command":"%s"},"cwd":"%s"}' "${3:-Bash}" "$(json_esc "$2")" "$(json_esc "$1")" | "$HOOK"; }
hook_cmd() { hook_at "$WORK/proj" "$@"; }
rm -f "$MK"/check-ok.*
# Oracle's apexlang-deploy (26.1/26.2) runs `apex import` inside its own heredoc: the
# phrase never reaches the hook. Naming the script is an import unless every segment
# of the command is a plain reader.
DEPLOY='SQLCL_BIN=/opt/sqlcl/bin/sql SQLCL_CONNECTION_STRING=x bash /o/apexlang-deploy/scripts/deploy-apex-app.sh src/demo'
expect "hook: Oracle deploy script blocked without a marker"   2 hook_cmd "$DEPLOY"
expect "hook: deploy via a quoted path with spaces blocked"    2 hook_cmd 'bash "/my dir/deploy-apex-app.sh" "src/demo"'
expect "hook: deploy via bash -c blocked"                      2 hook_cmd 'bash -c "deploy-apex-app.sh src/demo"'
expect "hook: deploy from PowerShell blocked"                  2 hook_cmd "& 'C:\\o\\deploy-apex-app.sh' src/demo" PowerShell
expect "hook: deploy piped into a shell blocked"               2 hook_cmd 'cat deploy-apex-app.sh | bash -s src/demo'
expect "hook: deploy inside an if blocked"                     2 hook_cmd 'if ./deploy-apex-app.sh src/demo; then echo ok; fi'
expect "hook: reading the deploy script passes (cat)"          0 hook_cmd 'cat skills/x/deploy-apex-app.sh'
expect "hook: reading the deploy script passes (grep | head)"  0 hook_cmd "grep -n 'apex import' deploy-apex-app.sh | head -5"
expect "hook: reading the deploy script passes (sed)"          0 hook_cmd "sed -n '1,40p' deploy-apex-app.sh"
expect "hook: linting the deploy script passes"                0 hook_cmd 'shellcheck deploy-apex-app.sh'
expect "hook: Oracle's compile script is never gated"          0 hook_cmd 'bash /o/apexlang-compile/scripts/validate-apex-app.sh src/demo'
# A bare `apex import` imports the current directory: with a SQLcl launcher in the
# command it is a real import even without a flag.
expect "hook: bare apex import fed to sql blocked"             2 hook_cmd 'sql -name fake <<< "apex import"'
expect "hook: bare apex import piped to sql blocked"           2 hook_cmd 'echo "apex import" | sql /nolog'
expect "hook: \$SQLCL_BIN heredoc import blocked"              2 hook_cmd $'"$SQLCL_BIN" "$C" <<EOF\napex import\nEOF'
expect "hook: apex export-application blocked"                 2 hook_cmd 'sql -name fake <<< "apex export-application -api 100"'
expect "hook: --runtime-action validate-and-import blocked"    2 hook_cmd 'node tools/apexctl.mjs runtime --runtime-action validate-and-import'
"$CHK" check-import >/dev/null
expect "hook: the deploy script allowed with a fresh marker"   0 hook_cmd "$DEPLOY"

# --- an agent must not overrule the guard: forcing a syncpoint and writing the
# guard's own markers/refs/state are refused even with a fresh marker.
expect "hook: record-sync --force refused"                     2 hook_cmd 'skills/apex-sync-guard/scripts/apex-sync-check.sh record-sync --force'
expect "hook: touching a marker refused"                       2 hook_cmd 'touch .git/apex-sync/demo/check-ok.import'
expect "hook: writing a marker by redirection refused"         2 hook_cmd 'echo {} > .git/apex-sync/demo/check-ok.import'
expect "hook: deleting the syncpoint ref refused"              2 hook_cmd 'git update-ref -d refs/apex-sync/demo'
expect "hook: reading a marker passes"                         0 hook_cmd 'cat .git/apex-sync/demo/check-ok.import'
expect "hook: removing a marker passes (it only withdraws)"    0 hook_cmd 'rm -f .git/apex-sync/demo/check-ok.export'
expect "hook: running the check itself passes"                 0 hook_cmd 'skills/apex-sync-guard/scripts/apex-sync-check.sh check-import'

# --- the hook fails closed once a command is relevant: an onboarded repo it cannot
# read, a config it cannot parse, a marker age it cannot compute — all block.
expect "hook: config {} blocks an import"                      2 with_config '{}' hook_cmd 'apex import -input src/demo'
expect "hook: apps that is not an array blocks"                2 with_config '{ "apps": "x" }' hook_cmd 'apex import -input src/demo'
mkdir -p "$WORK/notgit" && printf '{ "appId": 1, "appAlias": "x" }\n' > "$WORK/notgit/apex-sync.json"
expect "hook: apex-sync.json where git cannot resolve a repo blocks" 2 hook_at "$WORK/notgit" 'apex import -input src/demo'
mkdir -p "$WORK/badgit"
printf '#!/usr/bin/env bash\necho "fatal: detected dubious ownership" >&2\nexit 128\n' > "$WORK/badgit/git" && chmod +x "$WORK/badgit/git"
# shellcheck disable=SC2030,SC2031
with_bad_git() { ( export PATH="$WORK/badgit:$PATH"; "$@" ); }
expect "hook: an onboarded repo git refuses blocks"            2 with_bad_git hook_cmd 'apex import -input src/demo'
mkdir -p "$WORK/badstat"
printf '#!/usr/bin/env bash\necho garbage\n' > "$WORK/badstat/stat" && chmod +x "$WORK/badstat/stat"
# shellcheck disable=SC2030,SC2031
with_bad_stat() { ( export PATH="$WORK/badstat:$PATH"; "$@" ); }
expect "hook: a marker age that cannot be computed blocks"     2 with_bad_stat hook_cmd 'apex import -input src/demo'
rm -f "$MK"/check-ok.*
# shellcheck disable=SC2030,SC2031
deploy_no_json() { ( export PATH="$WORK/stub:$PATH"; hook_cmd 'cat deploy-apex-app.sh' ); }
expect "hook: without a JSON parser even a read of the deploy script blocks" 2 deploy_no_json

# --- sync-result v1 (framework/schemas/sync-result.schema.json). Every gate run leaves
# its verdict as JSON; the contract tier validates each one this suite makes the script
# emit (SYNC_RESULT_CAPTURE_DIR). Here: that each says what its exit code says, with
# the reason, the marker and what it rests on — and that it cannot be stale or leak.
if command -v jq >/dev/null 2>&1 && printf '{}' | jq -e . >/dev/null 2>&1; then
  rget1() { jq -r --arg p "$2" 'getpath($p | split(".") | map(tonumber? // .)) | if . == null then "null" else tostring end' "$1" | tr -d '\r'; }
else
  rget1() { "$(command -v python3 || command -v python)" -c '
import json, sys
d = json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."):
    d = d[int(k)] if isinstance(d, list) else d.get(k) if isinstance(d, dict) else None
print("null" if d is None else json.dumps(d) if isinstance(d, bool) else d)' "$1" "$2" | tr -d '\r'; }
fi
rget() {  # $1 = result file, rest = dotted paths (reasons.0.code) → their values, space-separated
  local f=$1 p out=""; shift
  for p in "$@"; do out+="${out:+ }$(rget1 "$f" "$p")"; done
  printf '%s\n' "$out"
}
RES_I="$MK/last-check-import.json"; RES_E="$MK/last-check-export.json"; RES_R="$MK/last-record-sync.json"

expect     "result: check-import PASS -> exit 0"                 0 "$CHK" check-import
expect_out "the result says PASS, with the marker written"       '^check-import PASS BUILDER_UNCHANGED true fake$' \
           rget "$RES_I" operation status reasons.0.code marker.written context.target.connectionName
expect_out "it names the SQLcl and the APEX that exported"       '^26\.2\.0\.181\.2110 24\.2\.0$' \
           rget "$RES_I" context.target.sqlclVersion context.target.apexVersion
expect_out "it rests on the export, which exited 0"              '^command 0 apex export -applicationid 100 -expType APEXLANG -dir <scratch>$' \
           rget "$RES_I" evidence.1.kind evidence.1.exitCode evidence.1.command
expect_out "it pins the repo revision and the syncpoint"         "^$(git rev-parse HEAD) $(git rev-parse refs/apex-sync/demo) null$" \
           rget "$RES_I" context.repo.commit syncpoint.commit context.task
expect_out "the run prints where the result is"                  'result: [^[:space:]]+last-check-import\.json' "$CHK" check-import
expect     "hook: reading a result in place passes"              0 hook_cmd 'jq -r .status .git/apex-sync/demo/last-check-import.json'
mkdir -p src/demo/.apex && printf '{ "mmdVersion" : "26.1.0+3102" }\n' > src/demo/.apex/apexlang.json
"$CHK" check-import >/dev/null
expect_out "it carries the app's APEXlang version (.apex/apexlang.json)" '^26\.1\.0\+3102$' rget "$RES_I" app.mmdVersion
rm -rf src/demo/.apex

cp "$WORK/remote/demo/p30.apx" "$WORK/p30.saved"
printf 'page 30 (\n  name: ResultConflict\n)\n' > "$WORK/remote/demo/p30.apx"
expect     "result: Builder moved -> CONFLICT, exit 1"           1 "$CHK" check-import
expect_out "the result says CONFLICT, no marker, and what moved" '^CONFLICT BUILDER_DIVERGED false M src/demo/p30\.apx$' \
           rget "$RES_I" status reasons.0.code marker.written changes.0.status changes.0.path
expect     "record-sync over the CONFLICT -> BLOCKED"            2 "$CHK" record-sync
expect_out "its result says why, and records nothing"           '^BLOCKED NO_FRESH_CHECK false$' \
           rget "$RES_R" status reasons.0.code syncpoint.recorded
mv "$WORK/p30.saved" "$WORK/remote/demo/p30.apx"

echo "-- dirty" >> src/demo/p30.apx; printf 'page 33 (\n)\n' > src/demo/p33.apx
expect     "result: dirty tree -> check-export FAIL, exit 1"     1 "$CHK" check-export
expect_out "the result says FAIL, no marker"                     '^FAIL LOCAL_DIRTY false$' rget "$RES_E" status reasons.0.code marker.written
expect_out "and names the modified file"                         '"status": "M", "path": "src/demo/p30\.apx"' cat "$RES_E"
expect_out "and the untracked one"                               '"status": "A", "path": "src/demo/p33\.apx"' cat "$RES_E"
git checkout -q -- src/demo/p30.apx; rm -f src/demo/p33.apx

"$CHK" check-import >/dev/null
expect     "result: record-sync after a fresh check -> exit 0"   0 "$CHK" record-sync
expect_out "its result records the basis and the new syncpoint"  "^PASS fresh-check true $(git rev-parse refs/apex-sync/demo)$" \
           rget "$RES_R" status basis syncpoint.recorded syncpoint.commit

EV="$WORK/proj/.apex-evidence"
expect     "--task: the result also goes to the evidence dir"    0 "$CHK" check-import --task T-1
expect_out "under the task, with the task in its context"        '^PASS T-1$' rget "$EV/T-1/sync-demo-check-import.json" status context.task
# GAP-14 B: the run takes its task-dir copy before the work
ok()  { echo "ok   $1"; pass=$((pass+1)); }
bad() { echo "FAIL $1"; fail=$((fail+1)); }
expect     "a second check-import --task T-1"                    0 "$CHK" check-import --task T-1
if [[ -f "$EV/T-1/sync-demo-check-import.json.prev" && ! -e "$EV/T-1/sync-demo-check-import.json.lock" && -f "$EV/T-1/sync-demo-check-import.json" ]]; then
  ok "the previous task copy is .prev, the new one is current, no lock is left"; else bad "claim: .prev or lock wrong"; fi
sleep 30 & HOLD=$!
printf '%s R-1\n' "$HOLD" > "$EV/T-1/sync-demo-check-import.json.lock"
CUR=$(cat "$EV/T-1/sync-demo-check-import.json")
expect     "a live lock on the task copy -> BLOCKED"            2 "$CHK" check-import --task T-1
if [[ "$(cat "$EV/T-1/sync-demo-check-import.json")" == "$CUR" && -f "$EV/T-1/sync-demo-check-import.json.lock" ]]; then ok "  ...the other producer's file and lock are untouched"; else bad "claim: a live lock was overridden"; fi
kill "$HOLD" 2>/dev/null || true; wait "$HOLD" 2>/dev/null || true
expect     "a lock of a pid that is gone is replaced"            0 "$CHK" check-import --task T-1
if [[ ! -e "$EV/T-1/sync-demo-check-import.json.lock" ]]; then ok "  ...and no lock is left"; else bad "claim: a stale lock stayed"; fi
printf 'junk\n' > "$EV/T-1/sync-demo-check-import.json.lock"
expect     "an unreadable lock -> BLOCKED"                       2 "$CHK" check-import --task T-1
rm -f "$EV/T-1/sync-demo-check-import.json.lock"
# M38-01: a stale lock is replaced only under <lock>.recover; a recovery already in progress refuses the second contender
true & HOLD=$!; wait "$HOLD" 2>/dev/null || true; sleep 1       # a pid that is gone
printf '%s R-0 x\n' "$HOLD" > "$EV/T-1/sync-demo-check-import.json.lock"; : > "$EV/T-1/sync-demo-check-import.json.lock.recover"
expect     "a recovery in progress on the task copy -> BLOCKED"  2 "$CHK" check-import --task T-1
if [[ -f "$EV/T-1/sync-demo-check-import.json.lock" && -f "$EV/T-1/sync-demo-check-import.json.lock.recover" ]]; then ok "  ...the stale lock and the recovery guard are untouched"; else bad "claim: a recovery in progress was overridden"; fi
rm -f "$EV/T-1/sync-demo-check-import.json.lock" "$EV/T-1/sync-demo-check-import.json.lock.recover"
expect     "no lock and no guard is left after a normal run"     0 "$CHK" check-import --task T-1
if [[ ! -e "$EV/T-1/sync-demo-check-import.json.lock" && ! -e "$EV/T-1/sync-demo-check-import.json.lock.recover" ]]; then ok "  ...neither file stays"; else bad "claim: a lock or guard stayed"; fi
expect_out "no run id in the result without APEX_RUN_ID (GAP-14)" '^null$' rget "$EV/T-1/sync-demo-check-import.json" context.runId
APEX_RUN_ID=R-3 "$CHK" check-import --task T-1 >/dev/null 2>&1 || true
expect_out "APEX_RUN_ID is written to context.runId"             '^R-3$' rget "$EV/T-1/sync-demo-check-import.json" context.runId
APEX_RUN_ID='bad id' "$CHK" check-import --task T-1 >/dev/null 2>&1 || true
expect_out "an invalid APEX_RUN_ID is left out"                  '^null$' rget "$EV/T-1/sync-demo-check-import.json" context.runId
expect_out "the evidence dir is created ignored"                 '^\*$' cat "$EV/.gitignore"
expect_out_not "so the project repo stays clean"                 'apex-evidence' git status --porcelain
expect     "a task id that would leave the evidence dir -> 2"    2 "$CHK" check-import --task ../x
expect     "--task outside the gate commands -> 2"               2 "$CHK" status --task T-1
expect     "--task without a value -> 2"                         2 "$CHK" check-import --task

# A result is read by someone else, possibly much later: while the run is going it
# must already say UNKNOWN — never the verdict of the run before.
peek_result() {
  FAKE_PEEK_FROM="$RES_I" FAKE_PEEK_TO="$WORK/peek.json" "$CHK" check-import >/dev/null 2>&1
  rget "$WORK/peek.json" status reasons.0.code
}
expect_out "mid-run, the result already says UNKNOWN"            '^UNKNOWN INTERRUPTED$' peek_result

# An export that "succeeds" with nothing in it is not a verdict. Run with HOME set to
# the scratch parent, the message that names the scratch dir must not name the home.
expect     "result: an empty export -> exit 3"                   3 env HOME="$WORK" FAKE_EXPORT_EMPTY=1 "$CHK" check-import
expect_out "the result says UNKNOWN, no marker"                  '^UNKNOWN EXPORT_FAILED false$' rget "$RES_I" status reasons.0.code marker.written
# shellcheck disable=SC2088   # a literal '~/': the redacted form is what is asserted
expect_out "its message keeps the path, home-relative"           '~/apex-sync-remote-' rget "$RES_I" reasons.0.message
expect     "and the home path itself never lands in it"          1 grep -qF "$WORK/" "$RES_I"
"$CHK" check-import >/dev/null

# --- what an earlier version of this suite let through (found in review). Each case
# below failed before its fix: none of them is a mention, all of them reached a Builder.

# The hook resolves its repo from the session cwd. A command that moves into — or points
# at — an onboarded repo from elsewhere was checked against no marker at all.
mkdir -p "$WORK/notrepo" "$WORK/plainrepo" && git -C "$WORK/plainrepo" init -q
"$CHK" check-import >/dev/null                                   # even a fresh marker does not help
expect "hook reach: cd into an onboarded repo from outside blocks"   2 hook_at "$WORK/notrepo" "cd $WORK/proj && sql -name fake <<< \"apex import -input src/demo\""
expect "hook reach: an absolute -input into it from outside blocks"  2 hook_at "$WORK/notrepo" "sql -name fake <<< \"apex import -input $WORK/proj/src/demo\""
expect "hook reach: from a repo that is not onboarded, too"          2 hook_at "$WORK/plainrepo" 'cd ../proj && apex import -input src/demo'
expect "hook reach: an export into it from outside"                  2 hook_at "$WORK/notrepo" "sql -name fake <<< \"apex export -applicationid 100 -dir $WORK/proj/src\""
expect "hook reach: writing its markers from outside"                2 hook_at "$WORK/notrepo" "touch $WORK/proj/.git/apex-sync/demo/check-ok.import"
expect_out "and the block names the repo to run from"                "reaches $(cd "$WORK/proj" && pwd -P)" hook_at "$WORK/notrepo" "cd $WORK/proj && apex import -input src/demo"
# shellcheck disable=SC2016   # the literal $PROJ is the point
expect "hook reach: a cd computed at run time blocks"                2 hook_cmd 'cd "$PROJ" && apex import -input src/demo'
expect "hook reach: a cd inside the session's own repo is fine"      0 hook_cmd 'cd src && sql -name fake <<< "apex import -input demo"'
expect "hook reach: reading another repo stays a read"               0 hook_at "$WORK/notrepo" "ls $WORK/proj/src"

# A check speaks for the Builder it compared, through its connection.
expect     "hook: a connection other than the app's blocks"          2 hook_cmd 'sql -name prod <<< "apex import -input src/demo"'
expect_out "and says which"                                          "connects through 'prod', but app 'demo' is checked through 'fake'" hook_cmd 'sql -name prod <<< "apex import -input src/demo"'
expect     "hook: the app's own connection passes"                   0 hook_cmd 'sql -name fake <<< "apex import -input src/demo"'

# A parser that reads nothing out of a payload that carries a command must not read
# as "no command".
mkdir -p "$WORK/mutejq" && printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 0\n' > "$WORK/mutejq/jq" && chmod +x "$WORK/mutejq/jq"
# shellcheck disable=SC2030,SC2031
with_mute_jq() { ( export PATH="$WORK/mutejq:$PATH"; "$@" ); }
rm -f "$MK"/check-ok.*
expect "hook: a parser that reads an empty command still blocks"     2 with_mute_jq hook_cmd 'apex import -input src/demo'

# The python lane is the one Git for Windows users get (it ships no jq).
if [[ -n "$real_python" ]]; then
  expect "hook (python): no marker blocks an import"                 2 without_jq hook_cmd 'apex import -input src/demo'
  "$CHK" check-import >/dev/null
  expect "hook (python): a fresh marker allows it"                   0 without_jq hook_cmd 'apex import -input src/demo'
else
  echo "skip hook (python) cases: no python3"
fi

# A crash inside the hook must block: Claude Code lets the command run on any exit but 2.
mkdir -p "$WORK/brokenhook/lib" && cp "$HOOK" "$WORK/brokenhook/" && printf 'exit 1\n' > "$WORK/brokenhook/lib/sync-config.sh"
broken_hook() { printf '{"tool_input":{"command":"%s"},"cwd":"%s"}' "$(json_esc "$1")" "$WORK/proj" | bash "$WORK/brokenhook/apex-sync-hook.sh"; }
expect "hook: a crash inside the guard blocks (the EXIT trap)"       2 broken_hook 'apex import -input src/demo'

# A marker dated in the future is no marker (clock skew, or a forged mtime).
"$CHK" check-import >/dev/null
touch_at "$MK/check-ok.import" $(( $(date +%s) + 300 ))
expect "hook: a marker dated in the future is no marker"             2 hook_cmd 'apex import -input src/demo'

# A check that stops early still withdraws the marker of its direction: the earlier
# PASS must not outlive a re-check that could not run.
"$CHK" check-import >/dev/null
expect "a check-import with a bad option -> BLOCKED"                 2 "$CHK" check-import --task ../x
expect "and the earlier PASS's marker is withdrawn"                  1 test -f "$MK/check-ok.import"
"$CHK" check-import >/dev/null
expect "a check-import over an invalid config -> BLOCKED"            2 with_config '{ "appId": "abc", "appAlias": "demo", "apexlangDir": "src", "sqlclConnection": "fake" }' "$CHK" check-import
expect "and the marker is withdrawn too"                             1 test -f "$MK/check-ok.import"

# An erroring count query means "cannot tell", never "no app here" — with no
# syncpoint the shortcut would publish over a divergent Builder.
saved_ref=$(git rev-parse refs/apex-sync/demo)
git update-ref -d refs/apex-sync/demo
cp "$WORK/remote/demo/p30.apx" "$WORK/p30.saved"
printf 'page 30 (\n  name: DivergedNoBase\n)\n' > "$WORK/remote/demo/p30.apx"
expect     "a count query that errors, no syncpoint -> no PASS"      1 env FAKE_APPCOUNT_FAIL=1 "$CHK" check-import
expect_out "it compared the replicas instead"                        '^CONFLICT BOOTSTRAP_DIVERGED$' rget "$RES_I" status reasons.0.code
mv "$WORK/p30.saved" "$WORK/remote/demo/p30.apx"
git update-ref refs/apex-sync/demo "$saved_ref"

# A PASS that cannot be written down is not a PASS.
expect     "a PASS whose marker cannot be written -> exit 3"         3 env FAKE_MARKER_DIR="$MK/check-ok.import" "$CHK" check-import
expect_out "and its result says UNKNOWN"                             '^UNKNOWN UNEXPECTED_ERROR false$' rget "$RES_I" status reasons.0.code marker.written
expect     "and the hook sees no marker"                             2 hook_cmd 'apex import -input src/demo'
rmdir "$MK/check-ok.import"
case "${OSTYPE:-}" in
  msys*|cygwin*) echo "skip the unwritable-state case: POSIX modes are synthetic on Windows" ;;
  *) if [[ $(id -u) -eq 0 ]]; then echo "skip the unwritable-state case: root writes anywhere"
     else
       expect "a PASS whose result cannot be written -> exit 3"      3 env FAKE_LOCK_DIR="$MK" "$CHK" check-import
       chmod u+w "$MK"
       expect "and no marker is left behind"                         1 test -f "$MK/check-ok.import"
     fi ;;
esac
"$CHK" check-import >/dev/null

# record-sync's own freshness test: a future-dated import marker is no basis.
cp "$WORK/remote/demo/p30.apx" "$WORK/p30.saved"
printf 'page 30 (\n  name: FutureBasis\n)\n' > "$WORK/remote/demo/p30.apx"
printf '{"check":"import"}\n' > "$MK/check-ok.import" && touch_at "$MK/check-ok.import" $(( $(date +%s) + 300 ))
expect "record-sync: a marker dated in the future is no basis"       2 "$CHK" record-sync
mv "$WORK/p30.saved" "$WORK/remote/demo/p30.apx"

# A user's git config must not hide new work from check-export.
git config status.showUntrackedFiles no
printf 'page 50 (\n)\n' > src/demo/p50.apx
expect "check-export sees untracked work whatever status.showUntrackedFiles says" 1 "$CHK" check-export
rm -f src/demo/p50.apx; git config --unset status.showUntrackedFiles

# The evidence dir is ignored even when someone else created it first.
rm -rf "$EV"; mkdir -p "$EV"
"$CHK" check-import --task T-2 >/dev/null
expect_out "the evidence dir gets its .gitignore when it already existed" '^\*$' cat "$EV/.gitignore"
"$CHK" check-import >/dev/null

# --- setup.md §4 is how a user proves the wiring on a real install. Its commands
# must be the ones written there AND must trip the hook as its table says: a smoke
# command the hook lets through "passes" on a broken install. (`echo "apex export"`
# was that command once the bare mention stopped counting as an export.)
SMOKE_EXPORT='echo "apex export -applicationid 1"'
SMOKE_IMPORT='echo "apex import -input x"'
expect "setup.md §4 documents the export smoke command"         0 grep -qF "$SMOKE_EXPORT" "$SKILL_DIR/setup.md"
expect "setup.md §4 documents the import smoke command"         0 grep -qF "$SMOKE_IMPORT" "$SKILL_DIR/setup.md"
rm -f "$MK"/check-ok.*
expect "setup.md §4 row 1: no marker -> blocked"                2 hook_cmd "$SMOKE_EXPORT"
"$CHK" check-export >/dev/null
expect "setup.md §4 row 2: fresh export marker -> allowed"      0 hook_cmd "$SMOKE_EXPORT"
touch_at "$MK/check-ok.export" $(( $(date +%s) - 360 ))
expect "setup.md §4 row 3: marker past the TTL -> blocked"      2 hook_cmd "$SMOKE_EXPORT"
"$CHK" check-export >/dev/null
printf 'page 79 (\n  name: AfterTheCheck\n)\n' > src/demo/p79.apx
expect "setup.md §4 row 4: source changed after it -> blocked"  2 hook_cmd "$SMOKE_EXPORT"
rm -f src/demo/p79.apx
expect "setup.md §4 row 5: export marker only, import -> blocked" 2 hook_cmd "$SMOKE_IMPORT"
# the marker setup.md tells a user to write for its sandbox: no hook-test/ dir → git's empty tree
SB="$WORK/sb"; mkdir -p "$SB/repo" && git -C "$SB/repo" init -q && mkdir -p "$SB/repo/.git/apex-sync/hook-test"
printf '{ "appId": 1, "appAlias": "hook-test" }\n' > "$SB/repo/apex-sync.json"
sb_marker=$(sed -n "s/^printf '\(.*\)\\\\n' > \"\$M\/check-ok.export\"$/\1/p" "$SKILL_DIR/setup.md")
printf '%s\n' "$sb_marker" > "$SB/repo/.git/apex-sync/hook-test/check-ok.export"
sb_hook() { printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$1" "$SB/repo" | "$HOOK"; }
expect "setup.md §4: its sandbox marker is one the hook accepts" 0 sb_hook "$SMOKE_EXPORT"
expect "and the bare mention it warns against is not an export" 0 hook_cmd 'echo "apex export"'

# --- SQLcl's short forms are invocations too: `apex imp -i dir` imported unchecked,
# because only the long names were matched. Options count only AFTER the
# subcommand — a search like `grep -i "apex import"` is not one.
rm -f "$MK"/check-ok.*
expect "hook: apex imp -i (short forms) blocked"               2 hook_cmd 'apex imp -i src/demo'
expect "hook: apex exap -api (short forms) blocked"            2 hook_cmd 'apex exap -api 100 -dir src'
expect "hook: apex ex -di (short forms) blocked"               2 hook_cmd 'apex ex -api 100 -di src'
expect "hook: a grep -i for the phrase passes"                 0 hook_cmd 'grep -i "apex import" README.md'
expect "hook: an option of another command passes"             0 hook_cmd 'echo "apex import"; ls -i'

# --- several apps in one repo (apps[]): a second app shares the source root and the
# connection, and the stub exports each app by id. Each app keeps its own syncpoint,
# markers and results; a gate always names the app it acts on; the hook requires the
# marker of the app a command acts on and blocks what it cannot trace to one.
mkdir -p src/sales && printf 'application 200 (\n  name: Sales\n)\n' > src/sales/application.apx
printf 'page 40 (\n  name: Orders\n)\n' > src/sales/p40.apx
git add -A && git commit -qm "a second app"
cp -r src/sales "$WORK/remote/sales"
printf '100 demo\n200 sales\n' > "$WORK/remote/ids"
SINGLE_CFG=$(cat "$CFG_FILE")
MULTI_CFG='{ "apexlangDir": "src", "sqlclConnection": "fake", "ignorePaths": ["apex-exports/"],
  "apps": [ { "appId": 100, "appAlias": "demo" },
            { "appId": 200, "appAlias": "sales", "testUser": "QA_SALES", "runtimeUrl": "https://apex.example/ords/r/ws/sales/" } ] }'
printf '%s\n' "$MULTI_CFG" > "$CFG_FILE"
MK2="$WORK/proj/.git/apex-sync/sales"
TAB=$'\t'

expect     "multi: a gate without --app -> BLOCKED"            2 "$CHK" check-import
expect_out "and it names the apps to choose from"              'name the one to check-import: --app <demo\|sales>' "$CHK" check-import
expect     "multi: --app naming no app -> BLOCKED"             2 "$CHK" check-import --app nope
expect_out "and it lists the declared ones"                    "declares no app 'nope' — it declares: demo sales" "$CHK" check-import --app nope
expect     "multi: --app that is no alias at all -> 2"         2 "$CHK" check-import --app ../x
"$CHK" check-import --app demo >/dev/null 2>&1 || true            # demo may not be fresh yet: try
mkdir -p "$WORK/proj/.git/apex-sync/demo" && printf '{}\n' > "$WORK/proj/.git/apex-sync/demo/check-ok.import"
expect     "multi: a check without --app -> BLOCKED"           2 "$CHK" check-import
expect     "and it withdraws that direction for every app"     1 test -f "$WORK/proj/.git/apex-sync/demo/check-ok.import"
expect_out "multi: apps applies the top-level defaults"        "^demo${TAB}100${TAB}src/demo${TAB}fake${TAB}${TAB}\$" "$CHK" apps
expect_out "multi: and each app's own settings"                "^sales${TAB}200${TAB}src/sales${TAB}fake${TAB}QA_SALES${TAB}https://apex.example/ords/r/ws/sales/\$" "$CHK" apps
expect     "multi: check-import --app sales bootstraps sales"  0 "$CHK" check-import --app sales
expect     "and gives sales its own syncpoint"                 0 git rev-parse -q --verify refs/apex-sync/sales
expect     "and its own marker"                                0 test -f "$MK2/check-ok.import"
expect_out "and its own result"                                '^sales PASS BOOTSTRAP_IN_SYNC$' rget "$MK2/last-check-import.json" app.appAlias status reasons.0.code
expect     "multi: demo keeps its own syncpoint"               0 "$CHK" check-import --app demo
expect_out "multi: status covers every app"                    "status \(app 200 'sales'" "$CHK" status
expect_out "multi: status --app covers just that one"          "status \(app 100 'demo'" "$CHK" status --app demo
expect_out_not "and not the other"                             "'sales'" "$CHK" status --app demo
expect     "multi: doctor covers every app"                    0 "$CHK" doctor
expect_out "and reports each"                                  "app 200 'sales' — source src/sales" "$CHK" doctor

# An export writes its app's tree under the shared apexlangDir — not the other app's.
echo "-- wip" >> src/sales/p40.apx
expect     "multi: sales dirty -> check-export demo PASSes"    0 "$CHK" check-export --app demo
expect     "multi: sales dirty -> check-export sales FAILs"    1 "$CHK" check-export --app sales
echo "-- wip" >> src/demo/p30.apx
expect     "multi: demo dirty -> check-export demo FAILs"      1 "$CHK" check-export --app demo
git checkout -q -- src/sales/p40.apx src/demo/p30.apx

rm -f "$MK"/check-ok.* "$MK2"/check-ok.*
"$CHK" check-import --app demo >/dev/null                           # only demo is fresh
expect "hook multi: demo's import with demo's check"           0 hook_cmd 'sql -name fake <<< "apex import -input src/demo"'
expect "hook multi: sales' import needs sales' check"          2 hook_cmd 'sql -name fake <<< "apex import -input src/sales"'
expect_out "and the block names the app and the --app"         "for app 'sales'|check-import --app sales" hook_cmd 'sql -name fake <<< "apex import -input src/sales"'
expect "hook multi: the deploy script, demo's dir"             0 hook_cmd 'bash /o/deploy-apex-app.sh src/demo'
expect "hook multi: the deploy script, sales' dir"             2 hook_cmd 'bash /o/deploy-apex-app.sh src/sales'
expect "hook multi: apexctl --app-path, demo's dir"            0 hook_cmd 'node apexctl.mjs runtime roundtrip --app-path src/demo --db-connection-name fake'
expect "hook multi: apexctl --app-path, sales' dir"            2 hook_cmd 'node apexctl.mjs runtime roundtrip --app-path src/sales --db-connection-name fake'
expect "hook multi: an absolute path is traced"                0 hook_cmd "apex import -input $WORK/proj/src/demo"
expect "hook multi: a path with . and .. is traced"            0 hook_cmd 'apex import -input ./src/../src/demo/'
expect "hook multi: one .apx inside an app is that app's"      0 hook_cmd 'apex import -input src/demo/application.apx'
expect "hook multi: a path relative to the session cwd"        0 hook_at "$WORK/proj/src" 'apex import -input demo'
expect "hook multi: -id names another app (both needed)"       2 hook_cmd 'apex import -input src/demo -id 200'
expect "hook multi: -id of the same app"                       0 hook_cmd 'apex import -input src/demo -id 100'
expect "hook multi: the shared parent dir is no app"           2 hook_cmd 'apex import -input src'
expect_out "and the block says why and what to do"             "cannot be traced to one of them: src is not inside any app's source dir" hook_cmd 'apex import -input src'
# inside demo's own dir, so only the rule under test can refuse them
expect_out "hook multi: a .zip cannot be traced"               "a .zip \(src/demo/sales-app.zip\) cannot be traced" hook_cmd 'apex import -input src/demo/sales-app.zip'
expect "hook multi: a bare import (current dir) blocks"        2 hook_cmd 'sql -name fake <<< "apex import"'
# shellcheck disable=SC2016   # the literal $APP_SUBDIR is the point
expect_out "hook multi: a path computed at run time blocks"    'a path is computed at run time' hook_cmd 'apex import -input "src/demo/$APP_SUBDIR"'
expect "hook multi: an app id nobody declared blocks"          2 hook_cmd 'apex import -input src/demo -id 999'
expect "hook multi: a path outside the repo blocks"            2 hook_cmd 'apex import -input /elsewhere/demo'
expect "hook multi: the deploy script piped to a shell blocks" 2 hook_cmd 'cat deploy-apex-app.sh | bash -s src/demo'
expect "hook multi: another command's -i is not the import's"  0 hook_cmd 'grep -i x README.md; apex import -input src/demo'
# Every invocation names its own app: one that does cannot vouch for another.
expect "hook multi: a traced import cannot vouch for an untraced one" 2 hook_cmd 'sql -name fake <<< "apex import -input src/demo" && cd src/sales && sql -name fake <<< "apex import"'
expect "hook multi: ... nor inside one heredoc"                2 hook_cmd $'sql -name fake <<EOF\napex import -input src/demo\ncd src/sales\napex import\nEOF'
expect "hook multi: a SQLcl substitution variable is no app"   2 hook_cmd 'sql -name fake <<< "apex import -input &d"'
expect "hook multi: -applicationid on an import is read too"   2 hook_cmd 'apex import -input src/demo -applicationid 200'
expect "hook multi: reading the deploy script, then running it" 0 hook_cmd 'cat /o/deploy-apex-app.sh && bash /o/deploy-apex-app.sh src/demo'
if [[ -n "$real_python" ]]; then
  expect "hook multi (python): demo's import with demo's check"  0 without_jq hook_cmd 'apex import -input src/demo'
  expect "hook multi (python): sales' import needs sales' check" 2 without_jq hook_cmd 'apex import -input src/sales'
else
  echo "skip hook multi (python) cases: no python3"
fi
# Paths are compared physically: a symlinked cwd (macOS's /var is /private/var).
case "${OSTYPE:-}" in
  msys*|cygwin*) echo "skip the symlinked-cwd case: no symlinks without privileges on Windows" ;;
  *) ln -s "$WORK/proj" "$WORK/projlink"
     expect "hook multi: a symlinked session cwd still traces"   0 hook_at "$WORK/projlink" 'apex import -input src/demo' ;;
esac
"$CHK" check-export --app demo >/dev/null
expect "hook multi: demo's export by id"                       0 hook_cmd 'sql -name fake <<< "apex export -applicationid 100 -dir src"'
expect "hook multi: sales' export by id (short forms)"         2 hook_cmd 'sql -name fake <<< "apex exap -api 200 -dir src"'
expect "hook multi: an export of every app needs every check"  2 hook_cmd 'sql -name fake <<< "apex export-all-applications -woi 1 -dir src"'
"$CHK" check-export --app sales >/dev/null
expect "hook multi: ... and passes once every app is fresh"    0 hook_cmd 'sql -name fake <<< "apex export-all-applications -woi 1 -dir src"'
rm -f "$MK2"/check-ok.*
# shellcheck disable=SC2030,SC2031
multi_no_json() { ( export PATH="$WORK/stub:$PATH"; hook_cmd "$1" ); }
expect "hook multi: without a JSON parser every app is needed" 2 multi_no_json 'apex import -input src/demo'
"$CHK" check-import --app sales >/dev/null
expect "hook multi: ... and allowed when all are fresh"        0 multi_no_json 'apex import -input src/demo'

# apex-sync.json with several apps is validated as a whole — by the check and, through
# the same code, by the hook.
APPS2='"apexlangDir": "src", "sqlclConnection": "fake"'
expect     "multi: an unknown key inside an app -> BLOCKED"    2 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"sqlclConection\": \"x\" } ] }" "$CHK" check-import --app demo
expect_out "and it is named"                                   "apps.0: unknown key 'sqlclConection'" with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"sqlclConection\": \"x\" } ] }" "$CHK" check-import --app demo
expect     "multi: aliases equal but for case -> BLOCKED"      2 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" }, { \"appId\": 200, \"appAlias\": \"DEMO\" } ] }" "$CHK" check-import --app demo
expect     "multi: apps[] plus a top-level appId -> BLOCKED"   2 with_config "{ $APPS2, \"appId\": 100, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" } ] }" "$CHK" check-import --app demo
expect     "multi: the same Builder app twice -> BLOCKED"      2 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" }, { \"appId\": 100, \"appAlias\": \"copy\" } ] }" "$CHK" check-import --app demo
expect     "multi: overlapping source dirs -> BLOCKED"         2 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" }, { \"appId\": 200, \"appAlias\": \"inner\", \"apexlangDir\": \"src/demo\" } ] }" "$CHK" check-import --app demo
expect     "multi: an empty apps[] -> BLOCKED"                 2 with_config "{ $APPS2, \"apps\": [] }" "$CHK" check-import
expect     "multi: uiGate per app and as a default is accepted" 0 with_config "{ $APPS2, \"uiGate\": false, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"uiGate\": true } ] }" "$CHK" apps
expect     "multi: uiGate that is not a boolean -> BLOCKED"    2 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"uiGate\": \"yes\" } ] }" "$CHK" check-import --app demo
expect     "multi: securityGate per app is accepted"          0 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"securityGate\": true } ] }" "$CHK" apps
expect     "multi: securityGate that is not a boolean -> BLOCKED" 2 with_config "{ $APPS2, \"securityGate\": \"on\", \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" } ] }" "$CHK" check-import --app demo
expect     "multi: a top-level uiGate that is not a boolean -> BLOCKED" 2 with_config "{ $APPS2, \"uiGate\": 1, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" } ] }" "$CHK" check-import --app demo
# packageGate (apex-sentinel's Package gate) is read like uiGate and securityGate: a boolean, per app or as the
# top-level default, and a typo blocks instead of passing silently. By jq and, when python3 is there, by python.
expect     "multi: packageGate per app and as a default is accepted" 0 with_config "{ $APPS2, \"packageGate\": false, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"packageGate\": true } ] }" "$CHK" apps
expect     "packageGate on a single-app config is accepted"    0 with_config "{ $APPCFG, \"packageGate\": true }" "$CHK" apps
expect     "multi: packageGate that is not a boolean per app -> BLOCKED (jq)" 2 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"packageGate\": \"yes\" } ] }" "$CHK" check-import --app demo
expect_out "... and it is named, with its type"                "apps.0: packageGate must be true or false \(got a string\)" with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"packageGate\": \"yes\" } ] }" "$CHK" check-import --app demo
expect     "multi: a top-level packageGate default that is not a boolean -> BLOCKED (jq)" 2 with_config "{ $APPS2, \"packageGate\": 1, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" } ] }" "$CHK" check-import --app demo
expect     "packageGate that is not a boolean on a single-app config -> BLOCKED (jq)" 2 with_config "{ $APPCFG, \"packageGate\": \"on\" }" "$CHK" check-import
if [[ -n "$real_python" ]]; then
  expect     "multi: packageGate that is not a boolean per app -> BLOCKED (python)" 2 without_jq with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"packageGate\": \"yes\" } ] }" "$CHK" check-import --app demo
  expect     "multi: a top-level packageGate default that is not a boolean -> BLOCKED (python)" 2 without_jq with_config "{ $APPS2, \"packageGate\": 1, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" } ] }" "$CHK" check-import --app demo
  expect     "packageGate that is not a boolean on a single-app config -> BLOCKED (python)" 2 without_jq with_config "{ $APPCFG, \"packageGate\": \"on\" }" "$CHK" check-import
  expect     "packageGate booleans are accepted (python)"     0 without_jq with_config "{ $APPS2, \"packageGate\": true, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"packageGate\": false } ] }" "$CHK" apps
else
  echo "skip the python packageGate cases: no python3"
fi
expect     "multi: publicPages and lowPrivUser per app are accepted" 0 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"publicPages\": [9999, 1], \"lowPrivUser\": \"QA_LOW\" } ] }" "$CHK" apps
expect     "multi: publicPages with a non-number -> BLOCKED"   2 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"publicPages\": [\"login\"] } ] }" "$CHK" check-import --app demo
expect     "multi: lowPrivUser that is not a string -> BLOCKED" 2 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\", \"lowPrivUser\": 5 } ] }" "$CHK" check-import --app demo
expect     "multi: evidenceDir inside an app's dir -> BLOCKED" 2 with_config "{ $APPS2, \"evidenceDir\": \"src/demo/ev\", \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" } ] }" "$CHK" check-import --app demo
"$CHK" check-import --app demo >/dev/null
expect     "hook multi: a config the check refuses blocks too" 2 with_config "{ $APPS2, \"apps\": [ { \"appId\": 100, \"appAlias\": \"demo\" }, { \"appId\": 200, \"appAlias\": \"Demo\" } ] }" hook_cmd 'apex import -input src/demo'
printf '%s\n' "$SINGLE_CFG" > "$CFG_FILE"

# --- the marker is bound to the LOCAL its check compared (GAP-9). It used to be bound to
# a time only: undo a capture within the TTL and the old PASS still authorized the import.
rm -f "$MK"/check-ok.*
"$CHK" check-import >/dev/null 2>&1 || true
expect_out "gap-9: the marker records the source dir's tree"      '"src":"src/demo","tree":"[0-9a-f]{40}' cat "$MK/check-ok.import"
expect     "gap-9: unchanged LOCAL -> the import runs"            0 hook_in_proj 'apex import -input src/demo'
cp src/demo/p30.apx "$WORK/p30.keep"
echo "-- edited after the check" >> src/demo/p30.apx
expect     "gap-9: LOCAL edited after the PASS -> blocked"        2 hook_in_proj 'apex import -input src/demo'
expect_out "gap-9: and the block says why"                        'changed since its check-import PASS' hook_in_proj 'apex import -input src/demo'
cp "$WORK/p30.keep" src/demo/p30.apx
expect     "gap-9: the edit undone -> the import runs again"      0 hook_in_proj 'apex import -input src/demo'
printf 'page 77 (\n  name: New\n)\n' > src/demo/p77.apx
expect     "gap-9: a new untracked page counts too"               2 hook_in_proj 'apex import -input src/demo'
rm -f src/demo/p77.apx
echo "notes" > NOTES.md
expect     "gap-9: an edit outside the source dir does not count" 0 hook_in_proj 'apex import -input src/demo'
rm -f NOTES.md
"$CHK" check-export >/dev/null 2>&1 || true
expect     "gap-9: export with LOCAL as checked -> runs"          0 hook_in_proj 'sql -name fake <<< \"apex export -applicationid 100 -dir src\"'
printf 'page 78 (\n  name: Unsaved\n)\n' > src/demo/p78.apx
expect     "gap-9: new LOCAL work after the export check -> blocked" 2 hook_in_proj 'sql -name fake <<< \"apex export -applicationid 100 -dir src\"'
rm -f src/demo/p78.apx
now_iso_t=$(date -u +%Y-%m-%dT%H:%M:%SZ)
printf '{"check":"import","at":"%s"}\n' "$now_iso_t" > "$MK/check-ok.import"   # a marker as an earlier version wrote it
expect     "gap-9: a marker with no tree (older version) -> blocked" 2 hook_in_proj 'apex import -input src/demo'
expect     "gap-9: LOCAL edited during the check -> UNKNOWN"      3 env FAKE_LOCAL_EDIT="$WORK/proj/src/demo/p30.apx" "$CHK" check-import
expect     "gap-9: ... and no marker"                             1 test -f "$MK/check-ok.import"
cp "$WORK/p30.keep" src/demo/p30.apx
expect_out "gap-9: the TTL is 5 minutes"                          '"ttlSeconds": 300' cat "$MK/last-check-import.json"

# The tree hash copies the index; the copy keeps the index's mtime, by which git judges an
# entry "racily clean". With a fresh mtime git trusted the stale stat data and hashed the
# OLD content of a file rewritten, same size, in the second the index was written.
RACY="$WORK/racy"; mkdir -p "$RACY/src" && git -C "$RACY" init -q
printf 'AAAA\n' > "$RACY/src/f"; touch_at "$RACY/src/f" 1767225600
git -C "$RACY" add -A && git -C "$RACY" -c user.email=r@example.com -c user.name=r commit -qm racy
printf 'BBBB\n' > "$RACY/src/f"; touch_at "$RACY/src/f" 1767225600; touch_at "$RACY/.git/index" 1767225600
# shellcheck source=skills/apex-sync-guard/scripts/lib/sync-config.sh
racy_tree() { ( . "$SKILL_DIR/scripts/lib/sync-config.sh"; src_tree "$RACY" "$RACY/.git" src; git -C "$RACY" ls-tree "$ST" f | awk '{ print $3 }' ); }
expect     "tree: a racily clean rewrite is hashed as it is now"  0 test "$(racy_tree)" = "$(git -C "$RACY" hash-object src/f)"

# --- linked worktrees (GAP-7). There `.git` is a file, and the guard could not keep any
# state. Now the syncpoint is shared (it goes with the shared ref) and each worktree keeps
# its own markers and results: a check judges ITS LOCAL, so it authorizes only there.
"$CHK" check-import >/dev/null 2>&1 || true
rm -f "$MK"/check-ok.*
git worktree add -q --detach "$WORK/wt" HEAD
WTMK="$WORK/proj/.git/worktrees/wt/apex-sync/demo"
in_wt() { ( cd "$WORK/wt" && "$@" ); }
hook_in_wt() { printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$1" "$WORK/wt" | "$HOOK"; }
expect     "worktree: check-import PASS on the shared syncpoint"  0 in_wt "$CHK" check-import
expect     "worktree: the marker is the worktree's own"           0 test -f "$WTMK/check-ok.import"
expect     "worktree: the main checkout gets none"                1 test -f "$MK/check-ok.import"
expect     "worktree: the syncpoint stays shared (no copy)"       1 test -f "$WTMK/state.json"
expect_out "worktree: the result names the worktree's marker"     '"path": "\.git/worktrees/wt/apex-sync/demo/check-ok\.import"' cat "$WTMK/last-check-import.json"
expect     "worktree: the hook lets the import run there"         0 hook_in_wt 'apex import -input src/demo'
expect     "worktree: but not from the main checkout"             2 hook_in_proj 'apex import -input src/demo'
expect     "worktree: writing its state by hand is refused"       2 hook_in_wt 'echo x | tee .git/worktrees/wt/apex-sync/demo/last.json'
expect     "worktree: status runs"                                0 in_wt "$CHK" status
# GAP-8: a result records the working tree it judged, hashed as `git add -A` would commit it
# through a copy of the index — the same hash framework/lib/result.py computes.
cp .git/index "$WORK/idx" && GIT_INDEX_FILE="$WORK/idx" git add -A && want_tree=$(GIT_INDEX_FILE="$WORK/idx" git write-tree)
"$CHK" check-import >/dev/null 2>&1 || true
expect_out "tree: the sync-result records the working tree"       "\"tree\": \"$want_tree\"" cat "$MK/last-check-import.json"
expect     "tree: hashing it left the real index alone"           0 git diff --cached --quiet
git worktree remove --force "$WORK/wt"

# --- environments per app (R-1): one source, a Builder per environment — how many and
# what they are called is each project's. Each environment has its own syncpoint,
# markers and results; a gate names the one it acts on; the hook reads the environment
# from the saved connection a command names, and never lets an agent into a protected one.
SINGLE_CFG=$(cat "$CFG_FILE")
rm -rf "$WORK/remote/demo" && cp -r src/demo "$WORK/remote/demo" && rm -rf "$WORK/remote/demo/apex-exports"   # every Builder as LOCAL
printf '%s\n' '{ "appId": 100, "appAlias": "demo", "apexlangDir": "src", "ignorePaths": ["apex-exports/"],
  "environments": { "dev": { "sqlclConnection": "fake" }, "qa": { "sqlclConnection": "fake_qa", "runtimeUrl": "https://qa.example/ords/r/ws/demo/" },
                    "prod": { "sqlclConnection": "fake_prod", "protected": true } } }' > "$CFG_FILE"
EK="$WORK/proj/.git/apex-sync"
expect     "env: a gate with no --env -> BLOCKED"                  2 "$CHK" check-import
expect_out "env: and it names the environments"                    'ENV_REQUIRED|declares environments \(dev qa prod\)' "$CHK" check-import
expect     "env: an environment nobody declared -> BLOCKED"        2 "$CHK" check-import --env uat
expect     "env: check-import --env dev -> PASS"                   0 "$CHK" check-import --env dev
expect     "env: its marker is dev's own"                          0 test -f "$EK/demo.dev/check-ok.import"
expect     "env: its syncpoint is dev's own"                       0 git rev-parse -q --verify refs/apex-sync/demo.dev
expect_out "env: the result names the environment"                 '"environment": "dev"' cat "$EK/demo.dev/last-check-import.json"
expect     "env: the hook lets dev's import run"                   0 hook_cmd 'sql -name fake <<< \"apex import -input src/demo\"'
# An app's environments are one app: an import naming it by id was "not declared exactly
# once" (found live, R-8) — the id is the app's in every environment.
expect     "env: and with the app id too"                          0 hook_cmd 'sql -name fake <<< \"apex import -input src/demo -id 100\"'
expect     "env: and with the app id alone"                        0 hook_cmd 'sql -name fake <<< \"apex import -id 100\"'
expect     "env: but not qa's, which nobody checked"               2 hook_cmd 'sql -name fake_qa <<< \"apex import -input src/demo\"'
expect_out "env: an import naming no connection blocks"            'names none of their connections' hook_cmd 'apex import -input src/demo'
expect     "env: a connection of no environment blocks"            2 hook_cmd 'sql -name other <<< \"apex import -input src/demo\"'
expect     "env: check-import --env prod runs (read-only)"         0 "$CHK" check-import --env prod
expect_out "env: a protected environment is never the agent's"     'is protected' hook_cmd 'sql -name fake_prod <<< \"apex import -input src/demo\"'
expect_out "env: apps lists one line per environment"              '^demo\.qa	100	src/demo	fake_qa		https://qa\.example' "$CHK" apps
expect     "env: record-sync --env dev"                            0 "$CHK" record-sync --env dev
expect     "env: environment without its connection -> BLOCKED"    2 with_config '{ "appId": 100, "appAlias": "demo", "apexlangDir": "src", "environments": { "dev": { } } }' "$CHK" apps
expect_out "env: an unknown key inside an environment is named"    "environments.dev: unknown key 'sqlclConection'" with_config '{ "appId": 100, "appAlias": "demo", "apexlangDir": "src", "environments": { "dev": { "sqlclConection": "x" } } }' "$CHK" apps
expect     "env: two environments on one Builder -> BLOCKED"       2 with_config '{ "appId": 100, "appAlias": "demo", "apexlangDir": "src", "environments": { "a": { "sqlclConnection": "x" }, "b": { "sqlclConnection": "x" } } }' "$CHK" apps
expect     "env: environments at the top of apps[] -> BLOCKED"     2 with_config '{ "apexlangDir": "src", "sqlclConnection": "fake", "environments": {}, "apps": [ { "appId": 100, "appAlias": "demo" } ] }' "$CHK" apps
expect     "env: one environment is enough"                        0 with_config '{ "appId": 100, "appAlias": "demo", "apexlangDir": "src", "environments": { "only": { "sqlclConnection": "fake" } } }' "$CHK" apps
expect_out "env: deploy into a protected environment -> BLOCKED"  'ENV_PROTECTED|is protected' "$CHK" deploy --env prod
printf '%s\n' "$SINGLE_CFG" > "$CFG_FILE"
expect     "env: --env on an app without environments -> BLOCKED"  2 "$CHK" check-import --env dev

# --- deploy: check-import, then on its PASS import + record-sync in one SQLcl session
STARTS="$WORK/sql-starts"; IMPLOG="$WORK/import-log"; BUILDER="$WORK/remote"   # = FAKE_REMOTE
deploy_reset() {  # Builder = LOCAL, a fresh syncpoint, no leftovers
  rm -rf "$BUILDER/demo" && mkdir -p "$BUILDER" && cp -r src/demo "$BUILDER/"
  "$CHK" check-import >/dev/null && "$CHK" record-sync >/dev/null
  rm -f "$STARTS" "$IMPLOG"
}
starts() { wc -l < "$STARTS" | tr -d ' '; }
deploy_reset
# shellcheck disable=SC2016   # $0/$1 belong to the inner bash
expect_out "deploy: check-import alone starts SQLcl once"        '^1$' bash -c 'FAKE_SQL_STARTS="$0" "$1" check-import >/dev/null; wc -l < "$0" | tr -d " "' "$STARTS" "$CHK"
rm -f "$STARTS"
# shellcheck disable=SC2016   # $0/$1 belong to the inner bash
expect_out "deploy: record-sync alone starts SQLcl once"         '^1$' bash -c 'FAKE_SQL_STARTS="$0" "$1" record-sync >/dev/null; wc -l < "$0" | tr -d " "' "$STARTS" "$CHK"
deploy_reset
echo "-- deploy change" >> src/demo/application.apx
expect     "deploy: LOCAL changed, Builder untouched -> PASS"    0 env FAKE_SQL_STARTS="$STARTS" FAKE_IMPORT_LOG="$IMPLOG" "$CHK" deploy
expect_out "deploy: the whole cycle starts SQLcl twice"          '^2$' starts
expect_out "deploy: it imported into the configured app"         'apex import -id 100 -input ' cat "$IMPLOG"
expect_out "deploy: the Builder now holds the change"            'deploy change' cat "$BUILDER/demo/application.apx"
expect_out "deploy: the check's own result is a PASS"            '^check-import PASS$' rget "$RES_I" operation status
expect_out "deploy: the syncpoint rests on that fresh check"     '^record-sync PASS SYNCPOINT_RECORDED fresh-check$' rget "$RES_R" operation status reasons.0.code basis
expect_out "deploy: the import is in the record-sync evidence"   'command 0 apex import -id 100 -input src/demo' rget "$RES_R" evidence.0.kind evidence.0.exitCode evidence.0.command
expect     "deploy: and the next check-import PASSes"            0 "$CHK" check-import
deploy_reset
before=$(git rev-parse refs/apex-sync/demo)
echo "-- builder-only edit" >> "$BUILDER/demo/application.apx"
echo "-- local edit" >> src/demo/application.apx
expect     "deploy: Builder diverged -> CONFLICT, exit 1"        1 env FAKE_IMPORT_LOG="$IMPLOG" "$CHK" deploy
expect     "deploy: and nothing was imported"                    1 test -s "$IMPLOG"
expect_out "deploy: nor any syncpoint recorded"                  "^$before$" git rev-parse refs/apex-sync/demo
deploy_reset
before=$(git rev-parse refs/apex-sync/demo)
echo "-- broken edit" >> src/demo/application.apx
expect     "deploy: a failed import -> UNKNOWN, exit 3"           3 env FAKE_IMPORT_FAIL=1 "$CHK" deploy
expect_out "deploy: the result names IMPORT_FAILED"              '^record-sync UNKNOWN IMPORT_FAILED$' rget "$RES_R" operation status reasons.0.code
expect_out "deploy: and the syncpoint did not move"              "^$before$" git rev-parse refs/apex-sync/demo
deploy_reset
echo "-- another edit" >> src/demo/application.apx
expect     "deploy: SQLcl imported into another app -> exit 3"   3 env FAKE_IMPORT_ID=999 "$CHK" deploy
deploy_reset
expect     "deploy: --files is only for deploy"                  2 "$CHK" check-import --files
expect     "deploy: --force is not for deploy"                   2 "$CHK" deploy --force
expect     "hook: the guard's own deploy runs"                   0 hook_cmd "$CHK deploy"
rm -f "$MK/check-ok.import"
expect_out "hook: a bare import still needs a fresh check"       'check-import' hook_cmd 'sql -name fake <<< \"apex import -id 100 -input src/demo\"'
expect     "hook: and blocks it"                                 2 hook_cmd 'sql -name fake <<< \"apex import -id 100 -input src/demo\"'

echo
echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
