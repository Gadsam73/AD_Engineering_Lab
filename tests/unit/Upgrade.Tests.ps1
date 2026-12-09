# Unit tests for Phase 5: adding a Windows Server 2025 DC, moving FSMO roles, demoting the old
# DC and raising the functional level. Every AD and Windows cmdlet is mocked.

BeforeAll {
    $repoRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    . (Join-Path -Path $repoRoot -ChildPath 'tests/stubs/ADStubs.ps1')
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/ADLab/ADLab.psd1') -Force
    $script:credential = New-Object -TypeName System.Management.Automation.PSCredential -ArgumentList 'ADLAB\labadmin', (New-Object -TypeName System.Security.SecureString)
    $script:dc01 = [pscustomobject]@{ Name = 'DC01'; HostName = 'DC01.corp.adlab.internal'; IsGlobalCatalog = $true; OperationMasterRoles = @(); OperatingSystemVersion = '10.0 (14393)' }
    $script:dc02 = [pscustomobject]@{ Name = 'DC02'; HostName = 'DC02.corp.adlab.internal'; IsGlobalCatalog = $true; OperationMasterRoles = @(); OperatingSystemVersion = '10.0 (26100)' }
}

Describe 'Install-ADLabDomainController' {
    BeforeEach {
        Mock -ModuleName ADLab Initialize-ADLabDataDisk { }
        Mock -ModuleName ADLab Get-WindowsFeature { [pscustomobject]@{ Installed = $true } }
        Mock -ModuleName ADLab Install-WindowsFeature { }
        Mock -ModuleName ADLab Import-Module { } -ParameterFilter { $Name -eq 'ADDSDeployment' }
        Mock -ModuleName ADLab Install-ADDSDomainController { }
    }

    It 'promotes a member or workgroup server with NTDS and SYSVOL on the data disk' {
        Mock -ModuleName ADLab Get-CimInstance { [pscustomobject]@{ DomainRole = 2 } }

        $change = Install-ADLabDomainController -DomainName 'corp.adlab.internal' -Credential $credential -SafeModeAdministratorPassword (New-Object -TypeName System.Security.SecureString) -Confirm:$false

        Should -Invoke -ModuleName ADLab Initialize-ADLabDataDisk -Times 1 -Exactly -ParameterFilter { $DriveLetter -eq 'F' -and $Lun -eq 0 }
        Should -Invoke -ModuleName ADLab Install-ADDSDomainController -Times 1 -Exactly -ParameterFilter {
            $DomainName -eq 'corp.adlab.internal' -and $DatabasePath -eq 'F:\NTDS' -and $SysvolPath -eq 'F:\SYSVOL' -and
            $NoRebootOnCompletion -and $InstallDns -and -not $NoGlobalCatalog
        }
        $change.Action | Should -Be 'Promoted'
    }

    It 'installs the AD DS role first when it is missing' {
        Mock -ModuleName ADLab Get-CimInstance { [pscustomobject]@{ DomainRole = 2 } }
        Mock -ModuleName ADLab Get-WindowsFeature { [pscustomobject]@{ Installed = $false } }

        Install-ADLabDomainController -DomainName 'corp.adlab.internal' -Credential $credential -SafeModeAdministratorPassword (New-Object -TypeName System.Security.SecureString) -Confirm:$false | Out-Null

        Should -Invoke -ModuleName ADLab Install-WindowsFeature -Times 1 -Exactly
    }

    It 'does nothing on a server that is already a DC' {
        Mock -ModuleName ADLab Get-CimInstance { [pscustomobject]@{ DomainRole = 5 } }

        Install-ADLabDomainController -DomainName 'corp.adlab.internal' -Credential $credential -SafeModeAdministratorPassword (New-Object -TypeName System.Security.SecureString) | Should -BeNullOrEmpty
        Should -Invoke -ModuleName ADLab Install-ADDSDomainController -Times 0
    }
}

