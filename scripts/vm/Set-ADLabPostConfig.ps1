<#
.SYNOPSIS
    Post-promotion configuration of the first domain controller.

.DESCRIPTION
    Runs on DC01 through Azure Run Command after the promotion restart. Idempotent.
    - waits until AD DS answers
    - forwards external DNS queries to the Azure resolver (168.63.129.16)
    - enables the AD Recycle Bin (needed for the recovery drills)
    - prints a short health summary
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 60)]
    [int] $TimeoutMinutes = 15
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Write-Step {
    param([string] $Message)
    Write-Output ('[{0:u}] {1}' -f (Get-Date), $Message)
}

# 1. Wait for AD DS (Active Directory Web Services starts a few minutes after boot).
$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
$domain = $null
while (-not $domain) {
    try {
        $domain = Get-ADDomain
    }
    catch {
        if ((Get-Date) -gt $deadline) {
            throw "AD DS did not answer within $TimeoutMinutes minutes: $($_.Exception.Message)"
        }
        Write-Step 'Waiting for AD DS...'
        Start-Sleep -Seconds 20
    }
}
Write-Step "Domain $($domain.DNSRoot) is up. PDC emulator: $($domain.PDCEmulator)."

# 2. DNS forwarder to the Azure-provided resolver.
$azureDns = '168.63.129.16'
$forwarders = @((Get-DnsServerForwarder).IPAddress | ForEach-Object -Process { $_.IPAddressToString })
if ($forwarders -notcontains $azureDns) {
    Write-Step "Setting DNS forwarder $azureDns."
    Set-DnsServerForwarder -IPAddress $azureDns -UseRootHint $true
}
else {
    Write-Step "DNS forwarder $azureDns already set."
}

# 3. AD Recycle Bin (cannot be turned off once enabled).
$recycleBin = Get-ADOptionalFeature -Filter "Name -eq 'Recycle Bin Feature'"
if ($recycleBin.EnabledScopes.Count -eq 0) {
    Write-Step 'Enabling AD Recycle Bin.'
    Enable-ADOptionalFeature -Identity $recycleBin -Scope ForestOrConfigurationSet -Target $domain.Forest -Confirm:$false
}
else {
    Write-Step 'AD Recycle Bin already enabled.'
}

# 4. Health summary for the run command output.
$forest = Get-ADForest
Write-Output "FOREST=$($forest.Name)"
Write-Output "FOREST_MODE=$($forest.ForestMode)"
Write-Output "DOMAIN_MODE=$($domain.DomainMode)"
Write-Output "FSMO_SCHEMA=$($forest.SchemaMaster)"
Write-Output "FSMO_PDC=$($domain.PDCEmulator)"
$srv = Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$($domain.DNSRoot)" -Type SRV -ErrorAction SilentlyContinue
Write-Output "DNS_SRV_RECORDS=$(@($srv | Where-Object -FilterScript { $_.Type -eq 'SRV' }).Count)"
Write-Output 'RESULT=PostConfigDone'
