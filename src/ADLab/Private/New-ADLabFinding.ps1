function New-ADLabFinding {
    <#
    .SYNOPSIS
        Builds one drift finding for Test-ADLabConfiguration.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an in-memory object; changes no system state.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $Area,
        [Parameter(Mandatory)] [string] $Item,
        [Parameter(Mandatory)] [string] $Issue
    )
    [pscustomobject]@{
        PSTypeName = 'ADLab.Finding'
        Area       = $Area
        Item       = $Item
        Issue      = $Issue
    }
}
