"""Serving another machine (opcua-mcp#10): OPCUA_MCP_BIND_HOST, the Host-header guard,
and the simulator's fault API address."""

import httpx2
import pytest

import server
import simulator


async def _status(bind: str, host_header: str) -> int:
    """POST /messages/ with no session: 421 if the Host guard refuses it, else 400 (no session_id)."""
    app = server.mcp.sse_app(**server.bind_settings(bind))
    async with httpx2.AsyncClient(transport=httpx2.ASGITransport(app=app), base_url="http://x") as client:
        resp = await client.post("/messages/", content=b"{}",
                                 headers={"Host": host_header, "Content-Type": "application/json"})
    return resp.status_code


@pytest.mark.parametrize("bind,host_header,status", [
    ("10.1.2.3", "10.1.2.3:8002", 400),       # the address the other machine dials
    ("10.1.2.3", "127.0.0.1:8002", 400),
    ("10.1.2.3", "evil.example:8002", 421),   # DNS rebinding: refused
    ("127.0.0.1", "10.1.2.3:8002", 421),      # loopback keeps mcp's localhost-only guard
    ("127.0.0.1", "localhost:8002", 400),
    ("fd00::5", "[fd00::5]:8002", 400),
])
async def test_the_host_guard_allows_the_bind_address_and_loopback(bind, host_header, status):
    assert await _status(bind, host_header) == status


def test_default_is_loopback():
    assert server.bind_settings("") == {"host": "127.0.0.1"}


@pytest.mark.parametrize("wildcard", ["0.0.0.0", "::", "*"])
def test_a_wildcard_bind_is_refused(wildcard):
    with pytest.raises(SystemExit, match="not a wildcard"):
        server.bind_settings(wildcard)


class FakeHTTPServer:
    bound = None

    def __init__(self, address, handler):
        FakeHTTPServer.bound = address

    def serve_forever(self):
        pass


def test_the_fault_api_binds_the_configured_address(monkeypatch):
    monkeypatch.setattr(simulator, "HTTPServer", FakeHTTPServer)
    monkeypatch.setattr(simulator, "FAULT_HTTP_BIND_HOST", "10.1.2.3")
    simulator._start_http_server()
    assert FakeHTTPServer.bound == ("10.1.2.3", simulator.FAULT_HTTP_PORT)


def test_the_fault_api_defaults_to_loopback_and_refuses_a_wildcard(monkeypatch):
    monkeypatch.delenv("FAULT_HTTP_BIND_HOST", raising=False)
    import importlib
    assert importlib.reload(simulator).FAULT_HTTP_BIND_HOST == "127.0.0.1"
    monkeypatch.setattr(simulator, "HTTPServer", FakeHTTPServer)
    monkeypatch.setattr(simulator, "FAULT_HTTP_BIND_HOST", "0.0.0.0")
    with pytest.raises(SystemExit, match="own address"):
        simulator._start_http_server()
