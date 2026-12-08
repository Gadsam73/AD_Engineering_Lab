function New-ADLabChange {
    <#
    .SYNOPSIS
        Builds one change record. Every state-changing function returns these, so a run can be
        summarised, logged and tested without parsing text.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an in-memory object; changes no system state.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $Area,
        [Parameter(Mandatory)] [string] $Action,
        [Parameter(Mandatory)] [string] $Target,
        [string] $Detail = ''
    )
    [pscustomobject]@{
        PSTypeName = 'ADLab.Change'
        Area       = $Area
        Action     = $Action
        Target     = $Target
        Detail     = $Detail
        WhatIf     = [bool]$WhatIfPreference
    }
}
