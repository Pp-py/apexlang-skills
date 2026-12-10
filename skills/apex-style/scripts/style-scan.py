#!/usr/bin/env python3
"""style-scan — the presentation patterns of an APEXlang app, for apex-style's guide.

Usage: python3 style-scan.py propose <file-or-dir>...
       python3 style-scan.py check --guide <guide.md> <file-or-dir>...
       (directories are searched for *.apx)

propose  counts, per key, the units the app has and the value each one holds, and suggests the
         value when there is only one; two or more values are for the user to decide.
check    lists, for each `[chk: <key>]` / `[chk: <key>=<value>]` line of the guide, the units
         that deviate, as path:line. It informs and never blocks.

Keys (SKILL.md §The guide):
  report.altRows           classic report regions with t-Report--altRowsDefault
  button.create.slot=<s>   slot of the "new record" buttons that redirect
  nav.breadcrumb           pages (not home, login, modal or drawer) with a breadcrumb region
  msg.success.custom       form/API processes (not on the login page) with their own success message
  app.language=<code>      the application's primaryLanguage
  chart.valueLabels        chart series that show their value labels

Output: JSON on stdout; no result file, no gate.
Exit:   0 read everything (deviations or not) · 2 BLOCKED (no input, missing path, missing guide)
        · 3 an .apx the parser could not follow (named in `unparsed`; no verdict on it).
"""
import argparse
import json
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "framework", "lib"))
from apx import ParseError, collect, parse, prop, walk  # noqa: E402

BOOLEAN = ["report.altRows", "nav.breadcrumb", "msg.success.custom", "chart.valueLabels"]
VALUED = ["button.create.slot", "app.language"]
KEYS = ["report.altRows", "button.create.slot", "nav.breadcrumb", "msg.success.custom",
        "app.language", "chart.valueLabels"]
CREATE = re.compile(r"(?i)\b(nuevo|nueva|new|create|crear|agregar|add)\b")
DML_PROCESS = {"formAutoRowProcessing", "invokeApi"}
RE_CHK = re.compile(r"\[chk:\s*([\w.]+)(?:=([^\]\s]+))?\s*\]")


def shown(path):
    """A path as the output shows it: relative to the current directory when it can be, always with /."""
    try:
        path = os.path.relpath(path)
    except ValueError:          # Windows: another drive
        path = os.path.abspath(path)
    return path.replace(os.sep, "/")


def is_login(page):
    return page.name == "9999" or prop(page, "alias")[0].upper() == "LOGIN" \
        or "login" in prop(page, "appearance.pageTemplate")[0].lower()


def is_modal(page):
    mode = prop(page, "appearance.pageMode")[0].lower()
    return "modal" in mode or "drawer" in mode


def measure(files):
    """{key: {"units": n, "values": {value: ["path:line", ...]}}} and the files that did not parse."""
    found = {k: {} for k in KEYS}
    trees, unparsed, home = [], [], None
    for f in files:
        try:
            with open(f, encoding="utf-8") as fh:
                root = parse(fh.read().split("\n"))
        except (ParseError, UnicodeDecodeError) as e:
            unparsed.append({"file": shown(f), "reason": str(e)})
            continue
        trees.append((shown(f), root))
        for c in root.children:
            if c.kind == "app":
                home = home or prop(c, "navigation.homeUrl.page")[0]
                lang = prop(c, "globalization.primaryLanguage")
                if lang[0]:
                    add(found, "app.language", lang[0], shown(f), lang[1])
    home = home or "1"

    for path, root in trees:
        for page in (c for c in root.children if c.kind == "page"):
            login = is_login(page)
            comps = list(walk(page))
            if page.name not in (home, "0") and not login and not is_modal(page):
                crumb = any(c.kind == "region" and prop(c, "type")[0] == "breadcrumb" for c in comps)
                add(found, "nav.breadcrumb", "yes" if crumb else "no", path, page.line)
            for c in comps:
                ctype = prop(c, "type")[0]
                if c.kind == "region" and ctype == "classicReport":
                    alt = "t-Report--altRowsDefault" in prop(c, "componentAppearance.templateOptions")[0]
                    add(found, "report.altRows", "yes" if alt else "no", path, c.line)
                elif c.kind == "region" and ctype == "chart":
                    for s in (x for x in walk(c) if x.kind == "series"):
                        show = prop(s, "label.show")[0].lower() == "true"
                        add(found, "chart.valueLabels", "yes" if show else "no", path, s.line)
                elif c.kind == "button" and "redirect" in prop(c, "behavior.action")[0].lower() \
                        and any(CREATE.search(w) for w in (c.name, prop(c, "buttonName")[0], prop(c, "label")[0]) if w):
                    add(found, "button.create.slot", prop(c, "layout.slot")[0] or "(none)", path, c.line)
                elif c.kind == "process" and ctype in DML_PROCESS and not login:
                    own = bool(prop(c, "successMessage.successMessage")[0])
                    add(found, "msg.success.custom", "yes" if own else "no", path, c.line)
    return {k: {"units": sum(len(v) for v in found[k].values()), "values": found[k]} for k in KEYS}, unparsed


