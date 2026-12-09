# Route `access` — who may see or do what

**When:** the diff touches an authorization scheme, authentication, escaping, item or page protection, session
state, or an `action-authz review:` mark. Every gate runs, as in [full](full.md); what this route adds is where to look.

Sequence: architecture → validation → package → sync → import → record-sync → runtime → security → ui → delivery

1. **architecture**, **validation**, **package**, **sync**, **import**, **record-sync** — as in [full](full.md).
2. **runtime** — walk the changed journey as the test user, and once more as a user the change should refuse,
   when the app has one.
3. **security** — all four scopes; `sec-probe.py` is the step this route exists for: role refusal, URL tampering
   and XSS on the pages the change touched. A role the requirement does not define is the user's call: ask, never invent one.
4. **ui** — the pages the change touched, `--page` for each.
5. **delivery** — `delivery.py --task <id> --base <rev> --route access`.

**Does not establish:** that the roles themselves are the right ones — that is the requirement's owner's decision.
