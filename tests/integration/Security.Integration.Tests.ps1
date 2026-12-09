# Phase 3: live security checks, run ON a DC (Invoke-ADLabDirectory.ps1 -Mode Test).
# Tagged so CI skips them. These are the classic findings from AD assessments
# (Purple Knight, PingCastle): each test name says what an attacker would abuse.

BeforeDiscovery {
    $script:isDomainController = [bool](Get-Command -Name Get-ADDomain -ErrorAction SilentlyContinue)
}

BeforeAll {
    $root = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    Import-Module -Name ActiveDirectory
    Import-Module -Name (Join-Path -Path $root -ChildPath 'src/ADLab/ADLab.psd1') -Force
    $script:config = Import-ADLabConfig -Path (Join-Path -Path $root -ChildPath 'config')
    $script:domain = Get-ADDomain
    $script:builtInAdmin = (Get-ADUser -Identity "$($domain.DomainSID)-500").SamAccountName
    $script:dcGpos = @($config.Gpos | Where-Object -FilterScript { $_.Links -contains 'Domain Controllers' })

    # User rights as this DC applies them, from the effective local security policy.
    $exportFile = Join-Path -Path $env:TEMP -ChildPath 'adlab-user-rights.inf'
    & secedit.exe /export /areas USER_RIGHTS /cfg $exportFile /quiet | Out-Null
    $script:effectiveRights = @{}
    foreach ($line in (Get-Content -Path $exportFile)) {
        if ($line -match '^(Se\w+)\s*=\s*(.*)$') { $effectiveRights[$Matches[1]] = @($Matches[2] -split ',' | ForEach-Object -Process { $_.Trim().TrimStart('*') }) }
    }
    Remove-Item -Path $exportFile -Force
}

Describe 'Privileged access' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'Domain Admins holds only the built-in admin and GG-T0-Admins' {
        $members = @(Get-ADGroupMember -Identity 'Domain Admins' | ForEach-Object -Process { $_.SamAccountName })
        @($members | Where-Object -FilterScript { @($builtInAdmin, 'GG-T0-Admins') -notcontains $_ }) | Should -BeNullOrEmpty
    }

    It 'Schema Admins and Enterprise Admins hold nobody but the built-in admin' {
        foreach ($group in 'Schema Admins', 'Enterprise Admins') {
            @(Get-ADGroupMember -Identity $group | Where-Object -FilterScript { $_.SamAccountName -ne $builtInAdmin }).SamAccountName | Should -BeNullOrEmpty -Because $group
        }
    }

    It 'helpdesk is not in any privileged group' {
        $helpdesk = @($config.Users | Where-Object -FilterScript { $_.Kind -eq 'Tier2Admin' } | ForEach-Object -Process { $_.SamAccountName })
        foreach ($group in 'Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Administrators', 'Account Operators') {
            $members = @(Get-ADGroupMember -Identity $group -Recursive | ForEach-Object -Process { $_.SamAccountName })
            foreach ($user in $helpdesk) { $members | Should -Not -Contain $user -Because $group }
        }
    }

    It 'Tier 0 admins are sensitive and in Protected Users' {
        foreach ($admin in ($config.Users | Where-Object -FilterScript { $_.Kind -eq 'Tier0Admin' })) {
            $user = Get-ADUser -Identity $admin.SamAccountName -Properties AccountNotDelegated, MemberOf
            $user.AccountNotDelegated | Should -BeTrue
            ($user.MemberOf -join ';') | Should -Match 'CN=Protected Users,'
        }
    }

    It 'Tier 0 admins resolve to the stricter password policy' {
        $admin = ($config.Users | Where-Object -FilterScript { $_.Kind -eq 'Tier0Admin' } | Select-Object -First 1).SamAccountName
        (Get-ADUserResultantPasswordPolicy -Identity $admin).Name | Should -Be 'PSO-Tier0-Admins'
    }

    It 'no user keeps adminCount=1 after leaving every protected group (AdminSDHolder orphan)' {
        $protectedGroups = 'Administrators', 'Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Account Operators',
        'Backup Operators', 'Server Operators', 'Print Operators', 'Replicator'
        $protectedMembers = @($protectedGroups | ForEach-Object -Process {
                Get-ADGroupMember -Identity $_ -Recursive -ErrorAction SilentlyContinue | ForEach-Object -Process { $_.SamAccountName }
            })
        $orphans = @(Get-ADUser -Filter 'adminCount -eq 1' | Where-Object -FilterScript {
                $_.SamAccountName -ne 'krbtgt' -and $protectedMembers -notcontains $_.SamAccountName
            })
        $orphans.SamAccountName | Should -BeNullOrEmpty
    }
}

Describe 'Kerberos' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'krbtgt was reset within KrbtgtMaxPasswordAgeDays (config/domain.psd1)' {
        $days = $config.KrbtgtMaxPasswordAgeDays
        $krbtgt = Get-ADUser -Identity krbtgt -Properties PasswordLastSet
        ((Get-Date) - $krbtgt.PasswordLastSet).TotalDays | Should -BeLessThan $days
    }

    It 'no computer except domain controllers has unconstrained delegation' {
        $dcNames = @(Get-ADDomainController -Filter * | ForEach-Object -Process { $_.Name })
        @(Get-ADComputer -Filter 'TrustedForDelegation -eq $true' | Where-Object -FilterScript { $dcNames -notcontains $_.Name }).Name | Should -BeNullOrEmpty
    }

    It 'no user has unconstrained delegation' {
        (Get-ADUser -Filter 'TrustedForDelegation -eq $true').SamAccountName | Should -BeNullOrEmpty
    }

    It 'no enabled user has a service principal name (Kerberoasting)' {
        @(Get-ADUser -Filter 'Enabled -eq $true -and servicePrincipalName -like "*"' -Properties servicePrincipalName |
                Where-Object -FilterScript { $_.SamAccountName -ne 'krbtgt' }).SamAccountName | Should -BeNullOrEmpty
    }

    It 'no user skips Kerberos pre-authentication (AS-REP roasting)' {
        (Get-ADUser -Filter 'DoesNotRequirePreAuth -eq $true').SamAccountName | Should -BeNullOrEmpty
    }

    It 'no account uses DES-only Kerberos keys' {
        (Get-ADUser -Filter 'UseDESKeyOnly -eq $true').SamAccountName | Should -BeNullOrEmpty
    }
}