Describe 'Move-ADLabFsmoRole' {
    BeforeEach {
        Mock -ModuleName ADLab Get-ADDomainController { $dc02 }
        Mock -ModuleName ADLab Move-ADDirectoryServerOperationMasterRole { }
        Mock -ModuleName ADLab Get-ADForest { [pscustomobject]@{ SchemaMaster = 'DC01.corp.adlab.internal'; DomainNamingMaster = 'DC01.corp.adlab.internal' } }
    }

    It 'moves only the roles the target does not hold yet' {
        Mock -ModuleName ADLab Get-ADDomain {
            [pscustomobject]@{ PDCEmulator = 'DC01.corp.adlab.internal'; RIDMaster = 'DC01.corp.adlab.internal'; InfrastructureMaster = 'DC02.corp.adlab.internal' }
        }

        $change = Move-ADLabFsmoRole -Identity DC02 -Credential $credential -Confirm:$false

        Should -Invoke -ModuleName ADLab Move-ADDirectoryServerOperationMasterRole -Times 1 -Exactly -ParameterFilter {
            $Identity -eq 'DC02' -and @($OperationMasterRole).Count -eq 4 -and @($OperationMasterRole) -notcontains 'InfrastructureMaster' -and $Credential
        }
        $change.Detail | Should -Be 'SchemaMaster, DomainNamingMaster, PDCEmulator, RIDMaster'
    }

    It 'does nothing when the target already holds every role' {
        Mock -ModuleName ADLab Get-ADForest { [pscustomobject]@{ SchemaMaster = 'DC02.corp.adlab.internal'; DomainNamingMaster = 'DC02.corp.adlab.internal' } }
        Mock -ModuleName ADLab Get-ADDomain {
            [pscustomobject]@{ PDCEmulator = 'DC02.corp.adlab.internal'; RIDMaster = 'DC02.corp.adlab.internal'; InfrastructureMaster = 'DC02.corp.adlab.internal' }
        }

        Move-ADLabFsmoRole -Identity DC02 -Confirm:$false | Should -BeNullOrEmpty
        Should -Invoke -ModuleName ADLab Move-ADDirectoryServerOperationMasterRole -Times 0
    }
}

Describe 'Uninstall-ADLabDomainController' {
    BeforeEach {
        Mock -ModuleName ADLab Get-CimInstance { [pscustomobject]@{ DomainRole = 5 } }
        Mock -ModuleName ADLab Import-Module { } -ParameterFilter { $Name -eq 'ADDSDeployment' }
        Mock -ModuleName ADLab Uninstall-ADDSDomainController { }
        Mock -ModuleName ADLab Get-ADDomainController { $dc01 }
        Mock -ModuleName ADLab Get-ADDomainController { $dc01; $dc02 } -ParameterFilter { $Filter -eq '*' }
    }

    It 'demotes when another DC and global catalog remain and no FSMO role is held' {
        $change = Uninstall-ADLabDomainController -Credential $credential -LocalAdministratorPassword $credential.Password -Confirm:$false

        Should -Invoke -ModuleName ADLab Uninstall-ADDSDomainController -Times 1 -Exactly -ParameterFilter { $NoRebootOnCompletion }
        $change.Action | Should -Be 'Demoted'
    }

    It 'refuses while this DC still holds a FSMO role' {
        $holder = [pscustomobject]@{ Name = 'DC01'; HostName = 'DC01.corp.adlab.internal'; IsGlobalCatalog = $true; OperationMasterRoles = @('PDCEmulator') }
        Mock -ModuleName ADLab Get-ADDomainController { $holder }

        { Uninstall-ADLabDomainController -Credential $credential -LocalAdministratorPassword $credential.Password -Confirm:$false } | Should -Throw '*still holds PDCEmulator*'
        Should -Invoke -ModuleName ADLab Uninstall-ADDSDomainController -Times 0
    }

    It 'refuses to demote the last DC' {
        Mock -ModuleName ADLab Get-ADDomainController { $dc01 } -ParameterFilter { $Filter -eq '*' }

        { Uninstall-ADLabDomainController -Credential $credential -LocalAdministratorPassword $credential.Password -Confirm:$false } | Should -Throw '*last domain controller*'
    }

    It 'refuses when no other global catalog exists' {
        $noGc = [pscustomobject]@{ Name = 'DC02'; HostName = 'DC02.corp.adlab.internal'; IsGlobalCatalog = $false; OperationMasterRoles = @() }
        Mock -ModuleName ADLab Get-ADDomainController { $dc01; $noGc } -ParameterFilter { $Filter -eq '*' }

        { Uninstall-ADLabDomainController -Credential $credential -LocalAdministratorPassword $credential.Password -Confirm:$false } | Should -Throw '*No other global catalog*'
    }
}

