# Integration tests: run ON a domain controller after Invoke-ADLabConfiguration
# (Invoke-ADLabDirectory.ps1 -RunTests does this). Tagged so CI skips them.

BeforeDiscovery {
    $script:isDomainController = [bool](Get-Command -Name Get-ADDomain -ErrorAction SilentlyContinue)
}

BeforeAll {
    $root = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    Import-Module -Name ActiveDirectory, GroupPolicy
    Import-Module -Name (Join-Path -Path $root -ChildPath 'src/ADLab/ADLab.psd1') -Force
    $script:config = Import-ADLabConfig -Path (Join-Path -Path $root -ChildPath 'config')
    $script:domain = Get-ADDomain
    $script:forest = Get-ADForest
}

Describe 'Directory matches config' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'has no drift' {
        $drift = @(Test-ADLabConfiguration -Config $config)
        ($drift | ForEach-Object -Process { "$($_.Area) $($_.Item): $($_.Issue)" }) | Should -BeNullOrEmpty
    }
}

Describe 'Domain health' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'runs at least the Windows Server 2016 functional level' {
        [int]$domain.DomainMode | Should -BeGreaterOrEqual 7
    }

    It 'has the AD Recycle Bin enabled' {
        (Get-ADOptionalFeature -Filter "Name -eq 'Recycle Bin Feature'").EnabledScopes | Should -Not -BeNullOrEmpty
    }

    It 'publishes the DC locator SRV record' {
        Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$($domain.DNSRoot)" -Type SRV | Should -Not -BeNullOrEmpty
    }

    It 'passes dcdiag basic tests' {
        $output = & dcdiag.exe /test:Advertising /test:Services /test:SysVolCheck /test:NetLogons /q
        $output | Should -BeNullOrEmpty -Because ($output -join "`n")
    }
}

Describe 'Security baseline' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'Domain Admins holds only the built-in admin and GG-T0-Admins' {
        $builtInAdmin = (Get-ADUser -Identity "$($domain.DomainSID)-500").SamAccountName
        $members = @(Get-ADGroupMember -Identity 'Domain Admins' | ForEach-Object -Process { $_.SamAccountName })
        $unexpected = @($members | Where-Object -FilterScript { @($builtInAdmin, 'GG-T0-Admins') -notcontains $_ })
        $unexpected | Should -BeNullOrEmpty
    }

    It 'helpdesk is not in any privileged group' {
        $privileged = 'Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Administrators', 'Account Operators'
        foreach ($group in $privileged) {
            $members = @(Get-ADGroupMember -Identity $group -Recursive | ForEach-Object -Process { $_.SamAccountName })
            $members | Should -Not -Contain 't2-kuwase'
        }
    }

    It 'Tier 0 admins are sensitive and in Protected Users' {
        foreach ($admin in ($config.Users | Where-Object -FilterScript { $_.Kind -eq 'Tier0Admin' })) {
            $user = Get-ADUser -Identity $admin.SamAccountName -Properties AccountNotDelegated, MemberOf
            $user.AccountNotDelegated | Should -BeTrue
            ($user.MemberOf -join ';') | Should -Match 'CN=Protected Users,'
        }
    }

    It 'no enabled Corp user has a password that never expires' {
        $corp = ConvertTo-ADLabDistinguishedName -Path 'Corp' -DomainDN $domain.DistinguishedName
        Get-ADUser -SearchBase $corp -Filter 'Enabled -eq $true -and PasswordNeverExpires -eq $true' | Should -BeNullOrEmpty
    }

    It 'leavers are disabled' {
        foreach ($leaver in ($config.Users | Where-Object -FilterScript { $_.Status -eq 'Leaver' })) {
            $user = Get-ADUser -Filter "SamAccountName -eq '$($leaver.SamAccountName)'"
            if ($user) { $user.Enabled | Should -BeFalse }
        }
    }

    It 'new computers land in Quarantine/Computers' {
        $domain.ComputersContainer | Should -BeLike 'OU=Computers,OU=Quarantine,*'
    }

    It 'Tier 0 admins resolve to the stricter password policy' {
        $admin = ($config.Users | Where-Object -FilterScript { $_.Kind -eq 'Tier0Admin' } | Select-Object -First 1).SamAccountName
        (Get-ADUserResultantPasswordPolicy -Identity $admin).Name | Should -Be 'PSO-Tier0-Admins'
    }
}
