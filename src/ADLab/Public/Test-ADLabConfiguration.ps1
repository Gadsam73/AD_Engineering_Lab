function Test-ADLabConfiguration {
    <#
    .SYNOPSIS
        Compares the live directory with the config and returns one finding per difference.

    .DESCRIPTION
        No output means no drift. Run it nightly or before a change to see what someone changed
        by hand. It never modifies anything.

    .EXAMPLE
        Test-ADLabConfiguration -Config (Import-ADLabConfig ./config) | Format-Table
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [pscustomobject] $Config
    )
    $domain = Get-ADDomain
    $domainDN = $domain.DistinguishedName
    $leaverDN = ConvertTo-ADLabDistinguishedName -Path 'Quarantine/DisabledUsers' -DomainDN $domainDN

    foreach ($ou in $Config.OUs) {
        $dn = ConvertTo-ADLabDistinguishedName -Path $ou.Path -DomainDN $domainDN
        if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$dn'")) {
            New-ADLabFinding -Area 'OU' -Item $ou.Path -Issue 'missing'
        }
    }

    foreach ($group in $Config.Groups) {
        $live = Get-ADGroup -Filter "SamAccountName -eq '$($group.Name)'" -Properties MemberOf
        if (-not $live) {
            New-ADLabFinding -Area 'Group' -Item $group.Name -Issue 'missing'
            continue
        }
        if ("$($live.GroupScope)" -ne $group.Scope) {
            New-ADLabFinding -Area 'Group' -Item $group.Name -Issue "scope is $($live.GroupScope), expected $($group.Scope)"
        }
        $liveParents = @($live.MemberOf | ForEach-Object -Process { ($_ -split ',')[0] -replace '^CN=' })
        foreach ($parent in $group.MemberOf) {
            if ($liveParents -notcontains $parent) { New-ADLabFinding -Area 'Group' -Item $group.Name -Issue "not a member of $parent" }
        }
        foreach ($parent in $liveParents) {
            if ($group.MemberOf -notcontains $parent) { New-ADLabFinding -Area 'Group' -Item $group.Name -Issue "unexpected member of $parent" }
        }
    }

    foreach ($user in $Config.Users) {
        $live = Get-ADUser -Filter "SamAccountName -eq '$($user.SamAccountName)'" -Properties MemberOf, Enabled, AccountNotDelegated
        $isLeaver = $user.Status -eq 'Leaver'
        if (-not $live) {
            if (-not $isLeaver) { New-ADLabFinding -Area 'User' -Item $user.SamAccountName -Issue 'missing' }
            continue
        }
        $expectedOU = if ($isLeaver) { $leaverDN } else { ConvertTo-ADLabDistinguishedName -Path $user.Path -DomainDN $domainDN }
        $liveOU = $live.DistinguishedName.Substring($live.DistinguishedName.IndexOf(',') + 1)
        if ($liveOU -ne $expectedOU) { New-ADLabFinding -Area 'User' -Item $user.SamAccountName -Issue "in $liveOU, expected $expectedOU" }
        if ($live.Enabled -eq $isLeaver) {
            New-ADLabFinding -Area 'User' -Item $user.SamAccountName -Issue ("enabled is {0}, expected {1}" -f $live.Enabled, (-not $isLeaver))
        }
        if ($user.Sensitive -and -not $live.AccountNotDelegated) {
            New-ADLabFinding -Area 'User' -Item $user.SamAccountName -Issue 'not marked sensitive and cannot be delegated'
        }
        $liveGroups = @($live.MemberOf | ForEach-Object -Process { ($_ -split ',')[0] -replace '^CN=' } |
                Where-Object -FilterScript { $Config.ManagedGroups -contains $_ })
        $wanted = if ($isLeaver) { @() } else { @($user.Groups) }
        foreach ($g in $wanted) {
            if ($liveGroups -notcontains $g) { New-ADLabFinding -Area 'User' -Item $user.SamAccountName -Issue "not a member of $g" }
        }
        foreach ($g in $liveGroups) {
            if ($wanted -notcontains $g) { New-ADLabFinding -Area 'User' -Item $user.SamAccountName -Issue "unexpected member of $g" }
        }
    }

    foreach ($pso in $Config.PasswordPolicies) {
        $live = Get-ADFineGrainedPasswordPolicy -Filter "Name -eq '$($pso.Name)'"
        if (-not $live) {
            New-ADLabFinding -Area 'PasswordPolicy' -Item $pso.Name -Issue 'missing'
            continue
        }
        if ($live.MinPasswordLength -ne $pso.MinPasswordLength) {
            New-ADLabFinding -Area 'PasswordPolicy' -Item $pso.Name -Issue "MinPasswordLength is $($live.MinPasswordLength), expected $($pso.MinPasswordLength)"
        }
    }

    $computersDN = ConvertTo-ADLabDistinguishedName -Path $Config.ComputersContainer -DomainDN $domainDN
    if ($domain.ComputersContainer -ne $computersDN) {
        New-ADLabFinding -Area 'Domain' -Item 'ComputersContainer' -Issue "is $($domain.ComputersContainer), expected $computersDN"
    }

    foreach ($gpo in $Config.Gpos) {
        if (-not (Get-ADLabGpo -Name $gpo.Name)) {
            New-ADLabFinding -Area 'GPO' -Item $gpo.Name -Issue 'missing'
            continue
        }
        foreach ($setting in $gpo.Settings) {
            $live = Get-GPRegistryValue -Name $gpo.Name -Key $setting.Key -ValueName $setting.ValueName -ErrorAction SilentlyContinue
            if (-not $live -or "$($live.Value)" -ne "$($setting.Value)") {
                New-ADLabFinding -Area 'GPO' -Item $gpo.Name -Issue "$($setting.ValueName) is not $($setting.Value)"
            }
        }
        foreach ($link in $gpo.Links) {
            $targetDN = ConvertTo-ADLabDistinguishedName -Path $link -DomainDN $domainDN
            try {
                $links = @((Get-GPInheritance -Target $targetDN).GpoLinks | Where-Object -FilterScript { $_.DisplayName -eq $gpo.Name })
            }
            catch {
                New-ADLabFinding -Area 'GPO' -Item $gpo.Name -Issue "links on $link cannot be read: $($_.Exception.Message)"
                continue
            }
            if ($links.Count -eq 0) { New-ADLabFinding -Area 'GPO' -Item $gpo.Name -Issue "not linked to $link" }
            elseif (-not $links[0].Enabled) { New-ADLabFinding -Area 'GPO' -Item $gpo.Name -Issue "link to $link is disabled" }
        }
        if ($gpo['UserRights'] -or $gpo['AuditPolicy']) {
            $live = Get-ADLabGpo -Name $gpo.Name
            $root = Get-ADLabGpoSysvolPath -DnsRoot $domain.DNSRoot -GpoId $live.Id
            $fileParams = @{ GpoRoot = $root }
            if ($gpo['UserRights']) { $fileParams.UserRights = $gpo['UserRights'] }
            if ($gpo['AuditPolicy']) { $fileParams.AuditPolicy = $gpo['AuditPolicy'] }
            try {
                $expectedFiles = @(Get-ADLabGpoSecurityFile @fileParams)
            }
            catch {
                New-ADLabFinding -Area 'GPO' -Item $gpo.Name -Issue "security settings cannot be checked: $($_.Exception.Message)"
                continue
            }
            foreach ($file in $expectedFiles) {
                $leaf = Split-Path -Path $file.Path -Leaf
                if (-not (Test-Path -LiteralPath $file.Path)) {
                    New-ADLabFinding -Area 'GPO' -Item $gpo.Name -Issue "$leaf is missing"
                }
                elseif ([System.IO.File]::ReadAllText($file.Path) -ne $file.Content) {
                    New-ADLabFinding -Area 'GPO' -Item $gpo.Name -Issue "$leaf differs from config"
                }
            }
        }
    }

    if ($null -ne $Config.MachineAccountQuota) {
        $quota = (Get-ADObject -Identity $domainDN -Properties 'ms-DS-MachineAccountQuota').'ms-DS-MachineAccountQuota'
        if ($quota -ne $Config.MachineAccountQuota) {
            New-ADLabFinding -Area 'Domain' -Item 'MachineAccountQuota' -Issue "is $quota, expected $($Config.MachineAccountQuota)"
        }
    }
}
