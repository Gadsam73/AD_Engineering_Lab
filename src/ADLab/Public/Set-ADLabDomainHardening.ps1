function Set-ADLabDomainHardening {
    <#
    .SYNOPSIS
        Applies domain-wide hardening settings from config.

    .DESCRIPTION
        MachineAccountQuota: by default any user can join 10 computers to the domain, which
        attackers abuse (for example in resource-based constrained delegation attacks). The lab
        sets it to 0 so only delegated admins create computer accounts.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $DomainDN,
        [Nullable[int]] $MachineAccountQuota
    )
    if ($null -ne $MachineAccountQuota) {
        $current = (Get-ADObject -Identity $DomainDN -Properties 'ms-DS-MachineAccountQuota').'ms-DS-MachineAccountQuota'
        if ($current -ne $MachineAccountQuota) {
            if ($PSCmdlet.ShouldProcess($DomainDN, "Set ms-DS-MachineAccountQuota to $MachineAccountQuota")) {
                Set-ADObject -Identity $DomainDN -Replace @{ 'ms-DS-MachineAccountQuota' = $MachineAccountQuota }
            }
            New-ADLabChange -Area 'Domain' -Action 'Hardened' -Target 'ms-DS-MachineAccountQuota' -Detail "$current -> $MachineAccountQuota"
        }
    }
}
