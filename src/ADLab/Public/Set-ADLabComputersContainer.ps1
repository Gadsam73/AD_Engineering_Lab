function Set-ADLabComputersContainer {
    <#
    .SYNOPSIS
        Redirects newly joined computers to an OU (the scripted equivalent of redircmp.exe).

    .DESCRIPTION
        The default CN=Computers container cannot have GPOs linked to it, so machines that join
        without a pre-staged account would get no baseline. Sending them to Quarantine/Computers
        makes them visible and lets a GPO apply.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $DomainDN
    )
    $targetDN = ConvertTo-ADLabDistinguishedName -Path $Path -DomainDN $DomainDN
    $current = (Get-ADDomain).ComputersContainer
    if ($current -eq $targetDN) {
        Write-Verbose "Computers container already $targetDN"
        return
    }
    if ($PSCmdlet.ShouldProcess($DomainDN, "Redirect new computers to $targetDN")) {
        $output = & redircmp.exe $targetDN 2>&1
        if ($LASTEXITCODE -ne 0) { throw "redircmp failed: $output" }
    }
    New-ADLabChange -Area 'Domain' -Action 'Updated' -Target 'ComputersContainer' -Detail "$current -> $targetDN"
}
