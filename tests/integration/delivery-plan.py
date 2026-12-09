"""Exercise --plan and the real manifest in a disposable app repo."""
import hashlib
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "skills/apexlang-delivery/scripts/delivery.py"
PAGE = Path("src/hr/pages/p00021.apx")

with tempfile.TemporaryDirectory() as directory:
    repo = Path(directory)

    def run(*args, check=True):
        return subprocess.run(args, cwd=repo, capture_output=True, text=True, check=check)

    run("git", "init", "-q")
    (repo / "apex-sync.json").write_text(json.dumps(dict(appAlias="hr", apexlangDir="src", packageGate=True)))
    (repo / ".gitignore").write_text(".apex-evidence/\n")
    run("git", "add", ".")
    run("git", "-c", "user.name=test", "-c", "user.email=test@example.org", "commit", "-qm", "baseline")
    page = repo / PAGE
    page.parent.mkdir(parents=True)
    page.write_bytes((ROOT / "tests/integration/fixtures/arch-scan/pass/native-crud.apx").read_bytes())
    args = (sys.executable, str(SCRIPT), "--task", "T-42", "--base", "HEAD")
    objects = repo / ".git/objects"
    before = set(objects.rglob("*"))
    plan = json.loads(run(*args, "--plan").stdout)
    assert set(objects.rglob("*")) == before
    assert plan["nextCommand"][-1] == PAGE.as_posix()
    assert plan["changedFiles"] == [PAGE.as_posix()] and plan["nextGate"] == "architecture"
    assert plan["route"]["effective"] == "full" and "a new app" in plan["route"]["reasons"][0], plan["route"]   # no application.apx in the base
    assert not (repo / ".apex-evidence").exists()
    task = repo / ".apex-evidence/T-42"
    task.mkdir(parents=True)
    for native in [True, False]:
        if not native:
            page.write_text(page.read_text().replace("formAutoRowProcessing", "invokeApi"))
        run("git", "add", str(PAGE))
        tree = run("git", "write-tree").stdout.strip()
        architecture = json.loads((ROOT / "tests/contract/fixtures/architecture-result/pass.json").read_text())
        architecture["context"]["repo"]["tree"] = tree
        architecture["decisions"] = [dict(subject="edit type", type="operation", branch="B4", layer="native-crud",
            evidence=[dict(kind="file", path=PAGE.as_posix(), sha256=hashlib.sha256(page.read_bytes()).hexdigest())])]
        (task / "architecture.json").write_text(json.dumps(architecture))
        for extra in [("--plan",), ()]:
            result = run(*args, *extra, check=False)
            assert result.returncode == (0 if extra else 4), result.stderr
            package = next(g for g in json.loads(result.stdout)["gates"] if g["gate"] == "package")
            assert package["required"] == (not native), package

    # Notes written after the gates: a Markdown-only change leaves the results fresh, in the
    # preview too (its tree lives in a scratch object store, never in the repo's).
    (repo / "NOTAS.md").write_text("# notas\n")
    for extra in [("--plan",), ()]:
        before = set(objects.rglob("*"))
        result = run(*args, *extra, check=False)
        arch = next(g for g in json.loads(result.stdout)["gates"] if g["gate"] == "architecture")
        assert arch["status"] == "PASS", (arch, result.stderr)   # NOT_RUN (stale) without the rule
        assert extra or "only Markdown changed since" in result.stderr, result.stderr
        if extra:
            assert set(objects.rglob("*")) == before
    (repo / "NOTAS.md").unlink()

    blocked_args = (*args, "--exit", "package:2")
    preview = json.loads(run(*blocked_args, "--plan").stdout)
    assert any(b["gate"] == "package" for b in preview["deliveryBlockers"])
    assert preview["parallelLocalWork"]
    manifest = json.loads(run(*blocked_args, check=False).stdout)
    pkg = next(g for g in manifest["gates"] if g["gate"] == "package")
    assert pkg["required"] and pkg["status"] == "BLOCKED"

    # A missing Builder config must leave independent diagnostics usable.
    (repo / "apex-sync.json").unlink()
    for target in [(), ("--app", "hr")]:
        plan = json.loads(run(*args, "--plan", *target).stdout)
        assert plan["deliveryBlockers"] and len(plan["parallelLocalWork"]) == 4
        for action in plan["parallelLocalWork"]:
            local = run(*action["command"], check=False)
            assert local.returncode in (0, 1), (action["command"][1:], local.returncode, local.stdout[-600:], local.stderr[-300:])
            status = json.loads(local.stdout)["status"]
            assert status in ("PASS", "FAIL"), (action["command"][1:3], status, local.stdout[-600:], local.stderr[-300:])
print("Verified routing with and without Builder configuration")
