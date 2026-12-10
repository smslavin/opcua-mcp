#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Install the OpcuaMCP server and OpcuaSimulator as Windows services via NSSM.

.DESCRIPTION
    Installs two services:
      <ServicePrefix> OpcuaMCP        - OPC-UA MCP server     (port 8002, or -Port)
      <ServicePrefix> OpcuaSimulator  - OPC-UA simulator      (port 4841 or -EndpointPort, fault API port 8092 or -FaultPort)

    NSSM must be on PATH (https://nssm.cc/download). Run as Administrator.

    graccess-mcp's install_services.ps1 calls this script for these two
    services, with its -OpcuaMcpPort, -OpcuaSimulatorPort, -OpcuaEndpointPort,
    -BindHost and -SiteAddress.

.PARAMETER Port
    Port the MCP server listens on. Default: the existing OpcuaMCP service's,
    else 8002, so a re-run keeps the port the aggregator and the site expect.

.PARAMETER FaultPort
    Port the simulator's fault API listens on, where a network team opens only
    certain ports (#26). Sets the service and its firewall rule. Default: the
    existing OpcuaSimulator service's, else 8092. The OPC-UA endpoint stays
    on loopback.

.PARAMETER EndpointPort
    Port of the simulator's OPC-UA endpoint, for a machine where another
    OPC-UA server already holds 4841 (#29). It stays on loopback: only the MCP
    server beside it reads it, so it needs no firewall rule. Other than 4841,
    the MCP service also gets the matching OPCUA_ENDPOINT, which wins over
    .env's. Default: the existing OpcuaSimulator service's, else 4841.

.PARAMETER BindHost
    Address the MCP server and the simulator's fault API listen on. Default:
    the existing OpcuaMCP service's, else 127.0.0.1 (this machine only), so a
    re-run keeps a remote install remote (#14); give 127.0.0.1 to move back
    to loopback. Give this machine's own address when the
    site's web-app machine connects from elsewhere (opcua-mcp#10); a wildcard
    such as 0.0.0.0 is refused. Neither has auth of its own, so a remote bind
    also needs -SiteAddress, refuses to install unless Windows Firewall is on
    and blocks inbound by default for every network this machine uses, and
    creates rules that let only the site's machine in (#13). The OPC-UA
    endpoint stays on loopback.

.PARAMETER SiteAddress
    With a remote -BindHost: the site machine's IP address (or several,
    comma-separated). The firewall rules this script creates allow only
    these. Names, subnets and wildcards are refused. Default: the addresses
    of the rules an earlier remote install created.

.PARAMETER AcceptOpenFirewall
    With a remote -BindHost: install even though Windows Firewall is off, or
    allows inbound by default, on a network profile in use, with a warning
    instead of stopping. Only for a machine that a network firewall already
    keeps every machine but the site's away from. The rules are still created,
    and take effect if Windows Firewall is turned on later.

.PARAMETER ServicePrefix
    The service names' prefix. Default: the AGENT_RECON_SERVICE_PREFIX environment variable, else "AVEVA Agent Recon".

.EXAMPLE
    # Edit the Configuration block below, then:
    .\install_services.ps1
    .\install_services.ps1 -BindHost <MES_IP> -SiteAddress <SITE_IP>
#>
param(
    [ValidateRange(0, 65535)][int]$Port = 0,
    [ValidateRange(0, 65535)][int]$FaultPort = 0,
    [ValidateRange(0, 65535)][int]$EndpointPort = 0,
    [string]$BindHost = "",
    [string[]]$SiteAddress = @(),
    [switch]$AcceptOpenFirewall,
    [string]$ServicePrefix = $(if ($env:AGENT_RECON_SERVICE_PREFIX) { $env:AGENT_RECON_SERVICE_PREFIX } else { "AVEVA Agent Recon" })
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# -- Configuration --------------------------------------------------------------

$Root            = $PSScriptRoot
$PublishInterval = "2"

# -- End Configuration ----------------------------------------------------------

$McpName = "$ServicePrefix OpcuaMCP"
$SimName = "$ServicePrefix OpcuaSimulator"

function Get-ExistingSetting([string]$ServiceName, [string]$Key, [string]$ServicesKey = "HKLM:\SYSTEM\CurrentControlSet\Services") {
    <# A setting an earlier install gave the service, such as OPCUA_MCP_BIND_HOST, or "" if none. #>
    # No service yet: nothing to read. Under StrictMode, .AppEnvironmentExtra on
    # the missing result threw, so a first install never got past here.
    $props = Get-ItemProperty -Path "$ServicesKey\$ServiceName\Parameters" -Name AppEnvironmentExtra -ErrorAction SilentlyContinue
    if (-not $props) { return "" }
    foreach ($line in @($props.AppEnvironmentExtra)) {
        if ("$line" -match "^$Key=(.+)$") { return $Matches[1].Trim() }
    }
    ""
}

function Get-ExistingBindHost([string]$ServiceName, [string]$ServicesKey = "HKLM:\SYSTEM\CurrentControlSet\Services") {
    <# The bind address an earlier install gave the service, or "" if none. #>
    Get-ExistingSetting $ServiceName "OPCUA_MCP_BIND_HOST" $ServicesKey
}

function Get-ExistingSiteAddresses([string]$Group) {
    <# The remote addresses of the rules an earlier remote install created. #>
    @(Get-NetFirewallRule -Group $Group -ErrorAction SilentlyContinue | Get-NetFirewallAddressFilter |
        ForEach-Object { $_.RemoteAddress } | Select-Object -Unique)
}

# A re-run keeps the existing service's bind address (#14): without this, a
# re-run with no -BindHost moved a remote install back to loopback, cut the
# site off and removed its firewall rules, with no error.
$BindHost = $BindHost.Trim()
if (-not $BindHost) {
    $BindHost = Get-ExistingBindHost $McpName
    if ($BindHost) { Write-Host "Keeping the existing service's bind address, $BindHost." }
    else { $BindHost = "127.0.0.1" }
}
if ($BindHost -in @("0.0.0.0", "::", "*")) {
    Write-Error "-BindHost '$BindHost': give this machine's own address (or 127.0.0.1), not a wildcard."
}
$Loopback = $BindHost -in @("127.0.0.1", "localhost", "::1")

function Resolve-Port([int]$Given, [string]$ServiceName, [string]$Key, [int]$Default,
                      [string]$ServicesKey = "HKLM:\SYSTEM\CurrentControlSet\Services") {
    <# The given port, else the one an earlier install gave the service, else the default. #>
    if ($Given -ne 0) { return $Given }
    $existing = Get-ExistingSetting $ServiceName $Key $ServicesKey
    if ($existing -match '^\d+$') {
        Write-Host "Keeping $ServiceName's port, $existing."
        return [int]$existing
    }
    $Default
}

# The ports too, so graccess-mcp's -OpcuaMcpPort and -OpcuaSimulatorPort (or an
# earlier -Port and -FaultPort) stay (#26).
$McpPort = Resolve-Port $Port $McpName "FASTMCP_PORT" 8002
$FaultHttpPort = Resolve-Port $FaultPort $SimName "FAULT_HTTP_PORT" 8092
$OpcuaPort = Resolve-Port $EndpointPort $SimName "OPCUA_PORT" 4841   # -EndpointPort, #29

function Get-McpEnvironment([int]$McpPort, [string]$BindHost, [int]$EndpointPort) {
    <# The MCP service's settings. Its endpoint follows a moved simulator; at
       4841 it sets none, so .env's OPCUA_ENDPOINT (a real server, say) still applies. #>
    $lines = @("FASTMCP_PORT=$McpPort", "OPCUA_MCP_BIND_HOST=$BindHost")
    if ($EndpointPort -ne 4841) { $lines += "OPCUA_ENDPOINT=opc.tcp://127.0.0.1:$EndpointPort/avevawaterSimulator" }
    $lines -join "`n"
}
$McpEnv = Get-McpEnvironment $McpPort $BindHost $OpcuaPort

# simulator.py loads .env over its service settings: say so if it would move the endpoint back.
$dotEnv = Join-Path $PSScriptRoot ".env"
if (Test-Path $dotEnv) {
    foreach ($line in Get-Content $dotEnv) {
        if ($line -match '^\s*OPCUA_PORT\s*=\s*(\d+)' -and [int]$Matches[1] -ne $OpcuaPort) {
            Write-Warning "$dotEnv sets OPCUA_PORT=$($Matches[1]), which the simulator uses over this install's $OpcuaPort. Remove it from .env."
        }
    }
}

# A remote bind puts servers with no auth on the network: check the firewall
# will limit them before changing anything.
. (Join-Path $PSScriptRoot "scripts\Firewall.ps1")
$FirewallGroup = Get-SiteFirewallGroup $ServicePrefix
if (-not $Loopback) {
    if ($SiteAddress.Count -eq 0) {
        # A re-run keeps the site addresses too, from the rules it created last time.
        $SiteAddress = @(Get-ExistingSiteAddresses $FirewallGroup)
        if ($SiteAddress.Count -gt 0) { Write-Host "Keeping the existing firewall rules' site address(es), $($SiteAddress -join ', ')." }
    }
    $SiteAddresses = @(ConvertTo-SiteAddresses $SiteAddress)
    Assert-FirewallBlocksByDefault -AcceptOpen:$AcceptOpenFirewall
} elseif ($SiteAddress.Count -gt 0 -or $AcceptOpenFirewall) {
    Write-Error "-SiteAddress and -AcceptOpenFirewall only apply with a remote -BindHost (this machine's own address)."
}

if (-not (Get-Command nssm -ErrorAction SilentlyContinue)) {
    Write-Error "nssm not found on PATH. Download from https://nssm.cc/download and add to PATH."
}

# Before changing anything: refuse to install beside these services under
# another -ServicePrefix (the old "AVEVA Demo" ones), which would hold the
# ports whenever they run, and refuse a port anything else holds. The services'
# own listeners are fine: they are replaced. The check is the same file in the
# other products' installers (#19).
. (Join-Path $PSScriptRoot "scripts\ServiceConflicts.ps1")
$conflicts = @(Get-ServiceConflicts ([ordered]@{
        $McpName = $McpPort
        $SimName = @([int]$OpcuaPort, [int]$FaultHttpPort)
    }) -ServicePrefix $ServicePrefix `
    -Uninstall @{ "*" = '.\uninstall_services.ps1 -ServicePrefix "{0}"' } `
    -PortHint "Stop it, or pick another port with -Port (the MCP server), -FaultPort (the fault API) or -EndpointPort (the simulator's OPC-UA endpoint).")
if ($conflicts.Count -gt 0) {
    Write-Error ("Cannot install; fix these first:`n  - " + ($conflicts -join "`n  - "))
}

$LogDir = Join-Path $Root "logs"
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null

$exe = Join-Path $Root ".venv\Scripts\python.exe"

$Services = @(
    @{
        Name   = $McpName
        Args   = "server.py"
        Env    = $McpEnv
        LogOut = Join-Path $LogDir "opcua-mcp-stdout.log"
        LogErr = Join-Path $LogDir "opcua-mcp-stderr.log"
        Desc   = "OPC-UA MCP Server - brownfield OPC-UA data access (port $McpPort)"
    },
    @{
        Name   = $SimName
        Args   = "simulator.py"
        Env    = "OPCUA_PORT=$OpcuaPort`nPUBLISH_INTERVAL=$PublishInterval`nFAULT_HTTP_PORT=$FaultHttpPort`nFAULT_HTTP_BIND_HOST=$BindHost"
        LogOut = Join-Path $LogDir "opcua-simulator-stdout.log"
        LogErr = Join-Path $LogDir "opcua-simulator-stderr.log"
        Desc   = "OPC-UA Simulator - synthetic WTP data via asyncua (port $OpcuaPort), fault API (port $FaultHttpPort)"
    }
)

foreach ($svc in $Services) {
    $name = $svc.Name
    Write-Host "`nInstalling $name ..." -ForegroundColor Cyan

    $existing = Get-Service -Name $name -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.Status -eq "Running") { nssm stop $name confirm }
        nssm remove $name confirm
    }

    nssm install $name $exe $svc.Args
    nssm set $name AppDirectory $Root
    nssm set $name Description $svc.Desc
    nssm set $name AppEnvironmentExtra $svc.Env
    nssm set $name AppStdout $svc.LogOut
    nssm set $name AppStderr $svc.LogErr
    nssm set $name AppStdoutCreationDisposition 4
    nssm set $name AppStderrCreationDisposition 4
    nssm set $name AppRotateFiles 1
    nssm set $name AppRotateBytes 10485760
    nssm set $name AppTimestampLog 1   # NSSM 2.24-101 pre-release: a timestamp on every log line
    nssm set $name AppExit Default Restart
    nssm set $name AppRestartDelay 60000
    nssm set $name Start SERVICE_AUTO_START

    Write-Host "  $name installed OK" -ForegroundColor Green
}

Write-Host "`nStarting services ..." -ForegroundColor Cyan
# Start simulator first so data is ready when MCP server fields its first query
foreach ($name in @($SimName, $McpName)) {
    nssm start $name
    Start-Sleep -Milliseconds 500
    $status = (Get-Service -Name $name).Status
    Write-Host "  $name - $status"
}

Write-Host "`nLogs: $LogDir"
if (-not $Loopback) {
    Write-Host "`nListening on $BindHost ($McpPort, $FaultHttpPort), with no auth of their own; only the site's machine is let in:" -ForegroundColor Yellow
    Set-SiteFirewallRules $FirewallGroup ([ordered]@{
        $McpName              = $McpPort
        "$SimName fault API" = $FaultHttpPort
    }) $SiteAddresses
} else {
    Remove-SiteFirewallRules $FirewallGroup   # left by an earlier remote install; nothing listens remotely now
}
