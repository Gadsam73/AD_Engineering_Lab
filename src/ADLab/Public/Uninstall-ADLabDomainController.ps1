function Uninstall-ADLabDomainController {
    <#
    .SYNOPSIS
        Gracefully demotes this domain controller (Phase 5: retiring the Windows Server 2016 DC).

    .DESCRIPTION
        Refuses to run if this DC still holds a FSMO role, is the last DC, or is the last global
        catalog, so the domain is never left without them. Does not reboot.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [pscredential] $Credential,
        [Parameter(Mandatory)] [securestring] $LocalAdministratorPassword
    )
    $role = (Get-CimInstance -ClassName Win32_ComputerSystem).DomainRole
    if ($role -lt 4) {
        Write-Verbose 'Not a domain controller.'
        return
    }
    $self = Get-ADDomainController -Identity ([System.Environment]::MachineName)
    $all = @(Get-ADDomainController -Filter *)
    if ($self.OperationMasterRoles.Count -gt 0) {
        throw "$($self.HostName) still holds $($self.OperationMasterRoles -join ', '). Run Move-ADLabFsmoRole first."
    }
    if ($all.Count -lt 2) { throw 'This is the last domain controller.' }
    if (@($all | Where-Object -FilterScript { $_.IsGlobalCatalog -and $_.HostName -ne $self.HostName }).Count -eq 0) {
        throw 'No other global catalog exists.'
    }

    if ($PSCmdlet.ShouldProcess($self.HostName, 'Demote domain controller')) {
        Import-Module -Name ADDSDeployment
        Uninstall-ADDSDomainController -Credential $Credential -LocalAdministratorPassword $LocalAdministratorPassword `
            -NoRebootOnCompletion -Force -WarningAction SilentlyContinue | Out-Null
    }
    New-ADLabChange -Area 'Upgrade' -Action 'Demoted' -Target $self.HostName -Detail 'restart required'
}
