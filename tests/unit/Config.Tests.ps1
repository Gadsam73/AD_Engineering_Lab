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

    It 'rejects duplicate account names' {
        $first = (Import-Csv -Path (Join-Path -Path $badPath -ChildPath 'users.csv'))[0]
        Add-Content -Path (Join-Path -Path $badPath -ChildPath 'users.csv') -Value "$($first.SamAccountName),Dup,User,Finance,Accountant,Active"
        { Import-ADLabConfig -Path $badPath } | Should -Throw -ExpectedMessage "*is used 2 times*"
    }
}
