# Firewall helpers for a remote bind (#13), dot-sourced by install_services.ps1
# and uninstall_services.ps1.
#
# With -BindHost set to this machine's address, the MCP server and the
# simulator's fault API listen on the network and have no auth of their own.
# Windows Firewall is the only thing that limits who reaches them, so the
# install refuses unless it is actually on (-AcceptOpenFirewall only warns, for
# a network guarded by another firewall), and it creates the rules that let
# only the site's machine in.
#
# The same helper as graccess-mcp's scripts/Firewall.ps1 (graccess-mcp#170),
# copied because opcua-mcp installs on its own. Keep the copies in step until
# they share one home (smslavin/graccess-mcp#186).
#
# The Test-/Get- functions take their data as parameters so they can be
# checked without touching the real firewall.

# Rules this repo creates carry this group, so uninstall finds them all.
function Get-SiteFirewallGroup([string]$ServicePrefix) { "$ServicePrefix opcua-mcp" }

function ConvertTo-SiteAddresses([string[]]$SiteAddress) {
    <# The site machine's addresses, checked: single IPv4 or IPv6 addresses only. #>
    $out = @()
    foreach ($a in @($SiteAddress | ForEach-Object { "$_".Split(",") } | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        $ip = $null
        if (-not [System.Net.IPAddress]::TryParse($a, [ref]$ip) -or $a.Contains("/")) {
            throw "-SiteAddress '$a': give the site machine's IP address (no names, ranges or subnets)."
        }
        if ($ip.Equals([System.Net.IPAddress]::Any) -or $ip.Equals([System.Net.IPAddress]::IPv6Any) -or
                $ip.Equals([System.Net.IPAddress]::Broadcast)) {
            throw "-SiteAddress '$a' would allow every machine: give the site machine's own address."
        }
        $out += $ip.ToString()
    }
    if ($out.Count -eq 0) {
        throw "-BindHost puts servers with no auth of their own on the network, so -SiteAddress <site machine's IP> is required: only that machine is let in."
    }
    $out
}

function Get-OpenFirewallProfiles($Profiles, $Connections) {
    <#
    The firewall profiles in use here that wouldn't block other machines: off,
    or allowing inbound traffic by default. Profiles are Get-NetFirewallProfile
    -PolicyStore ActiveStore (effective settings); Connections are
    Get-NetConnectionProfile. With no connection profiles, every profile counts.
    #>
    $inUse = @($Connections | ForEach-Object {
        switch ("$($_.NetworkCategory)") { "DomainAuthenticated" { "Domain" } "Private" { "Private" } "Public" { "Public" } }
    } | Select-Object -Unique)
    if ($inUse.Count -eq 0) { $inUse = @("Domain", "Private", "Public") }
    @($Profiles | Where-Object { "$($_.Name)" -in $inUse } | Where-Object {
        "$($_.Enabled)" -ne "True" -or "$($_.DefaultInboundAction)" -eq "Allow"
    } | ForEach-Object {
        $why = if ("$($_.Enabled)" -ne "True") { "off" } else { "allows inbound by default" }
        "$($_.Name) ($why)"
    })
}

function Assert-FirewallBlocksByDefault([switch]$AcceptOpen, $Profiles, $Connections) {
    <#
    Stop the install unless every firewall profile this machine's networks use
    is on and blocks by default. -AcceptOpen (the installer's
    -AcceptOpenFirewall) only warns: for a machine whose network firewall,
    not Windows Firewall, keeps other machines out. The rules are still
    created, so they take effect if Windows Firewall is turned on later.
    Profiles and Connections default to this machine's; the tests pass their own.
    #>
    if (-not $PSBoundParameters.ContainsKey('Profiles')) { $Profiles = Get-NetFirewallProfile -PolicyStore ActiveStore }
    if (-not $PSBoundParameters.ContainsKey('Connections')) { $Connections = Get-NetConnectionProfile -ErrorAction SilentlyContinue }
    # @(): with no open profile the function returns nothing, and with one a
    # bare string; under StrictMode .Count fails on both, which stopped every
    # remote install on a machine whose firewall was right (mes-mcp#181).
    $open = @(Get-OpenFirewallProfiles $Profiles $Connections)
    if ($open.Count -eq 0) { return }
    if ($AcceptOpen) {
        Write-Warning ("-AcceptOpenFirewall: Windows Firewall doesn't limit who reaches these servers, which have no auth of their own " +
                       "(profiles in use: $($open -join ', ')). Every machine that can route to this one can call them until it does.")
        return
    }
    throw ("-BindHost: Windows Firewall wouldn't limit who reaches these servers, which have no auth of their own. " +
           "Profiles in use: $($open -join ', '). Turn them on with inbound blocked by default " +
           "(Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled True -DefaultInboundAction Block), " +
           "or check with whoever manages this machine's firewall policy, then run this again. " +
           "If a network firewall already admits only the site's machine, -AcceptOpenFirewall installs anyway.")
}

function Set-SiteFirewallRules([string]$Group, $Rules, [string[]]$SiteAddress) {
    <#
    One inbound allow rule per port, from the site's addresses only. Rules is
    an ordered dictionary of display name -> port. Earlier rules in the group
    are replaced, so a re-run with another address or port leaves nothing stale.
    #>
    Get-NetFirewallRule -Group $Group -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    foreach ($name in $Rules.Keys) {
        New-NetFirewallRule -DisplayName $name -Group $Group -Direction Inbound -Protocol TCP -LocalPort $Rules[$name] `
            -RemoteAddress $SiteAddress -Action Allow -Profile Any | Out-Null
        Write-Host "  Firewall: $name (TCP $($Rules[$name])) from $($SiteAddress -join ', ')"
    }
}

function Remove-SiteFirewallRules([string]$Group) {
    $rules = @(Get-NetFirewallRule -Group $Group -ErrorAction SilentlyContinue)
    if ($rules.Count -gt 0) {
        $rules | Remove-NetFirewallRule
        Write-Host "Removed $($rules.Count) firewall rule(s) in group '$Group'"
    }
}
