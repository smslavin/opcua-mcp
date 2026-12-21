# Review instructions

Use for every change before merge (`/code-review`, or any review pass). Tag each
finding with its pass.

## Passes

- **Bugs**: logic errors, broken edge cases, and the paths where this repo's bugs
  can land: the shared connection and its reconnect after a drop, the walk bounds
  and timeouts (a limit hit without saying so, a tool outliving the aggregator's
  60 s), value and type conversion to JSON, namespace auto-detection, and the
  simulator's fault ticks.
- **Read-only and the network**:
  - Is every MCP tool still read-only and annotated `readOnlyHint=True`? Could a
    tool write a node, connect elsewhere or disconnect the shared connection?
  - Does the fault API still refuse browser requests (`Origin`) and foreign `Host`
    headers, with no CORS headers?
  - Does a wildcard bind still fail, and does the installer still refuse a
    non-loopback bind without the firewall checks and `-SiteAddress` rules?
- **Client contract**: do tool names, arguments and result shapes (one node shape,
  with output schemas), the fault API and the discovery inventory stay as
  graccess-mcp's galaxy plugin and `onboard_from_discovery` expect? A change needs a
  CHANGELOG entry that says so.
- **Plan compliance**: the diff matches `docs/plans/gh-<n>-*.md` for the issue the PR
  closes: files, order, proof. Unplanned files changed, or "Proof" items not
  demonstrated, are Important.
- **Boundaries**: System Platform knowledge (PV choice, UDA types, IO binding names)
  in the inventory; `bind.py` or `scripts/ServiceConflicts.ps1` changed here alone;
  `faults.py` changed without graccess-mcp's `simulator/faults.py`. A dependency no
  longer pinned exactly. A CLAUDE.md or README statement this change made false.

## What Important means

Important: would break behavior, let an MCP tool write, weaken the fault API's or
the bind's checks, break the client contract without saying so, or contradict the
accepted plan. Everything else, including style and naming, is a Nit.

## Cap the nits

At most five nits; summarize the rest as a count.

## Do not report

`.venv/`, `.venv-verify/`, `logs/`, `opcua_discovery.json`, and decisions CLAUDE.md
lists as settled.
