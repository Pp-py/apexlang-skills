---
name: apex-style
description: Keep an APEX app's presentation consistent through a short per-app style guide for agents. Use when starting an app, installing on an existing app, before building or changing a page (dispatch the guide's lines), and after building it (evaluate and fix). Oracle's patterns are the default; the guide records only what the app decides.
---

# apex-style

## Contract

- **Does:** keeps one short guide per app with its presentation choices, hands the relevant lines to the build, and checks the built page against them.
- **Use when:** an app starts, the skill is installed on an existing app, or a page is about to be built or changed, and again once it is built.
- **Decides:** nothing alone. The user approves every line of the guide and every wireframe.
- **Output:** the guide `apex-style/<alias>.md`, its wireframes, and `style-scan.py` JSON on stdout.
- **Evidence:** none for a gate. Deviations and guide proposals go in the task's report and notes.
- **Gate:** none. It never blocks a delivery; `apex-ux` stays the UI gate.

## The guide

`apex-style/<alias>.md` in the app's repo, versioned with it, from [`template.md`](template.md). Oracle's patterns (Universal Theme, Oracle's skills, `apex-ux`'s criteria) apply to everything the guide does not state: the guide is the **delta**, never a copy of Oracle. About 60 lines at most, wireframes excluded; past that, propose what to merge or retire.

Fixed sections, in order: Global, Reportes, Formularios, Diálogos, Gráficos, Calendario, Validaciones. One rule per line, in plain words. A rule `style-scan.py` can read carries its key:

| Key | A unit | Holds when |
|---|---|---|
| `report.altRows` | a classic report region | its template options include `t-Report--altRowsDefault` |
| `button.create.slot=<slot>` | a "new record" button that redirects | `layout.slot` is `<slot>` |
| `nav.breadcrumb` | a page other than home, login, modal or drawer | it has a breadcrumb region |
| `msg.success.custom` | a `formAutoRowProcessing` / `invokeApi` process, login page aside | it has its own success message |
| `app.language=<code>` | the application | `primaryLanguage` is `<code>` |
| `chart.valueLabels` | a chart series | `label.show: true` |

Written `- Filas intercaladas en reportes [chk: report.altRows]`. A rule without `[chk:]` is judged by reading the page. Wireframes live in `apex-style/<alias>/wireframes/p<NNN>-<name>.md`: an ASCII sketch plus its regions, items and buttons with their Universal Theme names and slots.

## Start a guide

- **New app:** copy the template. For each new page, take the user's sketch or screenshot and transcribe it to a wireframe, or propose one from the request and Oracle's patterns. The user approves the wireframe before the page is built.
- **Existing app:** run `python3 scripts/style-scan.py propose <apexlangDir>`. Show the user each key as "N of M", with its `suggest`; every `decide: true` is the user's pick. A suggested `no` means the app does not do it: ask whether it
  should, and write the line only on a yes. Write only the lines the user approves.

## Dispatch

Before building or changing a page, read the guide's header and Global section, the sections for the page types the change touches, and the page's wireframe when the page is new. Pass those lines to the build as requirements, beside Oracle's skills. No guide yet: offer to start one, then build with Oracle's defaults.

## Evaluate and fix

After the build, before validating or importing:

1. Run `python3 scripts/style-scan.py check --guide apex-style/<alias>.md <changed .apx files>`. Exit 0 means it read everything, deviations or not; exit 2 is a missing guide or input; exit 3 names a file it could not parse.
2. Read the changed pages against the dispatched lines without `[chk:]`, and a new page against its wireframe.
3. Fix every **evident** deviation in one round: any `[chk:]` deviation, and any page that contradicts a dispatched line word for word.
4. Run `check` once more. Report what still deviates, every pronounced departure from a wireframe, and each `unknownKeys` or `badLines` entry, in the task's report and notes.

Any style a page needed that the guide does not hold goes to the user as a proposal: the line, its section and why. It enters the guide only with the user's OK.

## Boundaries

| Owner | What |
|---|---|
| Oracle's skills | grammar, generation and building the page |
| `apex-ux` | accessibility and usability criteria; its `FAIL` criteria outrank any guide line — report the conflict |
| `apexlang-delivery` | calls Dispatch before the build and Evaluate and fix after it, on the `ui`, `rule` and `full` routes |
| **`apex-style`** | the app's guide, its wireframes, and the deviations from them |

## Red flags — stop

- A line written into the guide that the user has not approved.
- A second fix round.
- A guide line used to set aside an `apex-ux` FAIL criterion or Oracle's grammar.
- A guide past ~60 lines, or one that restates Oracle's defaults.
