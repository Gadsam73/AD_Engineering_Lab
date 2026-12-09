function Import-ADLabConfig {
    <#
    .SYNOPSIS
        Loads and validates the lab configuration from the config folder.

    .DESCRIPTION
        Reads ous.psd1, groups.psd1, admins.psd1, domain.psd1, gpos.psd1 and users.csv, checks
        that they reference each other correctly, and returns one object. Users from users.csv
        and admins from admins.psd1 are normalised to the same shape so Sync-ADLabUser treats
        them alike. Fails with every problem listed, not just the first.

    .EXAMPLE
        $config = Import-ADLabConfig -Path ./config
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path -Path $_ -PathType Container })]
        [string] $Path
    )

    $read = { param($Name) Import-PowerShellDataFile -Path (Join-Path -Path $Path -ChildPath $Name) }
    $ous = & $read 'ous.psd1'
    $groups = & $read 'groups.psd1'
    $admins = & $read 'admins.psd1'
    $domain = & $read 'domain.psd1'
    $gpos = & $read 'gpos.psd1'
    $userRows = @(Import-Csv -Path (Join-Path -Path $Path -ChildPath 'users.csv'))

    $problems = New-Object -TypeName System.Collections.Generic.List[string]
    $ouPaths = @($ous.OUs | ForEach-Object -Process { $_.Path })
    $groupNames = @($groups.Groups | ForEach-Object -Process { $_.Name })
    $builtInGroups = @('Domain Admins', 'Domain Users', 'Protected Users', 'Enterprise Admins', 'Schema Admins')
    $knownGroups = $groupNames + $builtInGroups

    # OUs: unique, parents first.
    $seen = @{}
    foreach ($ou in $ous.OUs) {
        if ($seen.ContainsKey($ou.Path)) { $problems.Add("OU '$($ou.Path)' is listed twice.") }
        $parent = ($ou.Path -split '/' | Select-Object -SkipLast 1) -join '/'
        if ($parent -and -not $seen.ContainsKey($parent)) {
            $problems.Add("OU '$($ou.Path)' comes before its parent '$parent'.")
        }
        $seen[$ou.Path] = $true
    }

    # Groups: unique names, valid OU, valid nesting.
    foreach ($group in $groups.Groups) {
        if (@($groupNames | Where-Object -FilterScript { $_ -eq $group.Name }).Count -gt 1) {
            $problems.Add("Group '$($group.Name)' is listed twice.")
        }
        if ($ouPaths -notcontains $group.Path) { $problems.Add("Group '$($group.Name)' uses unknown OU '$($group.Path)'.") }
        if (@('Global', 'DomainLocal', 'Universal') -notcontains $group.Scope) {
            $problems.Add("Group '$($group.Name)' has invalid scope '$($group.Scope)'.")
        }
        foreach ($parentGroup in $group.MemberOf) {
            if ($knownGroups -notcontains $parentGroup) { $problems.Add("Group '$($group.Name)' is MemberOf unknown group '$parentGroup'.") }
        }
    }

    # Users: normalise employees and admins to one shape.
    $users = New-Object -TypeName System.Collections.Generic.List[object]
    foreach ($row in $userRows) {
        $department = $row.Department
        $ouPath = "Corp/Users/$department"
        if ($ouPaths -notcontains $ouPath) { $problems.Add("User '$($row.SamAccountName)' has department '$department' with no OU '$ouPath'.") }
        if (-not $groups.DepartmentRoleGroups.ContainsKey($department)) { $problems.Add("Department '$department' has no role group in groups.psd1.") }
        if (@('Active', 'Leaver') -notcontains $row.Status) { $problems.Add("User '$($row.SamAccountName)' has invalid status '$($row.Status)'.") }
        $users.Add([pscustomobject]@{
                SamAccountName = $row.SamAccountName
                GivenName      = $row.GivenName
                Surname        = $row.Surname
                Title          = $row.Title
                Department     = $department
                Path           = $ouPath
                Groups         = @($groups.DepartmentRoleGroups[$department])
                Status         = $row.Status
                Sensitive      = $false
                Kind           = 'Employee'
            })
    }
    foreach ($admin in $admins.Admins) {
        $ouPath = "Admin/Tier$($admin.Tier)/Accounts"
        if ($ouPaths -notcontains $ouPath) { $problems.Add("Admin '$($admin.SamAccountName)' has tier $($admin.Tier) with no OU '$ouPath'.") }
        foreach ($g in $admin.Groups) {
            if ($knownGroups -notcontains $g) { $problems.Add("Admin '$($admin.SamAccountName)' uses unknown group '$g'.") }
        }
        $users.Add([pscustomobject]@{
                SamAccountName = $admin.SamAccountName
                GivenName      = $admin.GivenName
                Surname        = $admin.Surname
                Title          = "Tier $($admin.Tier) administrator"
                Department     = 'Admin'
                Path           = $ouPath
                Groups         = @($admin.Groups)
                Status         = 'Active'
                Sensitive      = [bool]$admin.Sensitive
                Kind           = "Tier$($admin.Tier)Admin"
            })
    }
    foreach ($user in $users) {
        if ($user.SamAccountName -notmatch '^[a-z0-9][a-z0-9.-]{0,19}$') {
            $problems.Add("SamAccountName '$($user.SamAccountName)' must be 1-20 lowercase letters, digits, dots or dashes.")
        }
    }
    $duplicates = $users | Group-Object -Property SamAccountName | Where-Object -FilterScript { $_.Count -gt 1 }
    foreach ($d in $duplicates) { $problems.Add("SamAccountName '$($d.Name)' is used $($d.Count) times.") }

    # Domain settings and GPOs.
    if ($ouPaths -notcontains $domain.ComputersContainer) { $problems.Add("ComputersContainer '$($domain.ComputersContainer)' is not an OU in ous.psd1.") }
    foreach ($pso in $domain.PasswordPolicies) {
        foreach ($g in $pso.AppliesTo) {
            if ($knownGroups -notcontains $g) { $problems.Add("Password policy '$($pso.Name)' applies to unknown group '$g'.") }
        }
    }
    foreach ($delegation in $domain.Delegations) {
        if ($groupNames -notcontains $delegation.Group) { $problems.Add("Delegation to unknown group '$($delegation.Group)'.") }
        if ($ouPaths -notcontains $delegation.Path) { $problems.Add("Delegation on unknown OU '$($delegation.Path)'.") }
    }
    $linkTargets = $ouPaths + 'Domain Controllers'
    foreach ($gpo in $gpos.Gpos) {
        foreach ($link in $gpo.Links) {
            if ($linkTargets -notcontains $link) { $problems.Add("GPO '$($gpo.Name)' links to unknown OU '$link'.") }
        }
        foreach ($setting in $gpo.Settings) {
            if ($setting.Key -notmatch '^HK(LM|CU)\\') { $problems.Add("GPO '$($gpo.Name)' has a key outside HKLM/HKCU: '$($setting.Key)'.") }
        }
        if ($gpo['UserRights']) {
            foreach ($right in $gpo['UserRights'].Keys) {
                if ($right -notmatch '^Se[A-Za-z]+(Right|Privilege)$') { $problems.Add("GPO '$($gpo.Name)' has an unknown user right '$right'.") }
                foreach ($g in $gpo['UserRights'][$right]) {
                    if ($knownGroups -notcontains $g) { $problems.Add("GPO '$($gpo.Name)' grants $right to unknown group '$g'.") }
                }
            }
        }
        if ($gpo['AuditPolicy']) {
            $subcategories = Get-ADLabAuditSubcategory
            foreach ($name in $gpo['AuditPolicy'].Keys) {
                if (-not $subcategories.ContainsKey($name)) { $problems.Add("GPO '$($gpo.Name)' has unknown audit subcategory '$name'.") }
                if (@('Success', 'Failure', 'SuccessAndFailure', 'None') -notcontains $gpo['AuditPolicy'][$name]) {
                    $problems.Add("GPO '$($gpo.Name)' audit '$name' must be Success, Failure, SuccessAndFailure or None.")
                }
            }
        }
    }

    # Phase 6 hardening settings (all optional).
    if ($null -ne $domain['MachineAccountQuota'] -and ($domain['MachineAccountQuota'] -lt 0 -or $domain['MachineAccountQuota'] -gt 10)) {
        $problems.Add("MachineAccountQuota must be between 0 and 10.")
    }
    $laps = if ($domain['Laps']) { $domain['Laps'] } else { @{ Enabled = $false; Scopes = @() } }
    foreach ($scope in $laps.Scopes) {
        if ($ouPaths -notcontains $scope.Path) { $problems.Add("LAPS scope uses unknown OU '$($scope.Path)'.") }
        foreach ($g in $scope.Readers) {
            if ($knownGroups -notcontains $g) { $problems.Add("LAPS scope '$($scope.Path)' has unknown reader group '$g'.") }
        }
    }

    if ($problems.Count -gt 0) {
        throw "Configuration in '$Path' has $($problems.Count) problem(s):`n - " + ($problems -join "`n - ")
    }

    [pscustomobject]@{
        PSTypeName               = 'ADLab.Config'
        OUs                      = @($ous.OUs)
        Groups                   = @($groups.Groups)
        Users                    = $users.ToArray()
        ManagedGroups            = $groupNames + @('Protected Users')
        ComputersContainer       = $domain.ComputersContainer
        PasswordPolicies         = @($domain.PasswordPolicies)
        Delegations              = @($domain.Delegations)
        Gpos                     = @($gpos.Gpos)
        MachineAccountQuota      = $domain['MachineAccountQuota']
        KrbtgtMaxPasswordAgeDays = if ($domain['KrbtgtMaxPasswordAgeDays']) { [int]$domain['KrbtgtMaxPasswordAgeDays'] } else { 180 }
        Laps                     = [pscustomobject]@{ Enabled = [bool]$laps.Enabled; Scopes = @($laps.Scopes) }
    }
}
