function Install-ADLabDomainController {
    <#
    .SYNOPSIS
        Promotes this server to an additional domain controller of an existing domain.

    .DESCRIPTION
        Used in the Phase 5 upgrade to add a Windows Server 2025 DC next to the 2016 one.
        Idempotent: does nothing if the server is already a DC. NTDS and SYSVOL go on the data
        disk at LUN 0. Does not reboot, so the caller (Run Command) can report back first.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [ValidatePattern('^[a-z0-9-]+(\.[a-z0-9-]+)+$')] [string] $DomainName,
        [Parameter(Mandatory)] [pscredential] $Credential,
        [Parameter(Mandatory)] [securestring] $SafeModeAdministratorPassword,
        [ValidatePattern('^[F-Z]$')] [string] $DataDriveLetter = 'F',
        [string] $SiteName = 'Default-First-Site-Name'
    )
    $role = (Get-CimInstance -ClassName Win32_ComputerSystem).DomainRole
    if ($role -ge 4) {
        Write-Verbose 'Already a domain controller.'
        return
    }

    Initialize-ADLabDataDisk -DriveLetter $DataDriveLetter -Lun 0 -Label 'NTDS'
    if (-not (Get-WindowsFeature -Name AD-Domain-Services).Installed) {
        if ($PSCmdlet.ShouldProcess(([System.Environment]::MachineName), 'Install AD DS and DNS roles')) {
            Install-WindowsFeature -Name AD-Domain-Services, DNS -IncludeManagementTools | Out-Null
        }
    }

    if ($PSCmdlet.ShouldProcess(([System.Environment]::MachineName), "Promote to domain controller of $DomainName")) {
        Import-Module -Name ADDSDeployment
        $promotion = @{
            DomainName                    = $DomainName
            Credential                    = $Credential
            SafeModeAdministratorPassword = $SafeModeAdministratorPassword
            SiteName                      = $SiteName
            InstallDns                    = $true
            CreateDnsDelegation           = $false
            DatabasePath                  = "$($DataDriveLetter):\NTDS"
            LogPath                       = "$($DataDriveLetter):\NTDS"
            SysvolPath                    = "$($DataDriveLetter):\SYSVOL"
            NoGlobalCatalog               = $false
            NoRebootOnCompletion          = $true
            Force                         = $true
        }
        Install-ADDSDomainController @promotion -WarningAction SilentlyContinue | Out-Null
    }
    New-ADLabChange -Area 'Upgrade' -Action 'Promoted' -Target ([System.Environment]::MachineName) -Detail "$DomainName, restart required"
}
