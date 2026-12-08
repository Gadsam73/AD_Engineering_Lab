@{
    RootModule        = 'ADLab.psm1'
    ModuleVersion     = '0.2.0'
    GUID              = 'b3f6c2a4-6d0e-4f7e-9a51-2c8d7e4f1a90'
    Author            = 'Gad'
    Description       = 'Active Directory as code for the AD Engineering Lab: tiered OUs, AGDLP groups, user lifecycle, delegation, password policies and GPO baselines, with drift detection.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Import-ADLabConfig'
        'Invoke-ADLabConfiguration'
        'New-ADLabOUStructure'
        'New-ADLabGroup'
        'Sync-ADLabUser'
        'Set-ADLabDelegation'
        'Set-ADLabPasswordPolicy'
        'Set-ADLabComputersContainer'
        'Set-ADLabGpoBaseline'
        'Backup-ADLabGpo'
        'Test-ADLabConfiguration'
        'ConvertTo-ADLabDistinguishedName'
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
