function New-ADLabOUStructure {
    <#
    .SYNOPSIS
        Creates the OU tree from config, parents first. Existing OUs are left alone (idempotent).

    .EXAMPLE
        New-ADLabOUStructure -OU $config.OUs -DomainDN (Get-ADDomain).DistinguishedName -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $OU,
        [Parameter(Mandatory)] [string] $DomainDN
    )
    foreach ($item in $OU) {
        $dn = ConvertTo-ADLabDistinguishedName -Path $item.Path -DomainDN $DomainDN
        $existing = Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$dn'"
        if ($existing) {
            Write-Verbose "OU exists: $dn"
            continue
        }
        $name = ($item.Path -split '/')[-1]
        $parentDN = $dn.Substring($dn.IndexOf(',') + 1)
        if ($PSCmdlet.ShouldProcess($dn, 'Create OU')) {
            New-ADOrganizationalUnit -Name $name -Path $parentDN -Description $item.Description -ProtectedFromAccidentalDeletion $true
        }
        New-ADLabChange -Area 'OU' -Action 'Created' -Target $dn
    }
}
