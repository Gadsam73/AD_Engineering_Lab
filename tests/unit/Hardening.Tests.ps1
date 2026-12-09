# Unit tests for Phase 6: GPO security templates, domain hardening, LAPS, krbtgt rotation,
# Recycle Bin restore and recovery drills. Every AD and GPO cmdlet is mocked.

BeforeAll {
    $repoRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    . (Join-Path -Path $repoRoot -ChildPath 'tests/stubs/ADStubs.ps1')
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/ADLab/ADLab.psd1') -Force
    $script:domainDN = 'DC=corp,DC=adlab,DC=internal'
    $script:securityCse = '[{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{803E14A0-B4FB-11D0-A0D0-00A0C90F574B}]'
    $script:auditCse = '[{F3CCC681-B74C-4060-9F26-CD84525DCA2A}{0F3F3735-573D-9804-99E4-AB2A69BA5FD4}]'
    $script:gpoId = [guid]'6ac1786c-016f-11d2-945f-00c04fb984f9'
}

Describe 'ConvertTo-ADLabGptTmpl' {
    It 'writes the Unicode header that secedit expects' {
        $text = ConvertTo-ADLabGptTmpl -PrivilegeRight @{ SeDenyBatchLogonRight = @('S-1-5-21-1-512') }
        $text.StartsWith("[Unicode]`r`nUnicode=yes`r`n[Version]`r`nsignature=`"`$CHICAGO`$`"`r`nRevision=1`r`n") | Should -BeTrue
    }

    It 'lists rights in order with SIDs prefixed by *' {
        $text = ConvertTo-ADLabGptTmpl -PrivilegeRight @{
            SeDenyNetworkLogonRight = @('S-1-5-21-1-512', 'S-1-5-21-1-1105')
            SeDenyBatchLogonRight   = @('S-1-5-21-1-512')
        }
        $text | Should -Match "\[Privilege Rights\]\r\nSeDenyBatchLogonRight = \*S-1-5-21-1-512\r\nSeDenyNetworkLogonRight = \*S-1-5-21-1-1105,\*S-1-5-21-1-512\r\n"
    }

    It 'writes registry values' {
        $text = ConvertTo-ADLabGptTmpl -RegistryValue @{ 'MACHINE\System\CurrentControlSet\Control\Lsa\SCENoApplyLegacyAuditPolicy' = '4,1' }
        $text | Should -Match '\[Registry Values\]\r\nMACHINE\\System\\CurrentControlSet\\Control\\Lsa\\SCENoApplyLegacyAuditPolicy=4,1\r\n'
        $text | Should -Not -Match 'Privilege Rights'
    }

    It 'rejects a name that is not a user right' {
        { ConvertTo-ADLabGptTmpl -PrivilegeRight @{ DenyEverything = @('S-1-1-0') } } | Should -Throw '*not a user right*'
    }
}

Describe 'ConvertTo-ADLabAuditCsv' {
    It 'writes the header and one row per subcategory with its GUID' {
        $lines = (ConvertTo-ADLabAuditCsv -AuditPolicy @{ 'Credential Validation' = 'SuccessAndFailure'; 'Account Lockout' = 'Failure' }) -split "`r`n"
        $lines[0] | Should -Be 'Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting,Setting Value'
        $lines[1] | Should -Be ',System,Audit Account Lockout,{0cce9217-69ae-11d9-bed3-505054503030},Failure,,2'
        $lines[2] | Should -Be ',System,Audit Credential Validation,{0cce923f-69ae-11d9-bed3-505054503030},Success and Failure,,3'
    }

    It 'rejects an unknown subcategory' {
        { ConvertTo-ADLabAuditCsv -AuditPolicy @{ 'Made Up' = 'Success' } } | Should -Throw "*Unknown audit subcategory 'Made Up'*"
    }

    It 'rejects an unknown setting' {
        { ConvertTo-ADLabAuditCsv -AuditPolicy @{ 'Logon' = 'Sometimes' } } | Should -Throw '*must be None, Success, Failure or SuccessAndFailure*'
    }
}

Describe 'Merge-ADLabCseGuid' {
    It 'adds to an empty value' {
        Merge-ADLabCseGuid -Existing '' -Add $securityCse | Should -Be $securityCse
    }

    It 'keeps existing extensions and sorts the groups' {
        Merge-ADLabCseGuid -Existing $auditCse -Add $securityCse | Should -Be ($securityCse + $auditCse)
    }

    It 'does not duplicate and normalises case' {
        $merged = Merge-ADLabCseGuid -Existing $securityCse.ToLower() -Add $securityCse, $securityCse
        $merged | Should -Be $securityCse
    }

    It 'merges tool GUIDs of the same extension' {
        $merged = Merge-ADLabCseGuid -Existing '[{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{AAAAAAAA-0000-0000-0000-000000000000}]' -Add $securityCse
        $merged | Should -Be '[{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{803E14A0-B4FB-11D0-A0D0-00A0C90F574B}{AAAAAAAA-0000-0000-0000-000000000000}]'
    }
}

Describe 'Set-ADLabGpoSecurityPolicy' {
    BeforeEach {
        $script:root = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid())
        New-Item -Path $root -ItemType Directory | Out-Null
        Set-Content -Path (Join-Path -Path $root -ChildPath 'GPT.INI') -Value "[General]`r`nVersion=3" -NoNewline
        $script:policyParams = @{
            GpoName     = 'ADLab - Test'
            UserRights  = @{ SeDenyInteractiveLogonRight = @('GG-T1-ServerAdmins') }
            AuditPolicy = @{ 'Logon' = 'SuccessAndFailure' }
            DnsRoot     = 'corp.adlab.internal'
            DomainDN    = $domainDN
        }
        Mock -ModuleName ADLab Get-GPO { [pscustomobject]@{ Id = $gpoId; DisplayName = 'ADLab - Test' } }
        Mock -ModuleName ADLab Get-ADLabGpoSysvolPath { $script:root }
        Mock -ModuleName ADLab Get-ADGroup { [pscustomobject]@{ SID = [pscustomobject]@{ Value = 'S-1-5-21-1-1105' } } }
        Mock -ModuleName ADLab Get-ADObject { [pscustomobject]@{ gPCMachineExtensionNames = ''; versionNumber = 3 } }
        Mock -ModuleName ADLab Set-ADObject { }
    }

    It 'writes GptTmpl.inf and audit.csv, registers both extensions and raises the version' {
        $changes = @(Set-ADLabGpoSecurityPolicy @policyParams)

        $gptTmpl = [System.IO.Path]::Combine($root, 'Machine', 'Microsoft', 'Windows NT', 'SecEdit', 'GptTmpl.inf')
        $auditCsv = [System.IO.Path]::Combine($root, 'Machine', 'Microsoft', 'Windows NT', 'Audit', 'audit.csv')
        [System.IO.File]::ReadAllText($gptTmpl) | Should -Match 'SeDenyInteractiveLogonRight = \*S-1-5-21-1-1105'
        [System.IO.File]::ReadAllText($gptTmpl) | Should -Match 'SCENoApplyLegacyAuditPolicy=4,1'
        [System.IO.File]::ReadAllBytes($gptTmpl)[0..1] | Should -Be @(0xFF, 0xFE) -Because 'secedit reads UTF-16 LE'
        [System.IO.File]::ReadAllText($auditCsv) | Should -Match 'Audit Logon,\{0cce9215-'
        Should -Invoke -ModuleName ADLab Set-ADObject -Times 1 -Exactly -ParameterFilter {
            $Replace.versionNumber -eq 4 -and $Replace.gPCMachineExtensionNames -eq ($securityCse + $auditCse)
        }
        (Get-Content -Path (Join-Path -Path $root -ChildPath 'GPT.INI') -Raw) | Should -Match 'Version=4'
        $changes.Action | Should -Contain 'ExtensionsRegistered'
        @($changes | Where-Object -FilterScript { $_.Action -eq 'SecurityPolicyApplied' }).Count | Should -Be 2
    }

    It 'changes nothing on a second run when files and extensions already match' {
        Mock -ModuleName ADLab Get-ADObject { [pscustomobject]@{ gPCMachineExtensionNames = $securityCse + $auditCse; versionNumber = 4 } }
        Set-ADLabGpoSecurityPolicy @policyParams | Out-Null
        $second = @(Set-ADLabGpoSecurityPolicy @policyParams)

        $second.Count | Should -Be 0
        Should -Invoke -ModuleName ADLab Set-ADObject -Times 1 -Exactly
    }

    It 'writes nothing under -WhatIf' {
        Set-ADLabGpoSecurityPolicy @policyParams -WhatIf | Out-Null

        Test-Path -Path (Join-Path -Path $root -ChildPath 'Machine') | Should -BeFalse
        Should -Invoke -ModuleName ADLab Set-ADObject -Times 0
    }

    It 'plans the change when the GPO does not exist yet under -WhatIf' {
        Mock -ModuleName ADLab Get-GPO { $null }
        @(Set-ADLabGpoSecurityPolicy @policyParams -WhatIf).Count | Should -Be 1
    }

    It 'plans the change under -WhatIf when the groups do not exist yet' {
        Mock -ModuleName ADLab Get-ADGroup { $null }

        $changes = @(Set-ADLabGpoSecurityPolicy @policyParams -WhatIf)

        $changes.Count | Should -Be 1
        $changes[0].Detail | Should -BeLike "after its groups exist*GG-T1-ServerAdmins*"
    }

    It 'fails for a missing group when not under -WhatIf' {
        Mock -ModuleName ADLab Get-ADGroup { $null }
        { Set-ADLabGpoSecurityPolicy @policyParams } | Should -Throw "*Group 'GG-T1-ServerAdmins'*does not exist*"
    }

    It 'fails when the GPO does not exist' {
        Mock -ModuleName ADLab Get-GPO { $null }
        { Set-ADLabGpoSecurityPolicy @policyParams } | Should -Throw "*does not exist*"
    }
}

Describe 'Set-ADLabGpoBaseline with security settings' {
    BeforeAll {
        $script:securityGpo = @(@{
                Name       = 'ADLab - Tier 0 Asset Protection'
                Comment    = 'x'
                Links      = @()
                Settings   = @()
                UserRights = @{ SeDenyInteractiveLogonRight = @('GG-T2-Helpdesk') }
            })
    }

    It 'plans a new GPO when Get-GPO throws for a missing name' {
        Mock -ModuleName ADLab Get-GPO { throw 'GPO not found' }
        Mock -ModuleName ADLab New-GPO { }
        Mock -ModuleName ADLab Set-ADLabGpoSecurityPolicy { }

        $changes = @(Set-ADLabGpoBaseline -Gpo $securityGpo -DomainDN $domainDN -DnsRoot 'corp.adlab.internal' -WhatIf)

        $changes.Action | Should -Contain 'Created'
        Should -Invoke -ModuleName ADLab New-GPO -Times 0
    }

    It 'needs -DnsRoot to find the SYSVOL folder' {
        Mock -ModuleName ADLab Get-GPO { [pscustomobject]@{ DisplayName = 'x' } }
        { Set-ADLabGpoBaseline -Gpo $securityGpo -DomainDN $domainDN } | Should -Throw '*pass -DnsRoot*'
    }

    It 'hands user rights to Set-ADLabGpoSecurityPolicy' {
        Mock -ModuleName ADLab Get-GPO { [pscustomobject]@{ DisplayName = 'x' } }
        Mock -ModuleName ADLab Set-ADLabGpoSecurityPolicy { }

        Set-ADLabGpoBaseline -Gpo $securityGpo -DomainDN $domainDN -DnsRoot 'corp.adlab.internal' | Out-Null

        Should -Invoke -ModuleName ADLab Set-ADLabGpoSecurityPolicy -Times 1 -Exactly -ParameterFilter {
            $GpoName -eq 'ADLab - Tier 0 Asset Protection' -and $UserRights.ContainsKey('SeDenyInteractiveLogonRight')
        }
    }
}

Describe 'Set-ADLabDomainHardening' {
    BeforeEach {
        Mock -ModuleName ADLab Set-ADObject { }
    }

    It 'sets MachineAccountQuota to the configured value' {
        Mock -ModuleName ADLab Get-ADObject { [pscustomobject]@{ 'ms-DS-MachineAccountQuota' = 10 } }

        $change = Set-ADLabDomainHardening -DomainDN $domainDN -MachineAccountQuota 0

        Should -Invoke -ModuleName ADLab Set-ADObject -Times 1 -Exactly -ParameterFilter { $Replace['ms-DS-MachineAccountQuota'] -eq 0 }
        $change.Detail | Should -Be '10 -> 0'
    }

    It 'changes nothing when the value already matches' {
        Mock -ModuleName ADLab Get-ADObject { [pscustomobject]@{ 'ms-DS-MachineAccountQuota' = 0 } }

        Set-ADLabDomainHardening -DomainDN $domainDN -MachineAccountQuota 0 | Should -BeNullOrEmpty
        Should -Invoke -ModuleName ADLab Set-ADObject -Times 0
    }

    It 'leaves the quota alone when config does not set it' {
        Mock -ModuleName ADLab Get-ADObject { }

        Set-ADLabDomainHardening -DomainDN $domainDN | Should -BeNullOrEmpty
        Should -Invoke -ModuleName ADLab Get-ADObject -Times 0
    }
}

Describe 'Enable-ADLabWindowsLaps' {
    BeforeAll {
        $script:scopes = @(
            @{ Path = 'Corp/Workstations'; Readers = @('GG-T2-Helpdesk') }
            @{ Path = 'Admin/Tier1/Servers'; Readers = @('GG-T1-ServerAdmins') }
        )
    }

    It 'skips with a note when the LAPS module is missing (Windows Server 2016)' {
        Mock -ModuleName ADLab Invoke-ADLabAsUser { }

        $change = Enable-ADLabWindowsLaps -Scope $scopes -DomainDN $domainDN

        $change.Action | Should -Be 'Skipped'
        Should -Invoke -ModuleName ADLab Invoke-ADLabAsUser -Times 0
    }

    Context 'on a Windows Server 2019+ DC' {
        BeforeAll {
            # The LAPS module ships with Windows Server 2019 and later; stand in for it here.
            function global:Update-LapsADSchema { }
        }

        AfterAll {
            Remove-Item -Path function:global:Update-LapsADSchema
        }

        BeforeEach {
            Mock -ModuleName ADLab Get-ADRootDSE { [pscustomobject]@{ schemaNamingContext = "CN=Schema,CN=Configuration,$domainDN" } }
            Mock -ModuleName ADLab Invoke-ADLabAsUser { }
        }

        It 'extends the schema once, then sets permissions on every scope' {
            Mock -ModuleName ADLab Get-ADObject { $null }

            $changes = @(Enable-ADLabWindowsLaps -Scope $scopes -DomainDN $domainDN)

            Should -Invoke -ModuleName ADLab Invoke-ADLabAsUser -Times 3 -Exactly
            $changes.Action | Should -Contain 'SchemaExtended'
            @($changes | Where-Object -FilterScript { $_.Action -eq 'PermissionsSet' }).Target | Should -Be @(
                "OU=Workstations,OU=Corp,$domainDN"
                "OU=Servers,OU=Tier1,OU=Admin,$domainDN"
            )
        }

        It 'does not extend the schema again' {
            Mock -ModuleName ADLab Get-ADObject { [pscustomobject]@{ Name = 'ms-LAPS-Password' } }

            $changes = @(Enable-ADLabWindowsLaps -Scope $scopes -DomainDN $domainDN)

            Should -Invoke -ModuleName ADLab Invoke-ADLabAsUser -Times 2 -Exactly
            $changes.Action | Should -Not -Contain 'SchemaExtended'
        }
    }
}

Describe 'Reset-ADLabKrbtgtPassword' {
    BeforeEach {
        Mock -ModuleName ADLab Get-ADDomain { [pscustomobject]@{ DNSRoot = 'corp.adlab.internal' } }
        Mock -ModuleName ADLab Get-ADDomainController {
            [pscustomobject]@{ HostName = 'DC01.corp.adlab.internal' }
            [pscustomobject]@{ HostName = 'DC02.corp.adlab.internal' }
        }
        Mock -ModuleName ADLab Get-ADReplicationFailure { }
        Mock -ModuleName ADLab Set-ADAccountPassword { }
        Mock -ModuleName ADLab Sync-ADObject { }
        Mock -ModuleName ADLab Get-ADUser {
            [pscustomobject]@{ DistinguishedName = "CN=krbtgt,CN=Users,$domainDN"; PasswordLastSet = (Get-Date).AddDays(-200) }
        }
    }

    It 'resets the password and replicates it to the other DCs' {
        $change = Reset-ADLabKrbtgtPassword -Confirm:$false

        Should -Invoke -ModuleName ADLab Set-ADAccountPassword -Times 1 -Exactly -ParameterFilter { $Reset -and $NewPassword -is [securestring] }
        Should -Invoke -ModuleName ADLab Sync-ADObject -Times 1 -Exactly -ParameterFilter { $Destination -eq 'DC02.corp.adlab.internal' }
        $change.Action | Should -Be 'KrbtgtReset'
    }

    It 'refuses a second reset before old tickets expire' {
        Mock -ModuleName ADLab Get-ADUser {
            [pscustomobject]@{ DistinguishedName = "CN=krbtgt,CN=Users,$domainDN"; PasswordLastSet = (Get-Date).AddHours(-2) }
        }

        { Reset-ADLabKrbtgtPassword -Confirm:$false } | Should -Throw '*hours ago*'
        Should -Invoke -ModuleName ADLab Set-ADAccountPassword -Times 0
    }

    It 'allows a quick second reset with -Force (incident response)' {
        Mock -ModuleName ADLab Get-ADUser {
            [pscustomobject]@{ DistinguishedName = "CN=krbtgt,CN=Users,$domainDN"; PasswordLastSet = (Get-Date).AddHours(-2) }
        }

        Reset-ADLabKrbtgtPassword -Force -Confirm:$false | Out-Null
        Should -Invoke -ModuleName ADLab Set-ADAccountPassword -Times 1 -Exactly
    }

    It 'refuses while replication is failing' {
        Mock -ModuleName ADLab Get-ADReplicationFailure { [pscustomobject]@{ Server = 'DC02'; FailureCount = 3 } }

        { Reset-ADLabKrbtgtPassword -Confirm:$false } | Should -Throw '*Replication failures on DC02*'
        Should -Invoke -ModuleName ADLab Set-ADAccountPassword -Times 0
    }

    It 'changes nothing under -WhatIf' {
        Reset-ADLabKrbtgtPassword -WhatIf | Out-Null
        Should -Invoke -ModuleName ADLab Set-ADAccountPassword -Times 0
    }
}

Describe 'Restore-ADLabDeletedObject' {
    BeforeAll {
        $script:financeDeleted = "OU=Finance\0ADEL:11111111-1111-1111-1111-111111111111,CN=Deleted Objects,$domainDN"
        $script:teamDeleted = "OU=Team\0ADEL:22222222-2222-2222-2222-222222222222,CN=Deleted Objects,$domainDN"
        $script:deleted = @(
            [pscustomobject]@{ DistinguishedName = $financeDeleted; ObjectGUID = [guid]'11111111-1111-1111-1111-111111111111'; 'msDS-LastKnownRDN' = 'Finance'; lastKnownParent = "OU=Users,OU=Corp,$domainDN"; whenChanged = (Get-Date) }
            [pscustomobject]@{ DistinguishedName = $teamDeleted; ObjectGUID = [guid]'22222222-2222-2222-2222-222222222222'; 'msDS-LastKnownRDN' = 'Team'; lastKnownParent = $financeDeleted; whenChanged = (Get-Date) }
            [pscustomobject]@{ DistinguishedName = "CN=Aline\0ADEL:33333333-3333-3333-3333-333333333333,CN=Deleted Objects,$domainDN"; ObjectGUID = [guid]'33333333-3333-3333-3333-333333333333'; 'msDS-LastKnownRDN' = 'Aline'; lastKnownParent = $teamDeleted; whenChanged = (Get-Date) }
            [pscustomobject]@{ DistinguishedName = "CN=Other\0ADEL:44444444-4444-4444-4444-444444444444,CN=Deleted Objects,$domainDN"; ObjectGUID = [guid]'44444444-4444-4444-4444-444444444444'; 'msDS-LastKnownRDN' = 'Other'; lastKnownParent = "OU=Sales,OU=Users,OU=Corp,$domainDN"; whenChanged = (Get-Date) }
        )
    }

    BeforeEach {
        $script:restored = New-Object -TypeName System.Collections.Generic.List[guid]
        Mock -ModuleName ADLab Get-ADObject { $script:deleted }
        Mock -ModuleName ADLab Restore-ADObject { $script:restored.Add($Identity) }
    }

    It 'restores the OU first, then everything that was inside it, and nothing else' {
        $change = Restore-ADLabDeletedObject -DistinguishedName "OU=Finance,OU=Users,OU=Corp,$domainDN"

        $restored | Should -Be @(
            [guid]'11111111-1111-1111-1111-111111111111'
            [guid]'22222222-2222-2222-2222-222222222222'
            [guid]'33333333-3333-3333-3333-333333333333'
        )
        $change.Detail | Should -Be '3 object(s)'
    }

    It 'fails when the object is not in the Recycle Bin' {
        { Restore-ADLabDeletedObject -DistinguishedName "OU=Legal,OU=Users,OU=Corp,$domainDN" } | Should -Throw '*No deleted object*'
        Should -Invoke -ModuleName ADLab Restore-ADObject -Times 0
    }
}

Describe 'Invoke-ADLabRecoveryDrill' {
    BeforeAll {
        $script:drillConfig = [pscustomobject]@{
            Gpos = @(@{
                    Name     = 'ADLab - Disable LLMNR'
                    Links    = @('Corp/Workstations')
                    Settings = @(@{ Key = 'HKLM\Software\Policies\Microsoft\Windows NT\DNSClient'; ValueName = 'EnableMulticast'; Type = 'DWord'; Value = 0 })
                })
        }
    }

    BeforeEach {
        Mock -ModuleName ADLab Get-ADDomain { [pscustomobject]@{ DistinguishedName = $domainDN; DNSRoot = 'corp.adlab.internal' } }
    }

    It 'GpoTamper: detects a hand-made change and reverts it' {
        $script:testRuns = 0
        Mock -ModuleName ADLab Set-GPRegistryValue { }
        Mock -ModuleName ADLab Set-ADLabGpoBaseline { }
        Mock -ModuleName ADLab Test-ADLabConfiguration {
            $script:testRuns++
            if ($script:testRuns -eq 1) { [pscustomobject]@{ Area = 'GPO'; Item = 'ADLab - Disable LLMNR'; Issue = 'EnableMulticast is not 0' } }
        }

        $result = Invoke-ADLabRecoveryDrill -Scenario GpoTamper -Config $drillConfig -Confirm:$false

        Should -Invoke -ModuleName ADLab Set-GPRegistryValue -Times 1 -Exactly -ParameterFilter { $Value -eq 1 }
        Should -Invoke -ModuleName ADLab Set-ADLabGpoBaseline -Times 1 -Exactly
        $result.Passed | Should -BeTrue
        $result.Steps.Step | Should -Be @('Tampered', 'Detected', 'Reverted')
    }

    It 'GpoTamper: fails the drill when drift detection misses the change' {
        Mock -ModuleName ADLab Set-GPRegistryValue { }
        Mock -ModuleName ADLab Set-ADLabGpoBaseline { }
        Mock -ModuleName ADLab Test-ADLabConfiguration { }

        (Invoke-ADLabRecoveryDrill -Scenario GpoTamper -Config $drillConfig -Confirm:$false).Passed | Should -BeFalse
    }

    It 'DeletedOU: deletes the OU, restores it and checks every object came back' {
        Mock -ModuleName ADLab Get-ADObject { 1..5 | ForEach-Object -Process { [pscustomobject]@{ Id = $_ } } }
        Mock -ModuleName ADLab Get-ADOrganizationalUnit { }
        Mock -ModuleName ADLab Set-ADObject { }
        Mock -ModuleName ADLab Remove-ADObject { }
        Mock -ModuleName ADLab Restore-ADLabDeletedObject { }
        Mock -ModuleName ADLab Test-ADLabConfiguration { }

        $result = Invoke-ADLabRecoveryDrill -Scenario DeletedOU -Config $drillConfig -Confirm:$false

        Should -Invoke -ModuleName ADLab Remove-ADObject -Times 1 -Exactly -ParameterFilter { $Recursive -and $Identity -eq "OU=Finance,OU=Users,OU=Corp,$domainDN" }
        Should -Invoke -ModuleName ADLab Restore-ADLabDeletedObject -Times 1 -Exactly
        $result.Passed | Should -BeTrue
        $result.Steps.Step | Should -Be @('Baseline', 'Deleted', 'Restored', 'Verified')
    }

    It 'does nothing under -WhatIf' {
        Mock -ModuleName ADLab Remove-ADObject { }
        Mock -ModuleName ADLab Set-GPRegistryValue { }

        Invoke-ADLabRecoveryDrill -Scenario DeletedOU -Config $drillConfig -WhatIf | Should -BeNullOrEmpty
        Should -Invoke -ModuleName ADLab Remove-ADObject -Times 0
    }
}

Describe 'Test-ADLabConfiguration (Phase 6 checks)' {
    BeforeEach {
        $script:emptyConfig = [pscustomobject]@{
            OUs                 = @()
            Groups              = @()
            Users               = @()
            ManagedGroups       = @()
            PasswordPolicies    = @()
            ComputersContainer  = 'Quarantine/Computers'
            Gpos                = @()
            MachineAccountQuota = 0
        }
        Mock -ModuleName ADLab Get-ADDomain {
            [pscustomobject]@{ DistinguishedName = $domainDN; DNSRoot = 'corp.adlab.internal'; ComputersContainer = "OU=Computers,OU=Quarantine,$domainDN" }
        }
    }

    It 'reports MachineAccountQuota drift' {
        Mock -ModuleName ADLab Get-ADObject { [pscustomobject]@{ 'ms-DS-MachineAccountQuota' = 10 } }

        $finding = Test-ADLabConfiguration -Config $emptyConfig

        $finding.Item | Should -Be 'MachineAccountQuota'
        $finding.Issue | Should -Be 'is 10, expected 0'
    }

    It 'reports a missing or edited security template' {
        $script:driftRoot = Join-Path -Path $TestDrive -ChildPath 'drift'
        $emptyConfig.Gpos = @(@{ Name = 'ADLab - Tier 0 Asset Protection'; Links = @(); Settings = @(); UserRights = @{ SeDenyInteractiveLogonRight = @('GG-T2-Helpdesk') } })
        Mock -ModuleName ADLab Get-ADObject { [pscustomobject]@{ 'ms-DS-MachineAccountQuota' = 0 } }
        Mock -ModuleName ADLab Get-GPO { [pscustomobject]@{ Id = $gpoId } }
        Mock -ModuleName ADLab Get-ADLabGpoSysvolPath { $script:driftRoot }
        Mock -ModuleName ADLab Get-ADGroup { [pscustomobject]@{ SID = [pscustomobject]@{ Value = 'S-1-5-21-1-1106' } } }

        (Test-ADLabConfiguration -Config $emptyConfig).Issue | Should -Be 'GptTmpl.inf is missing'

        $file = [System.IO.Path]::Combine($script:driftRoot, 'Machine', 'Microsoft', 'Windows NT', 'SecEdit', 'GptTmpl.inf')
        New-Item -Path (Split-Path -Path $file -Parent) -ItemType Directory -Force | Out-Null
        [System.IO.File]::WriteAllText($file, 'edited by hand', [System.Text.Encoding]::Unicode)
        (Test-ADLabConfiguration -Config $emptyConfig).Issue | Should -Be 'GptTmpl.inf differs from config'
    }
}

Describe 'Get-ADLabVaultCredential' {
    It 'builds a domain credential from the vault secret' {
        Mock -ModuleName ADLab Get-ADLabVaultSecret { New-Object -TypeName System.Security.SecureString }

        $credential = Get-ADLabVaultCredential -VaultName 'kv-adlab-test' -SecretName 'labadmin-password' -UserName 'ADLAB\labadmin'

        $credential.UserName | Should -Be 'ADLAB\labadmin'
        Should -Invoke -ModuleName ADLab Get-ADLabVaultSecret -Times 1 -Exactly -ParameterFilter { $VaultName -eq 'kv-adlab-test' -and $SecretName -eq 'labadmin-password' }
    }

    It 'requires DOMAIN\user' {
        { Get-ADLabVaultCredential -VaultName 'kv-adlab-test' -SecretName 'labadmin-password' -UserName 'labadmin' } | Should -Throw
    }
}
