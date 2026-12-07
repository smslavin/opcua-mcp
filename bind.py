"""Where an MCP server listens, and its Host-header guard (graccess-mcp#186).

graccess-mcp, mes-mcp, mqtt-mcp and opcua-mcp each keep this file, byte for
byte: change all four together. Each repo's test_bind.py pins its hash.

Loopback (the default) keeps mcp's own guard: only localhost Host headers.
Another address serves another machine, such as the site's web-app machine.
Binding it turns mcp's guard off, so it is set again here, allowing that
address and loopback as the Host. A wildcard is refused: no Host could then be
pinned. The servers have no auth of their own, so each listens on one address
that the firewall can limit to the site's machine.
"""

import os

from mcp.server.transport_security import TransportSecuritySettings

WILDCARDS = ("0.0.0.0", "::", "*")
_LOOPBACK = ("127.0.0.1", "localhost", "::1")


def bind_settings(env_var: str) -> dict:
    """mcp.run / sse_app keyword arguments for the address in env_var (127.0.0.1 when unset)."""
    host = os.environ.get(env_var, "").strip() or "127.0.0.1"
    if host in WILDCARDS:
        raise SystemExit(f"{env_var}={host!r}: bind this machine's own address, not a wildcard")
    if host in _LOOPBACK:
        return {"host": host}
    shown = f"[{host}]" if ":" in host else host
    hosts = [f"{shown}:*", "127.0.0.1:*", "localhost:*", "[::1]:*"]
    return {"host": host, "transport_security": TransportSecuritySettings(
        enable_dns_rebinding_protection=True,
        allowed_hosts=hosts,
        allowed_origins=[f"http://{h}" for h in hosts],
    )}
