# Changelog

Each release is a git tag, `vX.Y.Z`. Issue numbers refer to this repo unless they name another.

## Unreleased

- **`AGENT_RECON_SERVICE_PREFIX` sets the default service prefix** (smslavin/mcp-aggregator#30). The `-ServicePrefix` default, `"AVEVA Agent Recon"`, was written into every installer and uninstaller across six repos, so a site with another prefix had to pass it to each one. They now read the machine environment variable `AGENT_RECON_SERVICE_PREFIX` first; unset, nothing changes, and `-ServicePrefix` still wins over it.

## 0.8.0

- **`install_services.ps1 -EndpointPort` moves the simulator's OPC-UA endpoint** (#29). It was fixed at 4841, so on a machine where another product's OPC-UA server holds 4841 the install stopped, with no way around it. `-EndpointPort` sets the simulator's `OPCUA_PORT` and, other than 4841, the MCP service's `OPCUA_ENDPOINT` to match; a re-run keeps the installed port. The endpoint stays on loopback. The installer warns when `.env` sets a different `OPCUA_PORT`, which the simulator would use instead. graccess-mcp passes its `-OpcuaEndpointPort` through.

## 0.7.0

- **`install_services.ps1 -FaultPort` chooses the simulator's fault API port** (#26). It was fixed at 8092, so a site whose network opens only certain ports couldn't move it. `-FaultPort` sets the OpcuaSimulator service's `FAULT_HTTP_PORT` and its firewall rule; a re-run without it keeps the installed service's port, as `-Port` already did for the MCP server. graccess-mcp passes its `-OpcuaSimulatorPort` through.

## 0.6.2

- **The bind helper is one shared file** (graccess-mcp#186). graccess-mcp, mes-mcp, mqtt-mcp and opcua-mcp each kept their own copy of the code that refuses a wildcard bind and sets the Host-header guard, differing only in the setting's name, so a fix to this guard meant four separate edits. Each repo now has the same `bind.py`, byte for byte, which takes the setting's name (`OPCUA_MCP_BIND_HOST` here); a test in each repo pins its hash and fails if one copy changes alone. No behaviour change.

## 0.6.1

- **A remote install no longer stops on a correctly firewalled machine.** `install_services.ps1 -BindHost` checks that Windows Firewall blocks inbound on every profile in use. When none was open, or exactly one, PowerShell failed in that check with "The property 'Count' cannot be found", so the install stopped on a machine set up as the README asks; graccess-mcp's installer runs this one on a remote install, so it stopped there too. `tests/test_firewall_script.py` runs the check in Windows PowerShell and pwsh (the same fix as smslavin/mes-mcp#181).

## 0.6.0

- **A first install works again.** `install_services.ps1` read the existing services' settings in a way that `Set-StrictMode` turns into an error when there is no service yet, so an install on a new machine, or under a new `-ServicePrefix`, stopped before installing anything.
- **The installer refuses to install beside an older install, or on a held port** (#19). With `AVEVA Demo OpcuaMCP` and `AVEVA Demo OpcuaSimulator` still there, it installed the `AVEVA Agent Recon` pair beside them on 8002, 4841 and 8092; the new services couldn't bind, NSSM restarted them every 60 s, and after a reboot whichever started first won. It checked nothing before installing. It now refuses, before changing anything, while either service exists under another `-ServicePrefix`, and gives the command that removes them. It also refuses while anything but the services themselves holds one of the three ports, and names the process and its service. The check, `scripts/ServiceConflicts.ps1`, is the same file in mes-mcp, graccess-mcp, mqtt-mcp, agent-chat-ui and mcp-aggregator.
- **`install_services.ps1` takes `-Port`** for the MCP server, so graccess-mcp's installer can call it (smslavin/graccess-mcp#172) instead of defining OpcuaMCP and OpcuaSimulator itself. Without `-Port`, a re-run keeps the existing service's port, else 8002.
- **Log lines carry timestamps.** Both services set NSSM's `AppTimestampLog`, as graccess-mcp's services do.

## 0.5.1

- **A re-run keeps a remote install remote** (#14). `install_services.ps1` without `-BindHost` moved the MCP server and the fault API back to loopback, cut the site off from OPC-UA and removed the firewall rules, with no error. It now keeps the existing OpcuaMCP service's bind address, as mqtt-mcp's installer does, and without `-SiteAddress` reuses the addresses of the rules the last remote install created. `-BindHost 127.0.0.1` moves an install back to loopback.

## 0.5.0

- **The fault API refuses browsers** (#13). It sent `Access-Control-Allow-Origin: *` and checked nothing, so any web page that could reach port 8092 could inject faults; a `text/plain` POST needs no CORS preflight, so dropping the header alone wouldn't stop it. Only the galaxy site plugin's backend calls the API, and it sends no `Origin`. The API now refuses any request with an `Origin` (403) and any `Host` but its bind address or loopback (421), and sends no CORS headers.
- **A remote `-BindHost` now needs `-SiteAddress` and a working firewall** (#13), as in graccess-mcp (smslavin/graccess-mcp#170). Before changing anything, `install_services.ps1` stops unless Windows Firewall is on, with inbound blocked by default, for every network profile in use; `-AcceptOpenFirewall` installs anyway, with a warning, where a network firewall already admits only the site's machine. It then creates the 8002 and 8092 rules from the site's address (firewall group `<ServicePrefix> opcua-mcp`) instead of printing them, and `uninstall_services.ps1` removes them. Remote installs must add `-SiteAddress <SITE_IP>`.

## 0.4.0

- **Serves a site on another machine** (#10). `OPCUA_MCP_BIND_HOST` (default `127.0.0.1`) sets the address the MCP server listens on and `FAULT_HTTP_BIND_HOST` the simulator's fault API's; `install_services.ps1 -BindHost <address>` sets both. With an address other than loopback, the MCP server lets through only requests whose `Host` is that address or loopback (others get `421`), and the installer prints the firewall rules to add. A wildcard such as `0.0.0.0` is refused.
- **Services are named `AVEVA Agent Recon …`**, not `AVEVA Demo …`. Both scripts take `-ServicePrefix`; remove an older install with `.\uninstall_services.ps1 -ServicePrefix "AVEVA Demo"` before installing.

## 0.3.0

Breaking: `discover_plant` and `opcua_discover.py` return a different shape. Deploy graccess-mcp's matching change first: it reads both shapes.

- **Discovery is a neutral inventory** (#3). `discover_plant` and `opcua_discover.py` return the equipment types under the plant root, their instances, and each instance's variables with node ID, browse path, data type and value (`"format": "opcua-inventory/1"`). The System Platform rules (which attribute becomes PV, UDA types, the `RawWater_01` → `RawWater01_Flow` tag names and the OPCDataSim DIO prefix) moved to graccess-mcp, which owns the galaxy side; so did `OPCUA_DIO_PREFIX`. The dead `galaxy_attr` computation and the reference to a `bind_opcua_galaxy.py` that doesn't exist are gone with them.

## 0.2.0

Breaking: tool names and results changed. The galaxy site plugin in smslavin/graccess-mcp needs its matching release.

- **Connects to `OPCUA_ENDPOINT` by itself** (#1). The first tool call connects, with `OPCUA_USERNAME`/`OPCUA_PASSWORD` if set, and asyncua reconnects after a drop; a call that finds the session just dropped retries once. `connect_server` and `disconnect_server` are gone: they let any chat session repoint or disconnect the one connection every user shares, and carried a password through the model. `discover_plant` lost its `endpoint` argument for the same reason.
- **Failures are tool errors** (#4). An unreachable server, an unknown node or path, a discovery that can't resolve its namespace, and a read where no node could be read all raise, so the client sees `isError` instead of a cached, audited "success". `read_nodes` still returns partial results, with an error entry per failed node.
- **Searches and tree walks are bounded** (#2). `search_nodes` stops after 100 matches, 2000 visited nodes or 30 s; `browse_tree` after 500 nodes or 30 s. Each says which limit it hit in `stopped_by`. Both skip namespace 0. Every tool gives up after 45 s, before the aggregator's 60 s timeout. Searches list children in batches of 20 and read values per folder in one request.
- **One tool set, shared verbs with mqtt-mcp, structured output** (#6). `browse_nodes` takes a `node_id` or a `path` (replaces `browse_by_path`); `read_nodes` replaces `read_node` and `read_multiple`; `search_nodes` takes `root_node_id` (replaces `search_in_modelview`). Every tool returns structured content with one node shape. `browse_tree` gives each node its browse path from the start node instead of the `binding_node` string with its hard-coded `OPCUA:WaterSim` alias.
- **Tests and pinned dependencies** (#5). `requirements.txt` pins exact versions; `tests/` runs every tool against `simulator.py`, including a simulator restart; CI runs them on Python 3.11 and 3.13.
- asyncua's per-request INFO logging is off, so the service log shows this server's own lines and warnings.
- `discover_plant`'s `endpoint` field is the URL; it was the repr of a parsed URL.

## 0.1.0

- **Its own repo.** opcua-mcp, with the Water Treatment Plant simulator, moved out of smslavin/mcp-servers, with its history, so it can be versioned and tagged. The code is unchanged from mcp-servers c37ae66.
- Already there before the move: tools declared read-only, the simulator's fault injection HTTP port (`FAULT_HTTP_PORT`), and `opcua_discover.py` for galaxy onboarding.
