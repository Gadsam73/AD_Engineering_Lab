function ConvertTo-ADLabDistinguishedName {
    <#
    .SYNOPSIS
        Turns a config path such as 'Corp/Users/Finance' into an OU distinguished name.

    .EXAMPLE
        ConvertTo-ADLabDistinguishedName -Path 'Corp/Users/Finance' -DomainDN 'DC=corp,DC=adlab,DC=internal'
        # OU=Finance,OU=Users,OU=Corp,DC=corp,DC=adlab,DC=internal
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [ValidatePattern('^[^/\\,=+<>#;"]+(/[^/\\,=+<>#;"]+)*$')]
        [string] $Path,

        [Parameter(Mandatory)]
        [ValidatePattern('^DC=')]
        [string] $DomainDN
    )
    process {
        $parts = $Path.Split('/')
        [array]::Reverse($parts)
        (@($parts | ForEach-Object -Process { "OU=$_" }) + $DomainDN) -join ','
    }
}
