# Validates the real config/ files and the validator itself. No Active Directory needed.

BeforeAll {
    $repoRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/ADLab/ADLab.psd1') -Force
    $script:configPath = Join-Path -Path $repoRoot -ChildPath 'config'
    $script:config = Import-ADLabConfig -Path $configPath
}

Describe 'config/' {
    It 'loads without validation errors' {
        $config | Should -Not -BeNullOrEmpty
    }

    It 'has the three admin tiers' {
        foreach ($tier in 0, 1, 2) {
            $config.OUs.Path | Should -Contain "Admin/Tier$tier/Accounts"
        }
    }

    It 'keeps role groups Global and resource groups Domain Local (AGDLP)' {
        $config.Groups | Where-Object -FilterScript { $_.Name -like 'GG-*' } | ForEach-Object -Process { $_.Scope | Should -Be 'Global' }
        $config.Groups | Where-Object -FilterScript { $_.Name -like 'DL-*' } | ForEach-Object -Process { $_.Scope | Should -Be 'DomainLocal' }
    }

    It 'only nests role groups into resource groups (no DL in GG)' {
        foreach ($group in ($config.Groups | Where-Object -FilterScript { $_.Name -like 'DL-*' })) {
            $group.MemberOf | Should -BeNullOrEmpty
        }
    }

    It 'puts every Tier 0 admin in Protected Users and marks them sensitive' {
        $tier0 = @($config.Users | Where-Object -FilterScript { $_.Kind -eq 'Tier0Admin' })
        $tier0.Count | Should -BeGreaterThan 0
        foreach ($admin in $tier0) {
            $admin.Groups | Should -Contain 'Protected Users'
            $admin.Sensitive | Should -BeTrue
        }
    }

    It 'gives Tier 0 admins a stricter password policy than users' {
        $t0 = $config.PasswordPolicies | Where-Object -FilterScript { $_.AppliesTo -contains 'GG-T0-Admins' }
        $users = $config.PasswordPolicies | Where-Object -FilterScript { $_.AppliesTo -contains 'Domain Users' }
        $t0.MinPasswordLength | Should -BeGreaterThan $users.MinPasswordLength
        $t0.Precedence | Should -BeLessThan $users.Precedence
    }

    It 'has at least one leaver to exercise the lifecycle' {
        @($config.Users | Where-Object -FilterScript { $_.Status -eq 'Leaver' }).Count | Should -BeGreaterThan 0
    }

    It 'links every GPO somewhere' {
        foreach ($gpo in $config.Gpos) { $gpo.Links.Count | Should -BeGreaterThan 0 }
    }

    It 'denies Tier 0 logons on Tier 1 servers and workstations' {
        $gpo = $config.Gpos | Where-Object -FilterScript { $_.Name -eq 'ADLab - Tier 0 Logon Restrictions' }
        $gpo.Links | Should -Contain 'Admin/Tier1/Servers'
        $gpo.Links | Should -Contain 'Corp/Workstations'
        foreach ($right in 'SeDenyNetworkLogonRight', 'SeDenyInteractiveLogonRight', 'SeDenyRemoteInteractiveLogonRight') {
            $gpo.UserRights[$right] | Should -Contain 'Domain Admins'
            $gpo.UserRights[$right] | Should -Contain 'GG-T0-Admins'
        }
    }

    It 'keeps network logon to domain controllers open (LDAP, Group Policy)' {
        foreach ($gpo in ($config.Gpos | Where-Object -FilterScript { $_.Links -contains 'Domain Controllers' -and $_['UserRights'] })) {
            $gpo.UserRights.Keys | Should -Not -Contain 'SeDenyNetworkLogonRight'
        }
    }

    It 'audits the events DCSync and Kerberos attacks leave behind' {
        $audit = ($config.Gpos | Where-Object -FilterScript { $_['AuditPolicy'] })['AuditPolicy']
        $audit['Directory Service Access'] | Should -Be 'SuccessAndFailure'
        $audit['Kerberos Service Ticket Operations'] | Should -Be 'SuccessAndFailure'
    }

    It 'stops ordinary users joining computers' {
        $config.MachineAccountQuota | Should -Be 0
    }

    It 'rotates krbtgt at least twice a year' {
        $config.KrbtgtMaxPasswordAgeDays | Should -BeLessOrEqual 180
    }

    It 'lets only the tier that owns the machines read LAPS passwords' {
        ($config.Laps.Scopes | Where-Object -FilterScript { $_.Path -eq 'Corp/Workstations' }).Readers | Should -Be @('GG-T2-Helpdesk')
        ($config.Laps.Scopes | Where-Object -FilterScript { $_.Path -eq 'Admin/Tier1/Servers' }).Readers | Should -Be @('GG-T1-ServerAdmins')
    }
}

