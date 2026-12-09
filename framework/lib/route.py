"""The change type of a task, read from its diff: which gates it needs.

Types, least to most demanding: docs < ui < rule < access < full. A task's type is the most
demanding of its files'. Strict on doubt: anything not understood is `full`.

  docs    only Markdown changed
  ui      presentation only, by an allow-list of properties (UI_KEY): labels, names, titles,
          appearance, layout, help, headings, cursor focus
  rule    everything else an .apx change does: processes, validations, buttons' behavior,
          parameters, LOVs, item types, aliases, code, conditions, format masks; packages, supporting
          objects; a page added, removed or renamed
  access  who may see or do what: authorization, authentication, escaping, HTML output, protection,
          session state
  full    a new app, apex-sync.json, no change at all against the base, an .apx that does not parse
          or is not UTF-8, any other kind of file
"""
import os
import re
import subprocess

from apx import ParseError, parse, walk

TYPES = ("docs", "ui", "rule", "access", "full")
# The steps each route runs, in order (apexlang-delivery's routes/<type>.md lists the same).
_DEPLOY = ("validation", "sync", "import", "record-sync", "runtime")
SEQUENCE = {
    "docs": ("security", "delivery"),
    "ui": _DEPLOY + ("security", "ui", "delivery"),
    "rule": ("architecture",) + _DEPLOY[:1] + ("package",) + _DEPLOY[1:] + ("security", "ui", "delivery"),
}
SEQUENCE["access"] = SEQUENCE["full"] = SEQUENCE["rule"]
ACCESS_KINDS = {"authorization", "authentication"}
ACCESS_KEY = re.compile(r"(?i)authoriz|authenticat|protection|escape|sessionState|securit|session|html|login")
# The only properties a `ui` change may touch: presentation. Any other changed property is `rule`
# (strict on doubt: a property this list does not know is not presentation until it is added here).
UI_KEY = re.compile(r"^(name|title|label(\..+)?|appearance\.(?!formatMask$).+|layout\..+|help\..+|"
                    r"componentAppearance\..+|heading\..+|navigation\.cursorFocus)$")
CODE = (".sql", ".pks", ".pkb", ".pls")


def most(*types):
    return max(types, key=TYPES.index) if types else "docs"


def _git_show(base, path, root="."):
    """The file at `base`, or None when it is not there. Raises UnicodeDecodeError, as the new side does."""
    p = subprocess.run(["git", "-C", root, "show", f"{base}:{path}"], capture_output=True)
    return p.stdout.decode("utf-8") if p.returncode == 0 else None


def _index(text):
    """{(kind, name) path: (props, own text)} of one file; own text is the component's lines
    without its children's, so a change inside a code fence (which the parser skips) still shows."""
    lines = text.splitlines()
    root = parse(lines)
    out = {}

    def key(c):
        k = []
        while c is not None and c.kind != "file":
            k.append((c.kind, c.name))
            c = c.parent
        return tuple(reversed(k))

    for c in walk(root):
        k = key(c)
        n = 1
        while k in out:      # unnamed siblings (`branch (`, `componentSetting (`): told apart by position
            n += 1
            k = key(c)[:-1] + ((c.kind, f"{c.name}#{n}"),)
        inner = set()
        for ch in c.children:
            inner.update(range(ch.line, ch.end + 1))
        own = "\n".join(lines[i - 1] for i in range(c.line, c.end + 1) if i not in inner)
        out[k] = ({p: v for p, (v, _) in c.props.items()}, own)
    return out


def component_changes(old_text, new_text):
    """[(kind, name, {changed prop keys}, {its props old and new})]; "*" for a component added or
    removed, "<text>" for a change the props do not show (code in a fence). Raises ParseError."""
    old = _index(old_text) if old_text is not None else {}
    new = _index(new_text) if new_text is not None else {}
    out = []
    for k in sorted(set(old) | set(new)):
        kind, name = k[-1]
        both = {**old.get(k, ({}, ""))[0], **{f"new:{x}": v for x, v in new.get(k, ({}, ""))[0].items()}}
        if k not in old or k not in new:
            out.append((kind, name, {"*"}, both))
            continue
        (po, to), (pn, tn) = old[k], new[k]
        keys = {x for x in set(po) | set(pn) if po.get(x) != pn.get(x)}
        if not keys and to != tn:
            keys = {"<text>"}
        if keys:
            out.append((kind, name, keys, both))
    return out


def _apx_type(path, old, new):
    """(type, reason) of one .apx file."""
    if old is None or new is None:
        return "rule", f"{path}: page or component file {'added' if old is None else 'removed'} → rule"
    try:
        changes = component_changes(old, new)
    except ParseError as e:
        return "full", f"{path}: does not parse ({e}) → full"
    found = []
    for kind, name, keys, values in changes:
        comments = [k for k in keys if k.startswith("comments.")]
        # a review mark on this component, before or after: action-authz is Security's, native-crud Architecture's
        authz = any("action-authz" in str(values.get(p, "")) for k in comments for p in (k, f"new:{k}"))
        if kind in ACCESS_KINDS or any(ACCESS_KEY.search(k) for k in keys) or authz:
            t = "access"
        elif all(UI_KEY.match(k) for k in keys):
            t = "ui"
        else:
            t = "rule"
        found.append((t, f"{path}: {kind} {name} {', '.join(sorted(keys))} → {t}"))
    if not found:
        return "rule", f"{path}: changed, but no component differs (whitespace or // lines) → rule"
    worst = most(*(t for t, _ in found))
    return worst, next(r for t, r in found if t == worst)


def classify(base, changes, src_dir, alias, root="."):
    """(type, reasons) of the task's changed files (repo-relative) against `base`, in the repo at
    `root`. No change at all is full: the base is not the commit before the task."""
    app = os.path.normpath(os.path.join(src_dir, alias)).replace(os.sep, "/") + "/"
    results = []
    try:
        new_app = _git_show(base, f"{app}application.apx", root) is None
    except UnicodeDecodeError:
        new_app = False                  # it exists; its own diff says the rest
    if new_app and any(c.startswith(app) for c in changes):
        results.append(("full", f"{app}application.apx: not in {base} — a new app → full"))
    for path in changes:
        low = path.lower()
        full = os.path.join(root, path)
        exists = os.path.isfile(full)
        if low.endswith(".md"):
            results.append(("docs", f"{path}: Markdown → docs"))
        elif os.path.basename(path) == "apex-sync.json":
            results.append(("full", f"{path}: gate configuration → full"))
        elif low.endswith(CODE) or "/supporting-objects/" in f"/{path}":
            results.append(("rule", f"{path}: database code or supporting objects → rule"))
        elif low.endswith(".apx"):
            try:
                old = _git_show(base, path, root)
                new = open(full, encoding="utf-8").read() if exists else None
            except UnicodeDecodeError:
                results.append(("full", f"{path}: not UTF-8 → full"))
                continue
            results.append(_apx_type(path, old, new))
        else:
            results.append(("full", f"{path}: a file the route does not know → full"))
    if not results:
        return "full", [f"no file changed against {base}: --base must be the commit before the task → full"]
    worst = most(*(t for t, _ in results))
    return worst, [r for t, r in results if t == worst] + [r for t, r in results if t != worst]
