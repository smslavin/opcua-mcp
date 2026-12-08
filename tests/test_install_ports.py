"""install_services.ps1's port choice (#26), run in a real PowerShell: Windows
PowerShell 5.1 (what the installer runs under) and pwsh, whichever are here.

The installer needs Administrator and NSSM, so this loads only its
Get-ExistingSetting and Resolve-Port functions, and points them at a scratch
registry key under HKCU instead of the services key.
"""

import json
import os
import shutil
import subprocess
import sys
import uuid
from pathlib import Path

import pytest

INSTALLER = Path(__file__).resolve().parents[1] / "install_services.ps1"
SHELLS = [s for s in ("powershell.exe", "pwsh") if shutil.which(s)]

pytestmark = pytest.mark.skipif(sys.platform != "win32" or not SHELLS, reason="needs Windows PowerShell and the registry")


@pytest.fixture(params=SHELLS)
def ps(request):
    """Run PowerShell with the installer's port functions loaded and a scratch
    services key; returns the JSON of what the script outputs."""
    env = dict(os.environ)
    if request.param == "powershell.exe":
        env.pop("PSModulePath", None)   # as in test_firewall_script.py
    key = f"HKCU:\\Software\\opcua-mcp-test-{uuid.uuid4().hex}"

    def run(script: str, services: dict[str, list[str]] | None = None):
        setup = "".join(
            f"New-Item -Path '{key}\\{name}\\Parameters' -Force | Out-Null; "
            f"New-ItemProperty -Path '{key}\\{name}\\Parameters' -Name AppEnvironmentExtra "
            f"-PropertyType MultiString -Value @({', '.join(repr(v) for v in values)}) | Out-Null; "
            for name, values in (services or {}).items()
        )
        load = (
            f"$ast = [Management.Automation.Language.Parser]::ParseFile('{INSTALLER}', [ref]$null, [ref]$null); "
            "$ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and "
            "$n.Name -in 'Get-ExistingSetting', 'Resolve-Port', 'Get-McpEnvironment' }, $true) | ForEach-Object { Invoke-Expression $_.Extent.Text }; "
        )
        command = (
            f"try {{ Set-StrictMode -Version Latest; $ErrorActionPreference = 'Stop'; $Key = '{key}'; {load}{setup}"
            f"ConvertTo-Json -Compress -InputObject @({script}) }} "
            "catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 } "
            f"finally {{ if (Test-Path '{key}') {{ Remove-Item -Path '{key}' -Recurse -Force }} }}"
        )
        out = subprocess.run([request.param, "-NoProfile", "-NonInteractive", "-Command", command],
                             capture_output=True, text=True, timeout=60, env=env, check=False)
        if out.returncode != 0:
            raise RuntimeError(out.stderr.strip() or out.stdout.strip())
        return json.loads(out.stdout)

    return run


SIM = "AVEVA Agent Recon OpcuaSimulator"


def test_a_given_port_wins(ps):
    assert ps(f"Resolve-Port 53005 '{SIM}' 'FAULT_HTTP_PORT' 8092 $Key 6>$null",
              {SIM: ["FAULT_HTTP_PORT=9999"]}) == [53005]


def test_a_rerun_keeps_the_installed_fault_port(ps):
    # Without this, a re-run without -FaultPort would move the API back to 8092
    # and off the port the network allows (#26).
    assert ps(f"Resolve-Port 0 '{SIM}' 'FAULT_HTTP_PORT' 8092 $Key 6>$null",
              {SIM: ["OPCUA_PORT=4841", "FAULT_HTTP_PORT=53005", "FAULT_HTTP_BIND_HOST=10.1.2.3"]}) == [53005]


def test_a_first_install_uses_the_default(ps):
    assert ps(f"Resolve-Port 0 '{SIM}' 'FAULT_HTTP_PORT' 8092 $Key 6>$null") == [8092]


def test_another_setting_is_not_taken_for_the_port(ps):
    assert ps(f"Resolve-Port 0 '{SIM}' 'FAULT_HTTP_PORT' 8092 $Key 6>$null",
              {SIM: ["OPCUA_PORT=4841", "FAULT_HTTP_BIND_HOST=10.1.2.3"]}) == [8092]


# --- -EndpointPort (#29) ---------------------------------------------------------


def test_a_rerun_keeps_the_installed_endpoint_port(ps):
    # Another OPC-UA server holds 4841 there: a re-run must not move back onto it.
    assert ps(f"Resolve-Port 0 '{SIM}' 'OPCUA_PORT' 4841 $Key 6>$null",
              {SIM: ["OPCUA_PORT=4842", "FAULT_HTTP_PORT=53005"]}) == [4842]


def test_the_mcp_server_follows_a_moved_endpoint(ps):
    env = ps("Get-McpEnvironment 53002 '10.1.2.3' 4842")[0].split("\n")
    assert env == ["FASTMCP_PORT=53002", "OPCUA_MCP_BIND_HOST=10.1.2.3",
                   "OPCUA_ENDPOINT=opc.tcp://127.0.0.1:4842/avevawaterSimulator"]


def test_at_4841_the_service_leaves_the_endpoint_to_dotenv(ps):
    # A brownfield .env points OPCUA_ENDPOINT at a real server; a service
    # setting would override it.
    env = ps("Get-McpEnvironment 8002 '127.0.0.1' 4841")[0]
    assert "OPCUA_ENDPOINT" not in env
