function Sync-ADLabUser {
    <#
    .SYNOPSIS
        Applies the joiner, mover and leaver lifecycle to user accounts from config.

    .DESCRIPTION
        Joiner : the account is missing -> created in its OU with a random password it must change.
        Mover  : the account sits in another OU or managed groups -> moved, groups corrected.
        Leaver : Status = Leaver -> disabled, moved to Quarantine/DisabledUsers, removed from every
                 managed group, leave date written to the description.
        Only groups listed in config (ManagedGroups) are ever removed, so access granted outside
        this tool is reported by Test-ADLabConfiguration instead of being silently deleted.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $User,
        [Parameter(Mandatory)] [string[]] $ManagedGroup,
        [Parameter(Mandatory)] [string] $DomainDN,
        [Parameter(Mandatory)] [string] $DnsRoot,
        [string] $LeaverPath = 'Quarantine/DisabledUsers'
    )
    $leaverDN = ConvertTo-ADLabDistinguishedName -Path $LeaverPath -DomainDN $DomainDN

    foreach ($item in $User) {
        $isLeaver = $item.Status -eq 'Leaver'
        $targetOU = if ($isLeaver) { $leaverDN } else { ConvertTo-ADLabDistinguishedName -Path $item.Path -DomainDN $DomainDN }
        $wantedGroups = if ($isLeaver) { @() } else { @($item.Groups) }
        $account = Get-ADUser -Filter "SamAccountName -eq '$($item.SamAccountName)'" -Properties MemberOf, Enabled, Description

        # Joiner
        if (-not $account) {
            if ($isLeaver) {
                Write-Verbose "Leaver $($item.SamAccountName) does not exist; nothing to do."
                continue
            }
            $newUser = @{
                Name                  = "$($item.GivenName) $($item.Surname) ($($item.SamAccountName))"
                SamAccountName        = $item.SamAccountName
                UserPrincipalName     = "$($item.SamAccountName)@$DnsRoot"
                GivenName             = $item.GivenName
                Surname               = $item.Surname
                DisplayName           = "$($item.GivenName) $($item.Surname)"
                Title                 = $item.Title
                Department            = $item.Department
                Path                  = $targetOU
                AccountPassword       = New-ADLabRandomPassword
                ChangePasswordAtLogon = $true
                Enabled               = $true
                AccountNotDelegated   = [bool]$item.Sensitive
            }
            if ($PSCmdlet.ShouldProcess($item.SamAccountName, "Create user in $targetOU")) {
                New-ADUser @newUser
            }
            New-ADLabChange -Area 'User' -Action 'Joiner' -Target $item.SamAccountName -Detail $targetOU
            foreach ($groupName in $wantedGroups) {
                if ($PSCmdlet.ShouldProcess($groupName, "Add member $($item.SamAccountName)")) {
                    Add-ADGroupMember -Identity $groupName -Members $item.SamAccountName
                }
                New-ADLabChange -Area 'User' -Action 'GroupAdded' -Target $item.SamAccountName -Detail $groupName
            }
            continue
        }

        # Mover / leaver: OU
        $currentOU = $account.DistinguishedName.Substring($account.DistinguishedName.IndexOf(',') + 1)
        if ($currentOU -ne $targetOU) {
            if ($PSCmdlet.ShouldProcess($item.SamAccountName, "Move to $targetOU")) {
                Move-ADObject -Identity $account.DistinguishedName -TargetPath $targetOU
            }
            $action = if ($isLeaver) { 'Leaver' } else { 'Mover' }
            New-ADLabChange -Area 'User' -Action $action -Target $item.SamAccountName -Detail "moved to $targetOU"
        }

        # Mover / leaver: managed group memberships
        $currentGroups = @($account.MemberOf | ForEach-Object -Process { ($_ -split ',')[0] -replace '^CN=' })
        foreach ($groupName in $wantedGroups) {
            if ($currentGroups -contains $groupName) { continue }
            if ($PSCmdlet.ShouldProcess($groupName, "Add member $($item.SamAccountName)")) {
                Add-ADGroupMember -Identity $groupName -Members $item.SamAccountName
            }
            New-ADLabChange -Area 'User' -Action 'GroupAdded' -Target $item.SamAccountName -Detail $groupName
        }
        foreach ($groupName in $currentGroups) {
            if ($ManagedGroup -notcontains $groupName -or $wantedGroups -contains $groupName) { continue }
            if ($PSCmdlet.ShouldProcess($groupName, "Remove member $($item.SamAccountName)")) {
                Remove-ADGroupMember -Identity $groupName -Members $item.SamAccountName -Confirm:$false
            }
            New-ADLabChange -Area 'User' -Action 'GroupRemoved' -Target $item.SamAccountName -Detail $groupName
        }

        # Leaver: disable
        if ($isLeaver -and $account.Enabled) {
            if ($PSCmdlet.ShouldProcess($item.SamAccountName, 'Disable leaver')) {
                # By name, not DN: the account may have just been moved.
                Disable-ADAccount -Identity $account.SamAccountName
                Set-ADUser -Identity $account.SamAccountName -Description ("Leaver, disabled {0:yyyy-MM-dd} by ADLab" -f (Get-Date))
            }
            New-ADLabChange -Area 'User' -Action 'Leaver' -Target $item.SamAccountName -Detail 'disabled'
        }
    }
}
