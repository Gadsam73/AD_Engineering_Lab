function Invoke-ADLabConfiguration {
    <#
    .SYNOPSIS
        Applies the whole directory configuration in dependency order, then checks for drift.

    .DESCRIPTION
        Order: OUs -> groups and nesting -> users (joiner/mover/leaver) -> computers container
        -> password policies -> delegations -> GPO baseline (registry, user rights, audit)
        -> domain hardening -> Windows LAPS -> drift check.
        Run with -WhatIf to see every change without making it. Returns an object with the
        changes made and any drift left afterwards.

    .EXAMPLE
        Invoke-ADLabConfiguration -ConfigPath C:\ADLab\config -WhatIf
    #>
    # -WhatIf and -Confirm flow down to the functions called below, which each call ShouldProcess.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'ShouldProcess is called by every function this orchestrates.')]
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $ConfigPath,

        # Needed for the Windows LAPS schema update when running as SYSTEM (Run Command).
        [pscredential] $Credential
    )
    foreach ($module in 'ActiveDirectory', 'GroupPolicy') {
        Import-Module -Name $module -ErrorAction Stop -Verbose:$false
    }
    $config = Import-ADLabConfig -Path $ConfigPath
    $domain = Get-ADDomain
    $dn = $domain.DistinguishedName

    $changes = @(
        New-ADLabOUStructure -OU $config.OUs -DomainDN $dn
        New-ADLabGroup -Group $config.Groups -DomainDN $dn
        Sync-ADLabUser -User $config.Users -ManagedGroup $config.ManagedGroups -DomainDN $dn -DnsRoot $domain.DNSRoot
        Set-ADLabComputersContainer -Path $config.ComputersContainer -DomainDN $dn
        Set-ADLabPasswordPolicy -Policy $config.PasswordPolicies
        Set-ADLabDelegation -Delegation $config.Delegations -DomainDN $dn
        Set-ADLabGpoBaseline -Gpo $config.Gpos -DomainDN $dn -DnsRoot $domain.DNSRoot
        Set-ADLabDomainHardening -DomainDN $dn -MachineAccountQuota $config.MachineAccountQuota
        if ($config.Laps.Enabled) { Enable-ADLabWindowsLaps -Scope $config.Laps.Scopes -DomainDN $dn -Credential $Credential }
    )

    # Under -WhatIf nothing changed, so drift would only repeat the plan.
    $drift = if ($WhatIfPreference) { @() } else { @(Test-ADLabConfiguration -Config $config) }

    [pscustomobject]@{
        PSTypeName = 'ADLab.RunResult'
        Domain     = $domain.DNSRoot
        WhatIf     = [bool]$WhatIfPreference
        Changes    = $changes
        Drift      = $drift
    }
}
