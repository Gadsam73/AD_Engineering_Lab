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

.PARAMETER SafeModePassword
    Directory Services Restore Mode (DSRM) password. Passed as plain text because Run Command
    parameters are strings; Phase 2 moves it to Azure Key Vault.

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
    [string] $SafeModePassword,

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
    SafeModeAdministratorPassword = (ConvertTo-SecureString -String $SafeModePassword -AsPlainText -Force)
    NoRebootOnCompletion          = $true
    Force                         = $true
}
Install-ADDSForest @forestParams -WarningAction SilentlyContinue | Out-Null

Write-Step 'Promotion finished. A restart is required.'
Write-Output 'RESULT=PromotedRestartRequired'
