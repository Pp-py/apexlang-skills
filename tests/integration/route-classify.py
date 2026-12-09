"""The change-type classifier (framework/lib/route.py) on real git diffs: each case commits a
small app, changes it, and checks the route `classify` gives and that every reason names a file."""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "framework/lib"))

APP = """app 100 (
    name: HR
)
"""
PAGE = """page 21 (
    name: Gasto
    security {
        authorizationScheme: @usuario
    }
    region gasto (
        name: Gasto
        type: form
    )
    pageItem P21_MONTO (
        type: numberField
        label {
            label: Monto
        }
    )
    button borrar (
        name: Borrar
        comments {
            comments: action-authz review: any user may delete
        }
    )
    process save (
        name: Save
        type: formAutoRowProcessing
        comments {
            comments: native-crud: one table
        }
    )
)
"""
REPORT = """page 10 (
    name: Tipos
    region tipos (
        name: Tipos
        type: classicReport
        column CODIGO (
            type: plainText
            security {
                escapeSpecialCharacters: true
            }
        )
    )
)
"""
AUTHZ = """authorization usuario (
    name: Usuario
    type: plSqlFunctionBody
)
"""
BASE = {"apex-sync.json": '{"appAlias": "hr", "apexlangDir": "src"}\n',
        "src/hr/application.apx": APP,
        "src/hr/pages/p00021.apx": PAGE,
        "src/hr/pages/p00010.apx": REPORT,
        "src/hr/shared-components/authorizations.apx": AUTHZ,
        "README.md": "# app\n"}
P21, P10 = "src/hr/pages/p00021.apx", "src/hr/pages/p00010.apx"


def edit(path, old, new):
    def apply(repo):
        f = repo / path
        text = f.read_text()
        assert old in text, (path, old)
        f.write_text(text.replace(old, new, 1))
    return apply


def write(path, text):
    def apply(repo):
        (repo / path).parent.mkdir(parents=True, exist_ok=True)
        (repo / path).write_text(text)
    return apply


def git(repo, *args):
    return subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True, check=True).stdout


def move(src, dst):
    return lambda repo: git(repo, "mv", src, dst)


def remove(path):
    return lambda repo: os.remove(repo / path)


CASES = [
    ("docs_only", [write("NOTAS.md", "# notas\n"), write("docs/x.MD", "x\n")], "docs"),
    ("label_change", [edit(P21, "label: Monto", "label: Importe")], "ui"),
    ("label_plus_notes", [edit(P21, "label: Monto", "label: Importe"), write("NOTAS.md", "# n\n")], "ui"),
    ("format_mask", [edit(P21, "        type: numberField\n", "        type: numberField\n        formatMask: 999G999\n")], "rule"),
    ("new_validation", [edit(P21, "    process save (", "    validation monto (\n        name: Monto\n        type: itemNotNull\n    )\n    process save (")], "rule"),
    ("native_crud_comment", [edit(P21, "comments: native-crud: one table", "comments: native-crud: one table, reviewed again")], "rule"),
    ("action_authz_mark", [edit(P21, "comments: native-crud: one table", "comments: action-authz review: no roles in the requirement")], "access"),
    ("escape_off", [edit(P10, "escapeSpecialCharacters: true", "escapeSpecialCharacters: false")], "access"),
    ("authz_scheme", [edit("src/hr/shared-components/authorizations.apx", "plSqlFunctionBody", "exists")], "access"),
    ("renamed_page", [move(P21, "src/hr/pages/p00022.apx")], "rule"),
    ("deleted_page", [remove(P10)], "rule"),
    ("package_sql", [write("db/x.pkb", "create or replace package body x is end;\n")], "rule"),
    ("sync_config", [write("apex-sync.json", '{"appAlias": "hr", "apexlangDir": "src", "uiGate": true}\n')], "full"),
    ("unparseable", [edit(P21, "    region gasto (", "    region gasto ((( broken")], "full"),
]


def changed(repo):
    names = git(repo, "diff", "--no-renames", "--name-only", "HEAD", "--").split("\n")
    names += git(repo, "ls-files", "--others", "--exclude-standard").split("\n")
    return sorted({n for n in names if n})


def make(directory, files, commit=True):
    repo = Path(directory)
    git(repo, "init", "-q")
    for path, text in files.items():
        write(path, text)(repo)
    if commit:
        git(repo, "add", "-A")
        git(repo, "-c", "user.name=t", "-c", "user.email=t@example.org", "commit", "-qm", "base")
    return repo


def main():
    from route import TYPES, classify
    assert TYPES == ("docs", "ui", "rule", "access", "full")
    failed = 0
    runs = [(name, steps, want, True) for name, steps, want in CASES]
    runs.append(("new_app", [], "full", False))           # nothing committed: the whole app is new
    for name, steps, want, commit in runs:
        with tempfile.TemporaryDirectory() as d:
            repo = make(d, BASE, commit)
            if commit:
                for step in steps:
                    step(repo)
                base = "HEAD"
            else:
                git(repo, "-c", "user.name=t", "-c", "user.email=t@example.org", "commit", "-q", "--allow-empty", "-m", "empty")
                base = "HEAD"
            got, reasons = classify(base, changed(repo), "src", "hr", str(repo))   # cwd is not the repo
            files = changed(repo)
            named = all(any(f in r for f in files) for r in reasons) and bool(reasons)
            if got == want and named:
                print(f"ok   {name}: {got}")
            else:
                failed += 1
                print(f"FAIL {name}: got {got}, expected {want}; reasons {reasons}")
    print(f"route: {len(runs) - failed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