Describe 'Import-ADLabConfig validation' {
    BeforeEach {
        $script:badPath = Join-Path -Path $TestDrive -ChildPath 'config'
        Copy-Item -Path $configPath -Destination $badPath -Recurse -Force
    }

    It 'rejects a group in an unknown OU' {
        $file = Join-Path -Path $badPath -ChildPath 'groups.psd1'
        (Get-Content -Path $file -Raw).Replace("Path = 'Corp/Groups/Role'", "Path = 'Corp/Nowhere'") | Set-Content -Path $file
        { Import-ADLabConfig -Path $badPath } | Should -Throw -ExpectedMessage "*unknown OU 'Corp/Nowhere'*"
    }

    It 'rejects a department without a role group' {
        Add-Content -Path (Join-Path -Path $badPath -ChildPath 'users.csv') -Value 'zz-test,Zed,Test,Legal,Lawyer,Active'
        { Import-ADLabConfig -Path $badPath } | Should -Throw -ExpectedMessage "*Department 'Legal' has no role group*"
    }

    It 'rejects a name that is not a user right' {
        $file = Join-Path -Path $badPath -ChildPath 'gpos.psd1'
        (Get-Content -Path $file -Raw).Replace('SeDenyBatchLogonRight ', 'SeDenyEverything ') | Set-Content -Path $file
        { Import-ADLabConfig -Path $badPath } | Should -Throw -ExpectedMessage "*unknown user right 'SeDenyEverything'*"
    }

    It 'rejects a user right granted to an unknown group' {
        $file = Join-Path -Path $badPath -ChildPath 'gpos.psd1'
        (Get-Content -Path $file -Raw).Replace("SeDenyNetworkLogonRight           = @('GG-T1-ServerAdmins')", "SeDenyNetworkLogonRight           = @('GG-Nobody')") | Set-Content -Path $file
        { Import-ADLabConfig -Path $badPath } | Should -Throw -ExpectedMessage "*to unknown group 'GG-Nobody'*"
    }

    It 'rejects an unknown audit subcategory' {
        $file = Join-Path -Path $badPath -ChildPath 'gpos.psd1'
        (Get-Content -Path $file -Raw).Replace("'Special Logon'", "'Made Up Logon'") | Set-Content -Path $file
        { Import-ADLabConfig -Path $badPath } | Should -Throw -ExpectedMessage "*unknown audit subcategory 'Made Up Logon'*"
    }

    It 'rejects an unknown LAPS reader group' {
        $file = Join-Path -Path $badPath -ChildPath 'domain.psd1'
        (Get-Content -Path $file -Raw).Replace("Readers = @('GG-T2-Helpdesk')", "Readers = @('GG-Nobody')") | Set-Content -Path $file
        { Import-ADLabConfig -Path $badPath } | Should -Throw -ExpectedMessage "*unknown reader group 'GG-Nobody'*"
    }

    It 'rejects a MachineAccountQuota above the default of 10' {
        $file = Join-Path -Path $badPath -ChildPath 'domain.psd1'
        (Get-Content -Path $file -Raw).Replace('MachineAccountQuota = 0', 'MachineAccountQuota = 50') | Set-Content -Path $file
        { Import-ADLabConfig -Path $badPath } | Should -Throw -ExpectedMessage '*MachineAccountQuota must be between 0 and 10*'
    }

    It 'rejects duplicate account names' {
        $first = (Import-Csv -Path (Join-Path -Path $badPath -ChildPath 'users.csv'))[0]
        Add-Content -Path (Join-Path -Path $badPath -ChildPath 'users.csv') -Value "$($first.SamAccountName),Dup,User,Finance,Accountant,Active"
        { Import-ADLabConfig -Path $badPath } | Should -Throw -ExpectedMessage "*is used 2 times*"
    }
}
