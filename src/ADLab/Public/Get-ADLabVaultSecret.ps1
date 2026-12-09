function Get-ADLabVaultSecret {
    <#
    .SYNOPSIS
        Reads a Key Vault secret with the Azure VM's managed identity and returns a SecureString.

    .DESCRIPTION
        Works on the lab VMs only: it asks the Azure Instance Metadata Service (IMDS) for a token,
        then calls the Key Vault REST API. Nothing secret is passed in or logged.
    #>
    [CmdletBinding()]
    [OutputType([securestring])]
    param(
        [Parameter(Mandatory)] [ValidatePattern('^[a-zA-Z0-9-]{3,24}$')] [string] $VaultName,
        [Parameter(Mandatory)] [ValidatePattern('^[a-zA-Z0-9-]{1,127}$')] [string] $SecretName
    )
    # Windows Server 2016 defaults to older TLS versions; Key Vault requires TLS 1.2.
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $tokenUri = 'http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https%3A%2F%2Fvault.azure.net'
    $token = (Invoke-RestMethod -Uri $tokenUri -Headers @{ Metadata = 'true' } -UseBasicParsing).access_token
    $secret = Invoke-RestMethod -Uri "https://$VaultName.vault.azure.net/secrets/$SecretName`?api-version=7.4" -Headers @{ Authorization = "Bearer $token" } -UseBasicParsing
    ConvertTo-SecureString -String $secret.value -AsPlainText -Force
}
