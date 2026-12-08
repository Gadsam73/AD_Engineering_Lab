<#
.SYNOPSIS
    Prepares the NTDS data disk and promotes this server to the first DC of a new forest.

.DESCRIPTION
    Runs on DC01 through Azure Run Command (Windows PowerShell 5.1).
    Idempotent: if the server is already a domain controller it changes nothing.
    It does not reboot: the caller restarts the VM so the run command can report back.

.PARAMETER DomainName
    DNS name of the new forest root domain, for example corp.adlab.internal.

.PARAMETER NetbiosName
    NetBIOS name of the domain, for example ADLAB.

.PARAMETER KeyVaultName
    Lab Key Vault that holds the DSRM password. DC01 reads it with its system-assigned managed
    identity, so no password travels in the Run Command parameters or appears in its logs.

.PARAMETER SafeModeSecretName
    Name of the Key Vault secret with the Directory Services Restore Mode (DSRM) password.

.PARAMETER FunctionalLevel
    Forest and domain functional level. WinThreshold = Windows Server 2016, which is also the
    minimum a Windows Server 2025 DC can join, so the later upgrade works without raising it first.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[a-z0-9-]+(\.[a-z0-9-]+)+$')]
    [string] $DomainName,

    [Parameter(Mandatory)]
    [ValidateLength(1, 15)]
    [string] $NetbiosName,

    [Parameter(Mandatory)]
    [ValidatePattern('^[a-zA-Z0-9-]{3,24}$')]
    [string] $KeyVaultName,

    [ValidatePattern('^[a-zA-Z0-9-]{1,127}$')]
    [string] $SafeModeSecretName = 'dsrm-password',

    [ValidateSet('WinThreshold', 'Win2025')]
    [string] $FunctionalLevel = 'WinThreshold',

    [ValidatePattern('^[F-Z]$')]
    [string] $DataDriveLetter = 'F'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Write-Step {
    param([string] $Message)
    Write-Output ('[{0:u}] {1}' -f (Get-Date), $Message)
}

function Get-LabVaultSecret {
    # Reads a Key Vault secret with the VM's managed identity (IMDS token, Key Vault REST API).
    # Returns a SecureString; the plain value never leaves this function.
    param(
        [string] $VaultName,
        [string] $SecretName
    )
    # Windows Server 2016 defaults to older TLS versions; Key Vault requires TLS 1.2.
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $tokenUri = 'http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https%3A%2F%2Fvault.azure.net'
    $token = (Invoke-RestMethod -Uri $tokenUri -Headers @{ Metadata = 'true' } -UseBasicParsing).access_token
    $secretUri = "https://$VaultName.vault.azure.net/secrets/$SecretName`?api-version=7.4"
    $secret = Invoke-RestMethod -Uri $secretUri -Headers @{ Authorization = "Bearer $token" } -UseBasicParsing
    ConvertTo-SecureString -String $secret.value -AsPlainText -Force
}

# DomainRole 4 = backup DC, 5 = primary DC. Already done means nothing to do.
$domainRole = (Get-CimInstance -ClassName Win32_ComputerSystem).DomainRole
if ($domainRole -ge 4) {
    Write-Step "Already a domain controller of $((Get-CimInstance Win32_ComputerSystem).Domain). Nothing to do."
    Write-Output 'RESULT=AlreadyDomainController'
    return
}

# 1. Data disk for NTDS, logs and SYSVOL (Azure data disk with host caching None).
$dataRoot = "$($DataDriveLetter):\"
if (-not (Test-Path -Path $dataRoot)) {
    $rawDisk = Get-Disk | Where-Object -FilterScript { $_.PartitionStyle -eq 'RAW' } | Select-Object -First 1
    if (-not $rawDisk) {
        throw "Drive $DataDriveLetter is missing and no RAW data disk was found."
    }
    Write-Step "Initialising disk $($rawDisk.Number) as $DataDriveLetter`:"
    $rawDisk |
        Initialize-Disk -PartitionStyle GPT -PassThru |
        New-Partition -DriveLetter $DataDriveLetter -UseMaximumSize |
        Format-Volume -FileSystem NTFS -NewFileSystemLabel 'NTDS' -Confirm:$false |
        Out-Null
}
else {
    Write-Step "Drive $DataDriveLetter`: already exists."
}

# 2. Roles.
$feature = Get-WindowsFeature -Name AD-Domain-Services
if (-not $feature.Installed) {
    Write-Step 'Installing AD DS role and management tools.'
    Install-WindowsFeature -Name AD-Domain-Services, DNS -IncludeManagementTools | Out-Null
}

# 3. New forest. Reboot is left to the caller.
Write-Step "Reading DSRM password '$SafeModeSecretName' from Key Vault $KeyVaultName with the managed identity."
$safeModePassword = Get-LabVaultSecret -VaultName $KeyVaultName -SecretName $SafeModeSecretName
Write-Step "Promoting to first DC of forest $DomainName ($NetbiosName), functional level $FunctionalLevel."
Import-Module ADDSDeployment
$forestParams = @{
    DomainName                    = $DomainName
    DomainNetbiosName             = $NetbiosName
    ForestMode                    = $FunctionalLevel
    DomainMode                    = $FunctionalLevel
    InstallDns                    = $true
    CreateDnsDelegation           = $false
    DatabasePath                  = "$($DataDriveLetter):\NTDS"
    LogPath                       = "$($DataDriveLetter):\NTDS"
    SysvolPath                    = "$($DataDriveLetter):\SYSVOL"
    SafeModeAdministratorPassword = $safeModePassword
    NoRebootOnCompletion          = $true
    Force                         = $true
}
Install-ADDSForest @forestParams -WarningAction SilentlyContinue | Out-Null

Write-Step 'Promotion finished. A restart is required.'
Write-Output 'RESULT=PromotedRestartRequired'