Describe 'Set-ADLabFunctionalLevel' {
    BeforeEach {
        Mock -ModuleName ADLab Set-ADDomainMode { }
        Mock -ModuleName ADLab Set-ADForestMode { }
        Mock -ModuleName ADLab Get-ADDomain { [pscustomobject]@{ DNSRoot = 'corp.adlab.internal'; DomainMode = 'Windows2016Domain' } }
        Mock -ModuleName ADLab Get-ADForest { [pscustomobject]@{ Name = 'corp.adlab.internal'; ForestMode = 'Windows2016Forest' } }
    }

    It 'refuses while a DC runs an older OS than the level needs' {
        Mock -ModuleName ADLab Get-ADDomainController { $dc01; $dc02 }

        { Set-ADLabFunctionalLevel -Level Windows2025 -Confirm:$false } | Should -Throw '*DC01.corp.adlab.internal*'
        Should -Invoke -ModuleName ADLab Set-ADDomainMode -Times 0
    }

    It 'raises the domain level, then the forest level' {
        Mock -ModuleName ADLab Get-ADDomainController { $dc02 }

        $changes = @(Set-ADLabFunctionalLevel -Level Windows2025 -Confirm:$false)

        Should -Invoke -ModuleName ADLab Set-ADDomainMode -Times 1 -Exactly -ParameterFilter { $DomainMode -eq 'Windows2025Domain' }
        Should -Invoke -ModuleName ADLab Set-ADForestMode -Times 1 -Exactly -ParameterFilter { $ForestMode -eq 'Windows2025Forest' }
        $changes.Action | Should -Be @('DomainLevelRaised', 'ForestLevelRaised')
    }

    It 'does nothing when the levels already match' {
        Mock -ModuleName ADLab Get-ADDomainController { $dc01 }

        Set-ADLabFunctionalLevel -Level Windows2016 -Confirm:$false | Should -BeNullOrEmpty
        Should -Invoke -ModuleName ADLab Set-ADDomainMode -Times 0
        Should -Invoke -ModuleName ADLab Set-ADForestMode -Times 0
    }
}

Describe 'Get-ADLabUpgradeReport' {
    It 'returns one row per DC with roles and levels' {
        $holder = [pscustomobject]@{ Name = 'DC01'; HostName = 'DC01.corp.adlab.internal'; OperatingSystem = 'Windows Server 2016 Datacenter'; OperatingSystemVersion = '10.0 (14393)'; IsGlobalCatalog = $true; OperationMasterRoles = @('PDCEmulator', 'RIDMaster') }
        Mock -ModuleName ADLab Get-ADDomainController { $holder }
        Mock -ModuleName ADLab Get-ADDomain { [pscustomobject]@{ DomainMode = 'Windows2016Domain' } }
        Mock -ModuleName ADLab Get-ADForest { [pscustomobject]@{ ForestMode = 'Windows2016Forest' } }

        $row = Get-ADLabUpgradeReport

        $row.Name | Should -Be 'DC01'
        $row.FsmoRoles | Should -Be 'PDCEmulator, RIDMaster'
        $row.DomainMode | Should -Be 'Windows2016Domain'
    }
}
