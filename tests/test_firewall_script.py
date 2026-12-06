"""The remote-bind firewall check in scripts/Firewall.ps1, run in a real
PowerShell: Windows PowerShell 5.1 (what the installer runs under) and pwsh,
whichever are here. The same file, and tests, as smslavin/mes-mcp#181.
"""

import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

FIREWALL = Path(__file__).resolve().parents[1] / "scripts" / "Firewall.ps1"
SHELLS = [s for s in ("powershell.exe", "pwsh") if shutil.which(s)]
if sys.platform != "win32":
    SHELLS = [s for s in SHELLS if s == "pwsh"]

pytestmark = pytest.mark.skipif(not SHELLS, reason="no PowerShell here")


@pytest.fixture(params=SHELLS)
def ps(request):
    """Run PowerShell with Firewall.ps1 loaded; returns the JSON of what the
    script outputs, or raises with the error's message."""
    env = dict(os.environ)
    if request.param == "powershell.exe":
        # Started from pwsh, 5.1 would inherit pwsh's module path and fail to
        # load its own modules; it rebuilds the default.
        env.pop("PSModulePath", None)

    def run(script: str):
        prelude = f"Set-StrictMode -Version Latest; $ErrorActionPreference = 'Stop'; . '{FIREWALL}'; "
        # Only the message on failure: pwsh wraps and colours its error view.
        command = (f"try {{ {prelude}ConvertTo-Json -Depth 5 -Compress -InputObject @({script}) }} "
                   "catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }")
        out = subprocess.run(
            [request.param, "-NoProfile", "-NonInteractive", "-Command", command],
            capture_output=True, text=True, timeout=60, env=env, check=False,
        )
        if out.returncode != 0:
            raise RuntimeError(out.stderr.strip() or out.stdout.strip())
        return json.loads(out.stdout)

    return run


def _profile(name, enabled=True, inbound="Block"):
    return f"[pscustomobject]@{{Name='{name}'; Enabled='{enabled}'; DefaultInboundAction='{inbound}'}}"


PRIVATE = "[pscustomobject]@{NetworkCategory='Private'}"


def test_a_firewall_that_blocks_everywhere_lets_the_install_go_on(ps):
    # With no open profile the check failed on $null.Count under StrictMode:
    # every remote install on a correctly firewalled machine stopped.
    profiles = ", ".join([_profile("Domain"), _profile("Private"), _profile("Public")])
    assert ps(f"Assert-FirewallBlocksByDefault -Profiles @({profiles}) -Connections @({PRIVATE}); 'went on'") == [
        "went on"]


def test_an_open_firewall_stops_the_install(ps):
    # One open profile came back as a bare string, with no Count either.
    with pytest.raises(RuntimeError, match=re.escape("Private (allows inbound by default)")):
        ps(f"Assert-FirewallBlocksByDefault -Profiles @({_profile('Private', inbound='Allow')}) -Connections @({PRIVATE})")


def test_accept_open_firewall_only_warns(ps):
    script = (f"Assert-FirewallBlocksByDefault -AcceptOpen -Profiles @({_profile('Private', enabled=False)}) "
              f"-Connections @({PRIVATE}) 3>$null; 'went on'")
    assert ps(script) == ["went on"]


def test_site_addresses_are_split_and_checked(ps):
    assert ps("ConvertTo-SiteAddresses @('10.0.0.5, 10.0.0.6', 'fd00::7')") == ["10.0.0.5", "10.0.0.6", "fd00::7"]
    with pytest.raises(RuntimeError, match="would allow every machine"):
        ps("ConvertTo-SiteAddresses @('0.0.0.0')")
