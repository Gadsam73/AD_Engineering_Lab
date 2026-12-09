function Get-ADLabVaultCredential {
    <#
    .SYNOPSIS
        Builds a PSCredential for a domain account whose password is in the lab Key Vault.

    .EXAMPLE
        $cred = Get-ADLabVaultCredential -VaultName kv-adlab-abc -SecretName labadmin-password -UserName 'ADLAB\labadmin'
    #>
    [CmdletBinding()]
    [OutputType([pscredential])]
    param(
        [Parameter(Mandatory)] [string] $VaultName,
        [Parameter(Mandatory)] [string] $SecretName,
        [Parameter(Mandatory)] [ValidatePattern('^[^\\]+\\[^\\]+$')] [string] $UserName
    )
    New-Object -TypeName System.Management.Automation.PSCredential -ArgumentList $UserName, (Get-ADLabVaultSecret -VaultName $VaultName -SecretName $SecretName)
}
