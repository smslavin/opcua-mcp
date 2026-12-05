#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Install the OpcuaMCP server and OpcuaSimulator as Windows services via NSSM.

.DESCRIPTION
    Installs two services:
      <ServicePrefix> OpcuaMCP        - OPC-UA MCP server     (port 8002)
      <ServicePrefix> OpcuaSimulator  - OPC-UA simulator      (port 4841, fault API port 8092)

    NSSM must be on PATH (https://nssm.cc/download). Run as Administrator.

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
    endpoint (4841) stays on loopback.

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
    The service names' prefix. Default: "AVEVA Agent Recon".

.EXAMPLE
    # Edit the Configuration block below, then:
    .\install_services.ps1
    .\install_services.ps1 -BindHost <MES_IP> -SiteAddress <SITE_IP>
#>
param(
    [string]$BindHost = "",
    [string[]]$SiteAddress = @(),
    [switch]$AcceptOpenFirewall,
    [string]$ServicePrefix = "AVEVA Agent Recon"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# -- Configuration --------------------------------------------------------------

$Root            = $PSScriptRoot
$OpcuaPort       = "4841"
$PublishInterval = "2"
$FaultHttpPort   = "8092"
$McpPort         = "8002"

# -- End Configuration ----------------------------------------------------------

$McpName = "$ServicePrefix OpcuaMCP"
$SimName = "$ServicePrefix OpcuaSimulator"

function Get-ExistingBindHost([string]$ServiceName, [string]$ServicesKey = "HKLM:\SYSTEM\CurrentControlSet\Services") {
    <# The bind address an earlier install gave the service, or "" if none. #>
    $env = @((Get-ItemProperty -Path "$ServicesKey\$ServiceName\Parameters" -Name AppEnvironmentExtra -ErrorAction SilentlyContinue).AppEnvironmentExtra)
    foreach ($line in $env) {
        if ("$line" -match '^OPCUA_MCP_BIND_HOST=(.+)$') { return $Matches[1].Trim() }
    }
    ""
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

$LogDir = Join-Path $Root "logs"
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null

$exe = Join-Path $Root ".venv\Scripts\python.exe"

$Services = @(
    @{
        Name   = $McpName
        Args   = "server.py"
        Env    = "FASTMCP_PORT=$McpPort`nOPCUA_MCP_BIND_HOST=$BindHost"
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
