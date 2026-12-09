# Unit tests for the ADLab module. Every AD and GPO cmdlet is mocked, so these run anywhere.

BeforeAll {
    $repoRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    . (Join-Path -Path $repoRoot -ChildPath 'tests/stubs/ADStubs.ps1')
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/ADLab/ADLab.psd1') -Force
    $script:domainDN = 'DC=corp,DC=adlab,DC=internal'
}

Describe 'ConvertTo-ADLabDistinguishedName' {
    It 'converts <Path>' -ForEach @(
        @{ Path = 'Corp'; Expected = 'OU=Corp,DC=corp,DC=adlab,DC=internal' }
        @{ Path = 'Corp/Users/Finance'; Expected = 'OU=Finance,OU=Users,OU=Corp,DC=corp,DC=adlab,DC=internal' }
        @{ Path = 'Domain Controllers'; Expected = 'OU=Domain Controllers,DC=corp,DC=adlab,DC=internal' }
    ) {
        ConvertTo-ADLabDistinguishedName -Path $Path -DomainDN $domainDN | Should -Be $Expected
    }

    It 'rejects characters that would break a DN' {
        { ConvertTo-ADLabDistinguishedName -Path 'Corp,DC=evil' -DomainDN $domainDN } | Should -Throw
    }
}

Describe 'New-ADLabOUStructure' {
    BeforeAll {
        $script:ous = @(
            @{ Path = 'Corp'; Description = 'existing' }
            @{ Path = 'Corp/Users'; Description = 'new' }
        )
    }

    It 'creates only the missing OU, under the right parent' {
        Mock -ModuleName ADLab Get-ADOrganizationalUnit { [pscustomobject]@{ Name = 'Corp' } } -ParameterFilter { $Filter -like '*OU=Corp,DC=*' }
        Mock -ModuleName ADLab Get-ADOrganizationalUnit { $null } -ParameterFilter { $Filter -like '*OU=Users,*' }
        Mock -ModuleName ADLab New-ADOrganizationalUnit { }

        $changes = @(New-ADLabOUStructure -OU $ous -DomainDN $domainDN)

        Should -Invoke -ModuleName ADLab New-ADOrganizationalUnit -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'Users' -and $Path -eq "OU=Corp,$domainDN" -and $ProtectedFromAccidentalDeletion
        }
        $changes.Count | Should -Be 1
        $changes[0].Action | Should -Be 'Created'
    }

    It 'changes nothing under -WhatIf but still reports the plan' {
        Mock -ModuleName ADLab Get-ADOrganizationalUnit { $null }
        Mock -ModuleName ADLab New-ADOrganizationalUnit { }

        $changes = @(New-ADLabOUStructure -OU $ous -DomainDN $domainDN -WhatIf)

        Should -Invoke -ModuleName ADLab New-ADOrganizationalUnit -Times 0
        $changes.Count | Should -Be 2
    }
}

Describe 'New-ADLabGroup' {
    It 'creates a missing group and nests it once' {
        $groups = @(@{ Name = 'GG-Role-Finance'; Path = 'Corp/Groups/Role'; Scope = 'Global'; Description = 'x'; MemberOf = @('DL-FS-Finance-RW') })
        Mock -ModuleName ADLab Get-ADGroup { $null }
        Mock -ModuleName ADLab New-ADGroup { }
        Mock -ModuleName ADLab Get-ADGroupMember { @() }
        Mock -ModuleName ADLab Add-ADGroupMember { }

        New-ADLabGroup -Group $groups -DomainDN $domainDN | Out-Null

        Should -Invoke -ModuleName ADLab New-ADGroup -Times 1 -Exactly -ParameterFilter { $GroupScope -eq 'Global' -and $GroupCategory -eq 'Security' }
        Should -Invoke -ModuleName ADLab Add-ADGroupMember -Times 1 -Exactly -ParameterFilter { $Identity -eq 'DL-FS-Finance-RW' -and $Members -eq 'GG-Role-Finance' }
    }

    It 'skips nesting that already exists' {
        $groups = @(@{ Name = 'GG-Role-Finance'; Path = 'Corp/Groups/Role'; Scope = 'Global'; Description = 'x'; MemberOf = @('DL-FS-Finance-RW') })
        Mock -ModuleName ADLab Get-ADGroup { [pscustomobject]@{ Name = 'GG-Role-Finance' } }
        Mock -ModuleName ADLab Get-ADGroupMember { [pscustomobject]@{ SamAccountName = 'GG-Role-Finance' } }
        Mock -ModuleName ADLab Add-ADGroupMember { }

        @(New-ADLabGroup -Group $groups -DomainDN $domainDN).Count | Should -Be 0
        Should -Invoke -ModuleName ADLab Add-ADGroupMember -Times 0
    }
}

