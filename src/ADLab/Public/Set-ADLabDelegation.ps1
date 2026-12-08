function Set-ADLabDelegation {
    <#
    .SYNOPSIS
        Grants narrowly scoped rights on an OU to a group (least privilege delegation).

    .DESCRIPTION
        Supported rights:
          ResetPasswordAndUnlock  Reset Password extended right, plus write pwdLastSet and
                                  lockoutTime, on user objects below the OU. This is what a
                                  helpdesk needs, instead of Account Operators membership.
        Idempotent: existing access rules are detected by SID, right and object type.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Delegation,
        [Parameter(Mandatory)] [string] $DomainDN
    )
    # Schema GUIDs (identical in every forest).
    $userClass = [guid]'bf967aba-0de6-11d0-a285-00aa003049e2'
    $resetPassword = [guid]'00299570-246d-11d0-a768-00aa006e0529'
    $pwdLastSet = [guid]'bf967a0a-0de6-11d0-a285-00aa003049e2'
    $lockoutTime = [guid]'28630ebf-41d5-11d1-a9c1-0000f80367c1'
    $inherit = [System.DirectoryServices.ActiveDirectorySecurityInheritance]::Descendents

    foreach ($item in $Delegation) {
        if ($item.Right -ne 'ResetPasswordAndUnlock') {
            throw "Unsupported delegation right '$($item.Right)'."
        }
        $ouDN = ConvertTo-ADLabDistinguishedName -Path $item.Path -DomainDN $DomainDN
        $group = Get-ADGroup -Filter "SamAccountName -eq '$($item.Group)'"
        if (-not $group) {
            # Under -WhatIf on a fresh domain the group is only planned, not created yet.
            if ($WhatIfPreference) {
                New-ADLabChange -Area 'Delegation' -Action 'Granted' -Target $ouDN -Detail "$($item.Right) to $($item.Group) (after group is created)"
                continue
            }
            throw "Delegation group '$($item.Group)' does not exist."
        }
        $sid = $group.SID
        $wanted = @(
            New-Object -TypeName System.DirectoryServices.ActiveDirectoryAccessRule -ArgumentList $sid, 'ExtendedRight', 'Allow', $resetPassword, $inherit, $userClass
            New-Object -TypeName System.DirectoryServices.ActiveDirectoryAccessRule -ArgumentList $sid, 'ReadProperty, WriteProperty', 'Allow', $pwdLastSet, $inherit, $userClass
            New-Object -TypeName System.DirectoryServices.ActiveDirectoryAccessRule -ArgumentList $sid, 'ReadProperty, WriteProperty', 'Allow', $lockoutTime, $inherit, $userClass
        )
        $acl = Get-Acl -Path "AD:\$ouDN"
        # Ask for rules with SIDs directly, so unresolvable (orphaned) entries cannot break the check.
        $present = @($acl.GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier]) |
                Where-Object -FilterScript { $_.IdentityReference -eq $sid })
        $missing = @($wanted | Where-Object -FilterScript {
                $rule = $_
                -not ($present | Where-Object -FilterScript {
                        $_.ObjectType -eq $rule.ObjectType -and
                        $_.InheritedObjectType -eq $rule.InheritedObjectType -and
                        ($_.ActiveDirectoryRights -band $rule.ActiveDirectoryRights) -eq $rule.ActiveDirectoryRights
                    })
            })
        if ($missing.Count -eq 0) {
            Write-Verbose "Delegation present: $($item.Group) $($item.Right) on $ouDN"
            continue
        }
        if ($PSCmdlet.ShouldProcess($ouDN, "Delegate $($item.Right) to $($item.Group)")) {
            foreach ($rule in $missing) { $acl.AddAccessRule($rule) }
            Set-Acl -Path "AD:\$ouDN" -AclObject $acl
        }
        New-ADLabChange -Area 'Delegation' -Action 'Granted' -Target $ouDN -Detail "$($item.Right) to $($item.Group)"
    }
}
