@{
    RootModule        = 'ADLab.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = 'b3f6c2a4-6d0e-4f7e-9a51-2c8d7e4f1a90'
    Author            = 'Gad'
    Description       = 'Active Directory as code for the AD Engineering Lab: tiered OUs, AGDLP groups, user lifecycle, delegation, password policies and GPO baselines and security templates, hardening, recovery drills and DC upgrade helpers, with drift detection.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Backup-ADLabGpo'
        'ConvertTo-ADLabAuditCsv'
        'ConvertTo-ADLabDistinguishedName'
        'ConvertTo-ADLabGptTmpl'
        'Enable-ADLabWindowsLaps'
        'Get-ADLabUpgradeReport'
        'Get-ADLabVaultCredential'
        'Get-ADLabVaultSecret'
        'Import-ADLabConfig'
        'Install-ADLabDomainController'
        'Invoke-ADLabConfiguration'
        'Invoke-ADLabRecoveryDrill'
        'Merge-ADLabCseGuid'
        'Move-ADLabFsmoRole'
        'New-ADLabGroup'
        'New-ADLabOUStructure'
        'Reset-ADLabKrbtgtPassword'
        'Restore-ADLabDeletedObject'
        'Set-ADLabComputersContainer'
        'Set-ADLabDelegation'
        'Set-ADLabDomainHardening'
        'Set-ADLabFunctionalLevel'
        'Set-ADLabGpoBaseline'
        'Set-ADLabGpoSecurityPolicy'
        'Set-ADLabPasswordPolicy'
        'Start-ADLabSystemStateBackup'
        'Sync-ADLabUser'
        'Test-ADLabConfiguration'
        'Uninstall-ADLabDomainController'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
    PrivateData       = @{
        PSData = @{
            Tags       = @('ActiveDirectory', 'GPO', 'IaC', 'Lab')
            ProjectUri = 'https://github.com/Gadsam73/AD_Engineering_Lab'
        }
    }
}
