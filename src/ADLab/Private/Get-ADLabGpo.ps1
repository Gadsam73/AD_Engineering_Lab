function Get-ADLabGpo {
    <#
    .SYNOPSIS
        Returns the GPO with this name, or nothing if it does not exist. Never throws for a
        missing GPO, so -WhatIf on a fresh domain can plan its creation.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory)] [string] $Name
    )
    try {
        Get-GPO -Name $Name -ErrorAction SilentlyContinue
    }
    catch {
        Write-Verbose "GPO '$Name' not found: $($_.Exception.Message)"
    }
}
