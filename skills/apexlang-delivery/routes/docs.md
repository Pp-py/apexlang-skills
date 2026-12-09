# Route `docs` — notes and documentation

**When:** only Markdown files changed (task notes, a README). Nothing is deployed or rendered: no import, no
browser. Notes may be written at any point of another route too — they never make its results stale.

Sequence: security → delivery

1. **security** — `secrets-scan.py --app X --task <id>`, when the app sets `securityGate`: notes can leak a secret.
2. **delivery** — `delivery.py --task <id> --base <rev> --route docs`. With no gate opted in it reads `NOT_RUN`:
   nothing needed verifying, and nothing was.

**Does not establish:** that the notes are right.