Describe 'Accounts and passwords' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'no user stores a password with reversible encryption' {
        (Get-ADUser -Filter 'AllowReversiblePasswordEncryption -eq $true').SamAccountName | Should -BeNullOrEmpty
    }

    It 'the domain password policy does not allow reversible encryption' {
        (Get-ADDefaultDomainPasswordPolicy).ReversibleEncryptionEnabled | Should -BeFalse
    }

    It 'no enabled user can have an empty password (PASSWD_NOTREQD)' {
        (Get-ADUser -Filter 'Enabled -eq $true -and PasswordNotRequired -eq $true').SamAccountName | Should -BeNullOrEmpty
    }

    It 'the Guest account is disabled' {
        (Get-ADUser -Identity "$($domain.DomainSID)-501").Enabled | Should -BeFalse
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

    It 'ordinary users cannot join computers (MachineAccountQuota)' {
        if ($null -eq $config.MachineAccountQuota) { Set-ItResult -Skipped -Because 'not set in config' }
        (Get-ADObject -Identity $domain.DistinguishedName -Properties 'ms-DS-MachineAccountQuota').'ms-DS-MachineAccountQuota' | Should -Be $config.MachineAccountQuota
    }

    It 'new computers land in Quarantine/Computers' {
        $domain.ComputersContainer | Should -BeLike 'OU=Computers,OU=Quarantine,*'
    }
}

Describe 'Effective policy on this domain controller' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'applies every registry setting from GPOs linked to Domain Controllers' {
        $missing = foreach ($gpo in $dcGpos) {
            foreach ($setting in $gpo.Settings) {
                $path = $setting.Key -replace '^HKLM\\', 'HKLM:\'
                $value = (Get-ItemProperty -Path $path -Name $setting.ValueName -ErrorAction SilentlyContinue).($setting.ValueName)
                if ("$value" -ne "$($setting.Value)") { "$($gpo.Name): $($setting.ValueName) is '$value'" }
            }
        }
        $missing | Should -BeNullOrEmpty
    }

    It 'requires SMB signing as a server' {
        (Get-SmbServerConfiguration).RequireSecuritySignature | Should -BeTrue
    }

    It 'does not cache WDigest plain-text credentials' {
        $wdigest = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' -ErrorAction SilentlyContinue).UseLogonCredential
        $wdigest | Should -Not -Be 1
    }

    It 'disables LLMNR' {
        (Get-ItemProperty -Path 'HKLM:\Software\Policies\Microsoft\Windows NT\DNSClient' -ErrorAction SilentlyContinue).EnableMulticast | Should -Be 0
    }

    It 'enforces the user rights from GPOs linked to Domain Controllers' {
        $missing = foreach ($gpo in ($dcGpos | Where-Object -FilterScript { $_['UserRights'] })) {
            foreach ($right in $gpo.UserRights.Keys) {
                foreach ($group in $gpo.UserRights[$right]) {
                    $sid = (Get-ADGroup -Identity $group).SID.Value
                    if (@($effectiveRights[$right]) -notcontains $sid) { "$right is missing $group" }
                }
            }
        }
        $missing | Should -BeNullOrEmpty
    }

    It 'audits what the advanced audit policy GPO asks for' {
        $names = @{ Success = 'Success'; Failure = 'Failure'; SuccessAndFailure = 'Success and Failure'; None = 'No Auditing' }
        # A private ADLab helper, so call it inside the module.
        $subcategories = & (Get-Module -Name ADLab) { Get-ADLabAuditSubcategory }
        $wrong = foreach ($gpo in ($dcGpos | Where-Object -FilterScript { $_['AuditPolicy'] })) {
            foreach ($name in $gpo.AuditPolicy.Keys) {
                $row = & auditpol.exe /get "/subcategory:$($subcategories[$name])" /r | ConvertFrom-Csv
                if ($row.'Inclusion Setting' -ne $names[$gpo.AuditPolicy[$name]]) { "$name is '$($row.'Inclusion Setting')'" }
            }
        }
        $wrong | Should -BeNullOrEmpty
    }
}

Describe 'Windows LAPS' -Tag 'Integration' -Skip:(-not $isDomainController) {
    It 'has the LAPS schema attributes once a 2019+ DC is present' {
        if (-not $config.Laps.Enabled) { Set-ItResult -Skipped -Because 'LAPS is off in config' }
        if (-not (Get-Command -Name Update-LapsADSchema -ErrorAction SilentlyContinue)) {
            Set-ItResult -Skipped -Because 'this DC has no LAPS module (Windows Server 2016)'
        }
        $schemaNC = (Get-ADRootDSE).schemaNamingContext
        Get-ADObject -SearchBase $schemaNC -Filter "lDAPDisplayName -eq 'msLAPS-Password'" | Should -Not -BeNullOrEmpty
    }
}
