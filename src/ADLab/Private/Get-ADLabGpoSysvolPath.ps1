function Get-ADLabGpoSysvolPath {
    <#
    .SYNOPSIS
        Returns the SYSVOL folder of a GPO's computer side (...\Policies\{GUID}). Kept separate so
        tests can point it at a temporary folder.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [string] $DnsRoot,
        [Parameter(Mandatory)] [guid] $GpoId
    )
    "\\$DnsRoot\SYSVOL\$DnsRoot\Policies\{$($GpoId.ToString().ToUpper())}"
}
