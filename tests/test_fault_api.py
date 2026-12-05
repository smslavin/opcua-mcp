"""The simulator's fault API takes requests from the site's backend only (#13):
no browser (any Origin), no foreign Host, and no CORS header."""

import http.client
import json
import threading
from http.server import HTTPServer

import pytest

import simulator

TARGET = "RawWater_01"


@pytest.fixture
def fault_api(monkeypatch):
    """The real handler on a free loopback port. bind() sets the address it believes it is bound to."""
    server = HTTPServer(("127.0.0.1", 0), simulator._FaultHandler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    simulator.set_fault(TARGET, "normal")

    def bind(address: str) -> None:
        monkeypatch.setattr(simulator, "FAULT_HTTP_BIND_HOST", address)

    bind("127.0.0.1")
    yield server.server_address[1], bind
    server.shutdown()
    server.server_close()
    simulator.set_fault(TARGET, "normal")


def _request(port: int, method: str, path: str, headers: dict, body: bytes | None = None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    conn.putrequest(method, path, skip_host=True, skip_accept_encoding=True)
    for name, value in headers.items():
        conn.putheader(name, value)
    if body is not None:
        conn.putheader("Content-Length", str(len(body)))
    conn.endheaders(body)
    resp = conn.getresponse()
    data = resp.read()
    conn.close()
    return resp.status, dict(resp.getheaders()), data


def _post_fault(port: int, headers: dict, mode: str = "cavitation"):
    body = json.dumps({"target": TARGET, "mode": mode}).encode()
    return _request(port, "POST", "/fault", headers, body)


def test_the_site_backend_injects_a_fault(fault_api):
    port, _ = fault_api
    status, headers, _ = _post_fault(port, {"Host": f"127.0.0.1:{port}", "Content-Type": "application/json"})
    assert status == 200
    assert simulator.get_fault_status()[TARGET] == "cavitation"
    assert not any(h.lower().startswith("access-control-") for h in headers)


@pytest.mark.parametrize("origin", ["http://evil.example", "http://127.0.0.1:8080", "null"])
def test_a_browser_post_is_refused_whatever_its_origin(fault_api, origin):
    port, _ = fault_api
    # text/plain: a "simple" request a page can send without a CORS preflight.
    status, headers, body = _post_fault(port, {"Host": f"127.0.0.1:{port}", "Origin": origin,
                                               "Content-Type": "text/plain"})
    assert status == 403
    assert simulator.get_fault_status()[TARGET] == "normal"
    assert not any(h.lower().startswith("access-control-") for h in headers)


def test_a_rebound_host_is_refused(fault_api):
    port, _ = fault_api
    status, _, _ = _post_fault(port, {"Host": f"evil.example:{port}"})
    assert status == 421
    assert simulator.get_fault_status()[TARGET] == "normal"


def test_a_get_from_a_browser_is_refused_too(fault_api):
    port, _ = fault_api
    status, _, _ = _request(port, "GET", "/status", {"Host": f"127.0.0.1:{port}", "Origin": "http://evil.example"})
    assert status == 403


def test_a_remote_bind_serves_its_own_address_and_loopback(fault_api):
    port, bind = fault_api
    bind("10.1.2.3")
    assert _request(port, "GET", "/health", {"Host": f"10.1.2.3:{port}"})[0] == 200
    assert _request(port, "GET", "/health", {"Host": f"localhost:{port}"})[0] == 200
    assert _request(port, "GET", "/health", {"Host": f"10.9.9.9:{port}"})[0] == 421


def test_a_preflight_gets_no_cors_answer(fault_api):
    port, _ = fault_api
    status, headers, _ = _request(port, "OPTIONS", "/fault", {"Host": f"127.0.0.1:{port}",
                                                                "Origin": "http://evil.example"})
    assert status == 501
    assert not any(h.lower().startswith("access-control-") for h in headers)


@pytest.mark.parametrize("header,name", [
    ("10.1.2.3:8092", "10.1.2.3"),
    ("LOCALHOST", "localhost"),
    ("[FD00::5]:8092", "fd00::5"),
    ("[fd00::5", ""),
    ("", ""),
])
def test_host_name(header, name):
    assert simulator._host_name(header) == name


def test_an_ipv6_bind_matches_its_bracketed_host():
    assert simulator.request_refusal({"Host": "[fd00::5]:8092"}, "fd00::5") is None
    assert simulator.request_refusal({}, "127.0.0.1")[0] == 421