Describe 'New-ADLabGroup -WhatIf on a fresh domain' {
    It 'plans creation and nesting without looking up groups that do not exist yet' {
        $groups = @(
            @{ Name = 'DL-FS-Finance-RW'; Path = 'Corp/Groups/Resource'; Scope = 'DomainLocal'; Description = 'x'; MemberOf = @() }
            @{ Name = 'GG-Role-Finance'; Path = 'Corp/Groups/Role'; Scope = 'Global'; Description = 'x'; MemberOf = @('DL-FS-Finance-RW') }
        )
        Mock -ModuleName ADLab Get-ADGroup { $null }
        # The real cmdlet throws a terminating error for a missing group, whatever -ErrorAction says.
        Mock -ModuleName ADLab Get-ADGroupMember { throw "Cannot find an object with identity: '$Identity'" }
        Mock -ModuleName ADLab New-ADGroup { }
        Mock -ModuleName ADLab Add-ADGroupMember { }

        $changes = @(New-ADLabGroup -Group $groups -DomainDN $domainDN -WhatIf)

        Should -Invoke -ModuleName ADLab Get-ADGroupMember -Times 0
        Should -Invoke -ModuleName ADLab New-ADGroup -Times 0
        @($changes | Where-Object -FilterScript { $_.Action -eq 'Created' }).Count | Should -Be 2
        @($changes | Where-Object -FilterScript { $_.Action -eq 'Nested' }).Count | Should -Be 1
    }
}

Describe 'Sync-ADLabUser (joiner, mover, leaver)' {
    BeforeAll {
        $script:managed = @('GG-Role-Finance', 'GG-Role-Sales', 'Protected Users')
        function script:New-TestUser {
            param($Department = 'Finance', $Group = 'GG-Role-Finance', $Status = 'Active')
            [pscustomobject]@{
                SamAccountName = 'amukamana'; GivenName = 'Aline'; Surname = 'Mukamana'; Title = 'Accountant'
                Department = $Department; Path = "Corp/Users/$Department"; Groups = @($Group)
                Status = $Status; Sensitive = $false; Kind = 'Employee'
            }
        }
        Mock -ModuleName ADLab New-ADUser { }
        Mock -ModuleName ADLab Add-ADGroupMember { }
        Mock -ModuleName ADLab Remove-ADGroupMember { }
        Mock -ModuleName ADLab Move-ADObject { }
        Mock -ModuleName ADLab Disable-ADAccount { }
        Mock -ModuleName ADLab Set-ADUser { }
    }

    It 'joiner: creates the account in its department OU and adds the role group' {
        Mock -ModuleName ADLab Get-ADUser { $null }

        $changes = @(Sync-ADLabUser -User (New-TestUser) -ManagedGroup $managed -DomainDN $domainDN -DnsRoot 'corp.adlab.internal')

        Should -Invoke -ModuleName ADLab New-ADUser -Times 1 -Exactly -ParameterFilter {
            $Path -eq "OU=Finance,OU=Users,OU=Corp,$domainDN" -and
            $UserPrincipalName -eq 'amukamana@corp.adlab.internal' -and
            $ChangePasswordAtLogon -and $AccountPassword -is [securestring]
        }
        Should -Invoke -ModuleName ADLab Add-ADGroupMember -Times 1 -Exactly -ParameterFilter { $Identity -eq 'GG-Role-Finance' }
        $changes.Action | Should -Contain 'Joiner'
    }

    It 'mover: moves the account and swaps role groups' {
        Mock -ModuleName ADLab Get-ADUser {
            [pscustomobject]@{
                SamAccountName    = 'amukamana'
                DistinguishedName = "CN=Aline Mukamana (amukamana),OU=Finance,OU=Users,OU=Corp,$domainDN"
                Enabled           = $true
                MemberOf          = @("CN=GG-Role-Finance,OU=Role,OU=Groups,OU=Corp,$domainDN")
            }
        }

        $changes = @(Sync-ADLabUser -User (New-TestUser -Department 'Sales' -Group 'GG-Role-Sales') -ManagedGroup $managed -DomainDN $domainDN -DnsRoot 'corp.adlab.internal')

        Should -Invoke -ModuleName ADLab Move-ADObject -Times 1 -Exactly -ParameterFilter { $TargetPath -eq "OU=Sales,OU=Users,OU=Corp,$domainDN" }
        Should -Invoke -ModuleName ADLab Add-ADGroupMember -Times 1 -Exactly -ParameterFilter { $Identity -eq 'GG-Role-Sales' }
        Should -Invoke -ModuleName ADLab Remove-ADGroupMember -Times 1 -Exactly -ParameterFilter { $Identity -eq 'GG-Role-Finance' }
        $changes.Action | Should -Contain 'Mover'
    }

    It 'leaver: disables, moves to DisabledUsers and removes managed groups only' {
        Mock -ModuleName ADLab Get-ADUser {
            [pscustomobject]@{
                SamAccountName    = 'amukamana'
                DistinguishedName = "CN=Aline Mukamana (amukamana),OU=Finance,OU=Users,OU=Corp,$domainDN"
                Enabled           = $true
                MemberOf          = @("CN=GG-Role-Finance,OU=Role,OU=Groups,OU=Corp,$domainDN", "CN=Unmanaged-Group,OU=Other,$domainDN")
            }
        }

        Sync-ADLabUser -User (New-TestUser -Status 'Leaver') -ManagedGroup $managed -DomainDN $domainDN -DnsRoot 'corp.adlab.internal' | Out-Null

        Should -Invoke -ModuleName ADLab Move-ADObject -Times 1 -Exactly -ParameterFilter { $TargetPath -eq "OU=DisabledUsers,OU=Quarantine,$domainDN" }
        Should -Invoke -ModuleName ADLab Disable-ADAccount -Times 1 -Exactly
        Should -Invoke -ModuleName ADLab Remove-ADGroupMember -Times 1 -Exactly -ParameterFilter { $Identity -eq 'GG-Role-Finance' }
        Should -Invoke -ModuleName ADLab Remove-ADGroupMember -Times 0 -ParameterFilter { $Identity -eq 'Unmanaged-Group' }
    }

    It 'is idempotent: a user already in place produces no changes' {
        Mock -ModuleName ADLab Get-ADUser {
            [pscustomobject]@{
                SamAccountName    = 'amukamana'
                DistinguishedName = "CN=Aline Mukamana (amukamana),OU=Finance,OU=Users,OU=Corp,$domainDN"
                Enabled           = $true
                MemberOf          = @("CN=GG-Role-Finance,OU=Role,OU=Groups,OU=Corp,$domainDN")
            }
        }

        @(Sync-ADLabUser -User (New-TestUser) -ManagedGroup $managed -DomainDN $domainDN -DnsRoot 'corp.adlab.internal').Count | Should -Be 0
    }
}

