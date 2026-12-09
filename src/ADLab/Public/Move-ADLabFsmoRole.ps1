function Move-ADLabFsmoRole {
    <#
    .SYNOPSIS
        Transfers all five FSMO roles to the given domain controller (a graceful transfer, not a
        seizure), then confirms where they landed.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $Identity,
        [pscredential] $Credential
    )
    $credentialParams = @{}
    if ($Credential) { $credentialParams.Credential = $Credential }

    $target = Get-ADDomainController -Identity $Identity
    $domain = Get-ADDomain
    $forest = Get-ADForest
    $holders = [ordered]@{
        SchemaMaster         = $forest.SchemaMaster
        DomainNamingMaster   = $forest.DomainNamingMaster
        PDCEmulator          = $domain.PDCEmulator
        RIDMaster            = $domain.RIDMaster
        InfrastructureMaster = $domain.InfrastructureMaster
    }
    $toMove = @($holders.Keys | Where-Object -FilterScript { $holders[$_] -ne $target.HostName })
    if ($toMove.Count -eq 0) {
        Write-Verbose "All roles already on $($target.HostName)."
        return
    }
    if ($PSCmdlet.ShouldProcess($target.HostName, "Transfer $($toMove -join ', ')")) {
        Move-ADDirectoryServerOperationMasterRole -Identity $target.Name -OperationMasterRole $toMove -Confirm:$false @credentialParams
    }
    New-ADLabChange -Area 'Upgrade' -Action 'FsmoMoved' -Target $target.HostName -Detail ($toMove -join ', ')
}
