# opcua-mcp

An MCP server over one OPC-UA server (`OPCUA_ENDPOINT`), with read-only tools to
browse, search and read nodes and to discover the plant's equipment, plus the WTP
simulator (`simulator.py`) and its fault API used in demos. On a site it sits
behind mcp-aggregator as the `opcua` backend (tools `opcua__<tool>`); graccess-mcp's
galaxy plugin calls those tools and the fault API, and its `onboard_from_discovery`
consumes `discover_plant` / `opcua_discover.py` output.

## How work flows here

1. **Intent** is a GitHub issue: problem, outcome, constraints, open questions. Assignee = in progress; a merged PR with `Closes #N` = done.
2. **Plan** before code. Features use the `plan-change` skill, which writes `docs/plans/gh-<n>-<slug>.md`; bugs use `fix-bug` (failing test first, then tests locked).
3. **Build** against the plan. If the work departs from it, update the plan file in the same commit.
4. **Verify**: `scripts/verify.sh` must end with `VERIFY OK`. Paste the output before calling anything done.
5. **Review** against `REVIEW.md` before merge.
6. **Parallel work**: one issue per git worktree (`claude --worktree gh-<n>`), and only when the plans touch different files. Assign each issue before starting.

The skills and hooks come from the `dev-workflow` plugin, which `.claude/settings.json` enables. Its hooks read `.claude/workflow.json`: the service venv (`.venv/`), `.venv-verify/`, `logs/` and `opcua_discovery.json` are never edited; `tests/` is frozen while a `fix-bug` test lock is on; no formatter runs on edit, because CI enforces none.

## Settled decisions

- Every MCP tool is read-only and says so (`readOnlyHint=True`).
- One configured server, one shared connection: no tool connects elsewhere or
  disconnects it, and credentials come from the environment, never the model.
- Walks are bounded (`browse_tree` 500 nodes; `search_nodes` 100 matches or 2000
  visited; 30 s), and every tool gives up after 45 s, before the aggregator's 60 s.
- Failures are tool errors, not results.
- The discovery inventory says what the server has and nothing about System
  Platform; mapping it to a galaxy is graccess-mcp's job (opcua-mcp#3).
- `faults.py` mirrors graccess-mcp's `simulator/faults.py`, so a fault hits the same
  instances on the MQTT and OPC-UA simulators.
- The fault API refuses any request with an `Origin` and any `Host` but its own
  address or loopback, and sends no CORS headers.
- `bind.py` is byte-for-byte the same file in graccess-mcp, mes-mcp, mqtt-mcp and
  opcua-mcp, pinned by hash in `tests/test_bind.py`: change all four together. The
  servers have no auth of their own, so a non-loopback bind relies on the firewall
  rules the installer creates. `scripts/ServiceConflicts.ps1` is shared the same way
  across six repos.
- Dependencies are pinned to exact versions; `mcp` matches mcp-aggregator and
  mqtt-mcp.

## Releases

Each release is a tag `vX.Y.Z` with a `CHANGELOG.md` entry. A renamed or removed
tool, a changed result shape, or a changed fault API breaks graccess-mcp's galaxy
plugin: say so in the entry.

## Testing

`scripts/verify.sh` runs what CI runs: `python -m pytest`, which starts
`simulator.py` on free ports. Healthy: 73 passed in about 20s, then `VERIFY OK`.
`scripts/verify.sh --setup` creates `.venv-verify` (Python 3.13) from
`requirements-dev.txt`, leaving the services' `.venv` alone. The Python 3.11 leg
runs only in CI.