def add(found, key, value, path, line):
    found[key].setdefault(value, []).append(f"{path}:{line}")


def propose(files):
    m, unparsed = measure(files)
    proposals = []
    for k in KEYS:
        values = {v: len(locs) for v, locs in m[k]["values"].items()}
        decide = len(values) > 1
        suggest = next(iter(values)) if len(values) == 1 else None
        proposals.append({"key": k, "units": m[k]["units"], "values": values, "suggest": suggest, "decide": decide})
    return {"mode": "propose", "files": len(files), "unparsed": unparsed, "proposals": proposals}, unparsed


def read_guide(path):
    """The guide's [chk:] marks: (checks [(key, value|None, line)], bad lines, unknown [(key, line)])."""
    checks, bad, unknown = [], [], []
    with open(path, encoding="utf-8") as fh:
        for no, line in enumerate(fh, 1):
            for m in RE_CHK.finditer(line):
                key, value = m.group(1), m.group(2)
                if key not in KEYS:
                    unknown.append((key, no))
                elif (key in VALUED) != (value is not None):
                    bad.append(no)
                else:
                    checks.append((key, value, no))
    return checks, bad, unknown


def check(guide, files):
    checks, bad, unknown = read_guide(guide)
    m, unparsed = measure(files)
    rows, total = [], 0
    for key, value, _ in checks:
        expected = value if value is not None else "yes"
        devs = [loc for v, locs in m[key]["values"].items() if v != expected for loc in locs]
        total += len(devs)
        rows.append({"key": key, "expected": expected, "units": m[key]["units"], "deviations": devs})
    out = {"mode": "check", "guide": shown(guide), "unparsed": unparsed,
           "unknownKeys": [{"key": k, "line": n} for k, n in unknown], "badLines": bad,
           "checks": rows, "deviations": total}
    return out, unparsed


def main():
    ap = argparse.ArgumentParser(description="apex-style: an app's presentation patterns")
    ap.add_argument("mode", choices=("propose", "check"))
    ap.add_argument("--guide")
    ap.add_argument("paths", nargs="*")
    a = ap.parse_intermixed_args()
    if not a.paths:
        print("style-scan: BLOCKED — nothing to scan", file=sys.stderr)
        return 2
    try:
        files = collect(a.paths)
    except FileNotFoundError as e:
        print(f"style-scan: BLOCKED — no such file or directory: {e}", file=sys.stderr)
        return 2
    if not files:
        print("style-scan: BLOCKED — no .apx file", file=sys.stderr)
        return 2
    if a.mode == "check":
        if not a.guide or not os.path.isfile(a.guide):
            print(f"style-scan: BLOCKED — no guide: {a.guide or '(--guide missing)'}", file=sys.stderr)
            return 2
        out, unparsed = check(a.guide, files)
    else:
        out, unparsed = propose(files)
    print(json.dumps(out, ensure_ascii=False, indent=2))
    return 3 if unparsed else 0


if __name__ == "__main__":
    sys.exit(main())