Describe 'Set-ADLabGpoBaseline' {
    BeforeAll {
        $script:gpo = @(@{
                Name     = 'ADLab - Disable LLMNR'
                Comment  = 'x'
                Links    = @('Corp/Workstations')
                Settings = @(@{ Key = 'HKLM\Software\Policies\Microsoft\Windows NT\DNSClient'; ValueName = 'EnableMulticast'; Type = 'DWord'; Value = 0 })
            })
    }

    It 'writes nothing when the GPO already matches config' {
        Mock -ModuleName ADLab Get-GPO { [pscustomobject]@{ DisplayName = 'ADLab - Disable LLMNR' } }
        Mock -ModuleName ADLab Get-GPRegistryValue { [pscustomobject]@{ Value = 0; Type = 'DWord' } }
        Mock -ModuleName ADLab Get-GPInheritance { [pscustomobject]@{ GpoLinks = @([pscustomobject]@{ DisplayName = 'ADLab - Disable LLMNR'; Enabled = $true }) } }
        Mock -ModuleName ADLab Set-GPRegistryValue { }
        Mock -ModuleName ADLab New-GPLink { }

        @(Set-ADLabGpoBaseline -Gpo $gpo -DomainDN $domainDN).Count | Should -Be 0
        Should -Invoke -ModuleName ADLab Set-GPRegistryValue -Times 0
        Should -Invoke -ModuleName ADLab New-GPLink -Times 0
    }

    It 'fixes a drifted value and a missing link' {
        Mock -ModuleName ADLab Get-GPO { [pscustomobject]@{ DisplayName = 'ADLab - Disable LLMNR' } }
        Mock -ModuleName ADLab Get-GPRegistryValue { [pscustomobject]@{ Value = 1; Type = 'DWord' } }
        Mock -ModuleName ADLab Get-GPInheritance { [pscustomobject]@{ GpoLinks = @() } }
        Mock -ModuleName ADLab Set-GPRegistryValue { }
        Mock -ModuleName ADLab New-GPLink { }

        Set-ADLabGpoBaseline -Gpo $gpo -DomainDN $domainDN | Out-Null

        Should -Invoke -ModuleName ADLab Set-GPRegistryValue -Times 1 -Exactly -ParameterFilter { $ValueName -eq 'EnableMulticast' -and $Value -eq 0 }
        Should -Invoke -ModuleName ADLab New-GPLink -Times 1 -Exactly -ParameterFilter { $Target -eq "OU=Workstations,OU=Corp,$domainDN" }
    }
}
