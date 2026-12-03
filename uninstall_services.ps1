#Requires -RunAsAdministrator
param([string]$ServicePrefix = "AVEVA Agent Recon")
foreach ($name in @("$ServicePrefix OpcuaMCP", "$ServicePrefix OpcuaSimulator")) {
    $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
    if (-not $svc) { Write-Host "$name not installed, skipping"; continue }
    if ($svc.Status -eq "Running") { nssm stop $name confirm }
    nssm remove $name confirm
    Write-Host "$name removed."
}
