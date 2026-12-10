#Requires -RunAsAdministrator
param([string]$ServicePrefix = $(if ($env:AGENT_RECON_SERVICE_PREFIX) { $env:AGENT_RECON_SERVICE_PREFIX } else { "AVEVA Agent Recon" }))
foreach ($name in @("$ServicePrefix OpcuaMCP", "$ServicePrefix OpcuaSimulator")) {
    $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
    if (-not $svc) { Write-Host "$name not installed, skipping"; continue }
    if ($svc.Status -eq "Running") { nssm stop $name confirm }
    nssm remove $name confirm
    Write-Host "$name removed."
}

# Firewall rules a remote install created (#13).
. (Join-Path $PSScriptRoot "scripts\Firewall.ps1")
Remove-SiteFirewallRules (Get-SiteFirewallGroup $ServicePrefix)
