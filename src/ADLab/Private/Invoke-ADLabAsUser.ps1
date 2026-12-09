function Invoke-ADLabAsUser {
    <#
    .SYNOPSIS
        Runs a script block as the given user on this machine (WinRM loopback), or in the current
        context when no credential is passed. Used for the few cmdlets that have no -Credential
        parameter but need Schema or Enterprise Admins rights.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [scriptblock] $ScriptBlock,
        [pscredential] $Credential,
        [object[]] $ArgumentList = @()
    )
    if ($Credential) {
        Invoke-Command -ComputerName ([System.Environment]::MachineName) -Credential $Credential -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList -ErrorAction Stop
    }
    else {
        & $ScriptBlock @ArgumentList
    }
}
