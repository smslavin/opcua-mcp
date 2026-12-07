"""Serving another machine: OPCUA_MCP_BIND_HOST and the Host-header guard (opcua-mcp#10),
and the simulator's fault API address.

bind.py is shared byte for byte with the other MCP servers' repos (graccess-mcp#186):
graccess-mcp, mes-mcp, mqtt-mcp and opcua-mcp. These cases are the same in each.
"""

import hashlib
from pathlib import Path

import httpx2
import pytest
from mcp.server.mcpserver import MCPServer

import bind
import simulator

ENV = "OPCUA_MCP_BIND_HOST"
# sha256 of bind.py with LF line endings, the same in all four repos.
BIND_SHA256 = "29b5b0b91ac936debed7729a44150aef5f0f8589460d8c1882cf10b597c6788a"


def test_bind_py_is_the_shared_copy():
    text = Path(bind.__file__).read_bytes().replace(b"\r\n", b"\n")
    assert hashlib.sha256(text).hexdigest() == BIND_SHA256, (
        "bind.py changed: make the same change in graccess-mcp, mes-mcp, mqtt-mcp and opcua-mcp, "
        "then update BIND_SHA256 in each repo's test_bind.py")


def _settings(monkeypatch, address: str) -> dict:
    monkeypatch.setenv(ENV, address)
    return bind.bind_settings(ENV)


async def _status(settings: dict, host_header: str) -> int:
    """POST /messages/ with no session: 421 if the Host guard refuses it, else 400 (no session_id)."""
    app = MCPServer("t").sse_app(**settings)
    async with httpx2.AsyncClient(transport=httpx2.ASGITransport(app=app), base_url="http://x") as client:
        resp = await client.post("/messages/", content=b"{}",
                                 headers={"Host": host_header, "Content-Type": "application/json"})
    return resp.status_code


@pytest.mark.parametrize("address,host_header,status", [
    ("10.1.2.3", "10.1.2.3:8000", 400),       # the address the other machine dials
    ("10.1.2.3", "127.0.0.1:8000", 400),      # a local caller still works
    ("10.1.2.3", "evil.example:8000", 421),   # DNS rebinding: refused
    ("127.0.0.1", "10.1.2.3:8000", 421),      # loopback keeps mcp's localhost-only guard
    ("127.0.0.1", "localhost:8000", 400),
    ("fd00::5", "[fd00::5]:8000", 400),
])
async def test_the_host_guard_allows_the_bind_address_and_loopback(monkeypatch, address, host_header, status):
    assert await _status(_settings(monkeypatch, address), host_header) == status


def test_default_is_loopback(monkeypatch):
    monkeypatch.delenv(ENV, raising=False)
    assert bind.bind_settings(ENV) == {"host": "127.0.0.1"}
    assert _settings(monkeypatch, "  ") == {"host": "127.0.0.1"}


@pytest.mark.parametrize("wildcard", bind.WILDCARDS)
def test_a_wildcard_bind_is_refused_naming_the_setting(monkeypatch, wildcard):
    with pytest.raises(SystemExit, match=f"{ENV}=.*not a wildcard"):
        _settings(monkeypatch, wildcard)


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
