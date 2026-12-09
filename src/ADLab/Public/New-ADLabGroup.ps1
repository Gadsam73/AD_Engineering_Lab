function New-ADLabGroup {
    <#
    .SYNOPSIS
        Creates security groups and enforces the nesting from config (AGDLP).

    .DESCRIPTION
        Pass 1 creates missing groups. Pass 2 adds each group to the groups listed in its MemberOf.
        Nesting that is not in config is reported by Test-ADLabConfiguration, not removed here,
        so a manual emergency change is never silently undone.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Group,
        [Parameter(Mandatory)] [string] $DomainDN
    )
    foreach ($item in $Group) {
        $existing = Get-ADGroup -Filter "SamAccountName -eq '$($item.Name)'"
        if ($existing) {
            Write-Verbose "Group exists: $($item.Name)"
            continue
        }
        $path = ConvertTo-ADLabDistinguishedName -Path $item.Path -DomainDN $DomainDN
        if ($PSCmdlet.ShouldProcess($item.Name, "Create $($item.Scope) security group in $path")) {
            New-ADGroup -Name $item.Name -SamAccountName $item.Name -GroupScope $item.Scope -GroupCategory Security `
                -Path $path -Description $item.Description
        }
        New-ADLabChange -Area 'Group' -Action 'Created' -Target $item.Name -Detail $item.Scope
    }

    foreach ($item in $Group) {
        foreach ($parentName in $item.MemberOf) {
            # Look the parent up with -Filter: -Identity throws a terminating error for a group that
            # does not exist yet (a fresh domain under -WhatIf), whatever -ErrorAction says.
            $members = @()
            if (Get-ADGroup -Filter "SamAccountName -eq '$parentName'") {
                $members = @(Get-ADGroupMember -Identity $parentName | ForEach-Object -Process { $_.SamAccountName })
            }
            if ($members -contains $item.Name) { continue }
            if ($PSCmdlet.ShouldProcess($parentName, "Add member $($item.Name)")) {
                Add-ADGroupMember -Identity $parentName -Members $item.Name
            }
            New-ADLabChange -Area 'Group' -Action 'Nested' -Target $item.Name -Detail "member of $parentName"
        }
    }
}
