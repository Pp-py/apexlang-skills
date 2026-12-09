#!/usr/bin/env python3
"""apexlang-delivery ledger: one row per routed task, read from its verification-manifest.

  ledger.py [--evidence-dir DIR] [--format md|csv]

Columns: tarea · tipo de cambio (the effective route; the declared one in brackets when it was
raised) · controles (each gate and its status; `excluido (<why>)` for one not required) · estado (the
manifest's) · secuencia (the required gates in the order they completed: each gate's latest cited
result, by its context.timestamp, or the file's time for Validation's capture) · en orden (whether
that order is the route's, framework/lib/route.py SEQUENCE — all but Architecture's, whose result
records a decision made before the build and may be written any time after it). A manifest written before routing reads
as `full`. Reads files only: it runs no gate and changes no result. Writes <evidence-dir>/ledger.csv.

Exit: 0 every row PASS and in order · 1 one is not · 2 a manifest is unreadable, or there is none.
"""
import argparse
import csv
import glob
import io
import json
import os
import subprocess
import sys
from datetime import datetime, timezone

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "framework", "lib"))
from route import SEQUENCE  # noqa: E402

COLUMNS = ["tarea", "tipo de cambio", "controles", "estado", "secuencia", "en orden"]


def when(path):
    """The time a cited file speaks for: its context.timestamp, else its modification time; None if unreadable."""
    if not os.path.isfile(path):
        return None
    try:
        with open(path, encoding="utf-8") as fh:
            ts = json.load(fh)["context"]["timestamp"]
        return datetime.fromisoformat(ts.replace("Z", "+00:00"))
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return datetime.fromtimestamp(os.path.getmtime(path), timezone.utc)


def repo_of(evidence_dir):
    """The repo the evidence dir belongs to: cited paths are relative to its root."""
    p = subprocess.run(["git", "-C", evidence_dir, "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    return p.stdout.strip() if p.returncode == 0 and p.stdout.strip() else os.path.dirname(os.path.abspath(evidence_dir))


def row(task, m, root):
    route = m.get("route") or {}
    effective = route.get("effective") or "full"
    declared = route.get("declared")
    kind = effective + (f" (declarado {declared})" if declared and declared != effective else "")
    controls, done = [], []
    for g in m.get("gates", []):
        if not g.get("required"):
            controls.append(f"{g['gate']} excluido ({g.get('excludedBy') or 'no requerido'})")
            continue
        controls.append(f"{g['gate']} {g['status']}")
        times = [t for t in (when(os.path.join(root, c["path"])) for c in g.get("results", []) + g.get("evidence", []) if c.get("path")) if t]
        if times:
            done.append((max(times), g["gate"]))
    order = [gate for _, gate in sorted(done)]
    steps = SEQUENCE[effective]
    # Architecture's result records a decision made before the build and is written any time after it:
    # it is shown in the sequence, not held to its place.
    held = [x for x in order if x != "architecture"]
    in_order = held == sorted(held, key=lambda x: steps.index(x) if x in steps else len(steps))
    verdict = "sin datos" if not order else "sí" if in_order else "no"     # nothing read is never "in order"
    return [task, kind, "; ".join(controls), m.get("status", "UNKNOWN"), " → ".join(order), verdict]


def main(argv):
    ap = argparse.ArgumentParser(description="one row per routed task: type, controls, status, sequence")
    ap.add_argument("--evidence-dir", default=".apex-evidence")
    ap.add_argument("--format", choices=("md", "csv"), default="md")
    a = ap.parse_args(argv)
    paths = sorted(glob.glob(os.path.join(a.evidence_dir, "*", "manifest.json")))
    if not paths:
        print(f"ledger: no manifest under {a.evidence_dir.replace(os.sep, '/')}", file=sys.stderr)
        return 2
    rows, root = [], repo_of(a.evidence_dir)
    for p in paths:
        try:
            with open(p, encoding="utf-8") as fh:
                m = json.load(fh)
        except (OSError, ValueError):
            print(f"ledger: {p.replace(os.sep, '/')} is not a readable manifest", file=sys.stderr)
            return 2
        rows.append(row(os.path.basename(os.path.dirname(p)), m, root))
    buf = io.StringIO()
    csv.writer(buf, lineterminator="\n").writerows([COLUMNS] + rows)
    with open(os.path.join(a.evidence_dir, "ledger.csv"), "w", encoding="utf-8", newline="") as fh:
        fh.write(buf.getvalue())
    if a.format == "csv":
        sys.stdout.write(buf.getvalue())
    else:
        print("| " + " | ".join(COLUMNS) + " |")
        print("|" + "---|" * len(COLUMNS))
        for r in rows:
            print("| " + " | ".join(c.replace("|", "\\|") for c in r) + " |")
    return 0 if all(r[3] == "PASS" and r[5] == "sí" for r in rows) else 1


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except (AttributeError, ValueError):
            pass
    sys.exit(main(sys.argv[1:]))
