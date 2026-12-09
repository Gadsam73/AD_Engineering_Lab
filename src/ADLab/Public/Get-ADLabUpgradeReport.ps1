function Get-ADLabUpgradeReport {
    <#
    .SYNOPSIS
        Shows the state of every DC for the upgrade runbook: OS, roles, GC, and functional levels.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()
    $domain = Get-ADDomain
    $forest = Get-ADForest
    foreach ($dc in (Get-ADDomainController -Filter * | Sort-Object -Property Name)) {
        [pscustomobject]@{
            PSTypeName      = 'ADLab.DcState'
            Name            = $dc.Name
            OperatingSystem = $dc.OperatingSystem
            Version         = $dc.OperatingSystemVersion
            GlobalCatalog   = $dc.IsGlobalCatalog
            FsmoRoles       = ($dc.OperationMasterRoles -join ', ')
            DomainMode      = "$($domain.DomainMode)"
            ForestMode      = "$($forest.ForestMode)"
        }
    }
}
